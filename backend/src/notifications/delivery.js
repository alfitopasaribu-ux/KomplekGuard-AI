const webpush = require('web-push');
const { waitUntil } = require('@vercel/functions');
const { findVerificationMap, verificationFor } = require('../utils/guardianVerify');

const messages = {
  ALERT_NEW: ['Laporan bahaya baru', 'Ada laporan baru di lingkungan Anda. Belum diverifikasi. Jangan mendekati lokasi.'],
  ALERT_REVIEW: ['Perlu pemeriksaan', 'Laporan bahaya baru menunggu pemeriksaan petugas.'],
  ALERT_RESPONSE: ['Respons warga', 'Ada tanggapan baru pada laporan Anda.'],
  ALERT_ACTIVE: ['Laporan aktif kembali', 'Buka laporan untuk memeriksa perkembangan terbaru.'],
  ALERT_PROGRESS: ['Sedang ditangani', 'Status penanganan laporan telah diperbarui.'],
  ALERT_CLOSED: ['Penanganan selesai', 'Pelapor menandai penanganan selesai.'],
  ALERT_CANCELLED: ['Laporan dibatalkan', 'Pelapor membatalkan laporan.'],
  ALERT_VERIFIED: ['Laporan terverifikasi', 'Petugas telah mengonfirmasi laporan di lingkungan Anda.'],
  GUARDIAN_VERIFY: ['Pemeriksaan laporan', 'Ada hasil pemeriksaan baru untuk laporan Anda.'],
};
const statusType = { AKTIF: 'ALERT_ACTIVE', DIPROSES: 'ALERT_PROGRESS',
  SELESAI: 'ALERT_CLOSED', DIBATALKAN: 'ALERT_CANCELLED' };
const staff = ['ADMIN', 'KETUA_RT'];
const cfg = () => ({
  subject: 'https://komplekguard-frontend.vercel.app/',
  publicKey: process.env.KG_VAPID_PUBLIC_KEY,
  privateKey: process.env.KG_VAPID_PRIVATE_KEY,
});
function publicKey() {
  const keys = cfg();
  return process.env.VERCEL_ENV !== 'preview' && keys.publicKey && keys.privateKey
    ? keys.publicKey : null;
}

function audience(alert, pilot, verified) {
  const rules = [{ role: 'ADMIN' }];
  const area = alert.neighborhoodId;
  const residents = alert.isPublic === true && !alert.isFalseAlarm && verified !== 'DITOLAK';
  if (area) {
    rules.push({ neighborhoodId: area, role: { in: residents
      ? ['KETUA_RT', 'SATPAM', 'WARGA'] : ['KETUA_RT', 'SATPAM'] } });
  } else if (pilot && residents) {
    // Only a single site with no neighborhood records may use the pilot audience.
    rules.push({ neighborhoodId: null, role: { in: ['WARGA', 'SATPAM'] } });
  }
  return { isActive: true, id: { not: alert.userId }, OR: rules };
}

function validSubscription(sub) {
  if (!sub || typeof sub.endpoint !== 'string' || sub.endpoint.length > 1800) return false;
  try {
    const u = new URL(sub.endpoint);
    if (u.protocol !== 'https:' || u.port || u.username || u.password || u.hash ||
        u.pathname.length < 2 || u.href !== sub.endpoint) return false;
    if (!['fcm.googleapis.com','updates.push.services.mozilla.com','push.apple.com'].includes(u.hostname) &&
        !u.hostname.endsWith('.push.apple.com') && !u.hostname.endsWith('.notify.windows.com')) return false;
    const { p256dh, auth } = sub.keys || {};
    return typeof p256dh === 'string' && /^[\w-]{87}$/.test(p256dh) &&
      Buffer.from(p256dh, 'base64url')[0] === 4 &&
      typeof auth === 'string' && /^[\w-]{22}$/.test(auth);
  } catch { return false; }
}

// Lock screens receive only fixed text and an opaque inbox ID, never incident text or coordinates.
async function deliver(db, rows, send = webpush.sendNotification, testDevice = null) {
  if (!rows.length || !publicKey()) return;
  const byUser = new Map(rows.map(n => [n.userId, n]));
  const devices = await db.pushSubscription.findMany({
    where: { userId: { in: [...byUser.keys()] }, user: { isActive: true },
      ...(testDevice || {}) },
    include: { user: { select: { role: true } } },
  });
  for (let i = 0; i < devices.length; i += 8) {
    await Promise.allSettled(devices.slice(i, i + 8).map(async device => {
      const { endpoint, p256dh, auth, userId, surface } = device;
      const sub = { endpoint, keys: { p256dh, auth } };
      const row = byUser.get(userId);
      if (!row || !validSubscription(sub)) return;
      if (testDevice && (surface !== 'resident' || endpoint !== testDevice.endpoint ||
          auth !== testDevice.auth)) return;
      if (surface === 'panel' && !staff.includes(device.user.role)) return;
      const [title, body] = testDevice
        ? ['Uji KomplekGuard AI', 'Notifikasi perangkat ini berhasil diterima. Ini hanya uji coba.']
        : messages[row.type] || messages.GUARDIAN_VERIFY;
      try {
        await send(sub, JSON.stringify({ id: row.id, title, body }), {
          vapidDetails: cfg(), TTL: testDevice ? 60 : 600, urgency: 'high', timeout: 5000,
        });
      } catch (err) {
        if (err.statusCode === 404 || err.statusCode === 410) {
          await db.pushSubscription.deleteMany({ where: { endpoint, userId, auth } });
        } else {
          console.warn('Push not delivered', Number(err.statusCode) || 'network');
        }
      }
    }));
  }
}

// The delay gives the user time to close the tab. Re-read the binding after
// the delay so logout, device rotation or switching accounts cancels the test.
async function scheduleDeviceTest(db, userId, endpoint, enqueue = background) {
  if (!publicKey() || typeof endpoint !== 'string' || !endpoint || endpoint.length > 1800) return false;
  const where = { endpoint, userId, surface: 'resident' };
  const device = await db.pushSubscription.findFirst({ where, select: { auth: true } });
  if (!device) return false;
  enqueue(async () => {
    await new Promise(resolve => setTimeout(resolve, 8000));
    await deliver(db, [{ userId, id: '' }], webpush.sendNotification,
      { endpoint, surface: 'resident', auth: device.auth });
  });
  return true;
}

async function broadcast(db, alert, type) {
  if (!messages[type]) return;
  const pilot = !alert.neighborhoodId && (await db.neighborhood.count()) === 0;
  const verification = type === 'ALERT_NEW' ? 'BELUM_DIVERIFIKASI'
    : verificationFor(alert.id, await findVerificationMap(db, [alert.id])).status;
  if (type === 'ALERT_VERIFIED' && verification !== 'TERVERIFIKASI') return;
  const users = await db.user.findMany({
    where: audience(alert, pilot, verification), select: { id: true, role: true },
  });
  if (!users.length) return;
  const rows = await db.notification.createManyAndReturn({
    data: users.map(u => {
      const kind = type === 'ALERT_NEW' && staff.includes(u.role) ? 'ALERT_REVIEW' : type;
      const [title, message] = messages[kind];
      return { userId: u.id, alertId: alert.id, type: kind, title, message };
    }),
    select: { id: true, userId: true, type: true },
  });
  await deliver(db, rows);
}

// A rejected push or inbox write must never turn a saved report into a failed request.
function background(work) {
  if (process.env.VERCEL_ENV === 'preview') return;
  const task = Promise.resolve().then(work).catch(() => console.warn('Notification task failed'));
  try { waitUntil(task); } catch { /* The promise still runs in standalone Express. */ }
}
module.exports = { scheduleDeviceTest, messages, statusType, staff, publicKey, validSubscription, audience, deliver, broadcast, background };
