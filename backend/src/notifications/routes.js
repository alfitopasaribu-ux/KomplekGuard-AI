const express = require('express');
const { timingSafeEqual } = require('node:crypto');
const db = require('../config/database');
const { authMiddleware } = require('../middleware/auth.middleware');
const { sendSuccess, sendError } = require('../utils/response');
const { scheduleDeviceTest, messages, staff, publicKey, validSubscription, deliver, broadcast, background } = require('./delivery');
const router = express.Router();

function panelOnly(req, res, next) {
  const secret = process.env.KG_PANEL_PUSH_SECRET;
  const key = req.get('x-kg-panel-key') || '';
  if (!secret || !key || Buffer.byteLength(key) !== Buffer.byteLength(secret) ||
      !timingSafeEqual(Buffer.from(key), Buffer.from(secret))) {
    return sendError(res, 'Akses panel ditolak.', 403);
  }
  req.user = { id: req.get('x-kg-staff') };
  req.panel = true;
  next();
}

const recentTests = new Map();

async function handler(req, res) {
  res.set('Cache-Control', 'private, no-store');
  const id = req.user?.id;
  if (typeof id !== 'string' || !id) return sendError(res, 'Sesi tidak valid.', 401);
  try {
    const me = await db.user.findUnique({ where: { id },
      select: { isActive: true, role: true, neighborhoodId: true } });
    if (!me?.isActive || (req.panel && !staff.includes(me.role))) {
      return sendError(res, 'Akses ditolak.', 403);
    }
    const surface = req.panel ? 'panel' : 'resident';
    const op = req.method === 'GET' ? 'list' : req.body?.op;
    const input = req.body || {};
    const where = { userId: id, type: { in: Object.keys(messages) } };
    if (me.role !== 'ADMIN') {
      // Recheck scope when opening an old notification after an account moves.
      const areas = [{ userId: id }];
      if (me.neighborhoodId) areas.push({ neighborhoodId: me.neighborhoodId });
      else if (!req.panel && await db.neighborhood.count() === 0) areas.push({ neighborhoodId: null });
      where.alert = { is: { OR: areas } };
    }
    if (op === 'list') {
      const items = await db.notification.findMany({ where, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
        take: 40, select: { id: true, alertId: true, type: true, createdAt: true, isRead: true } });
      return sendSuccess(res, 'Notifikasi', {
        publicKey: publicKey(), userId: id, items: items.map(n => ({
          ...n, title: messages[n.type][0], message: messages[n.type][1],
        })),
      });
    }
    if (op === 'read' && typeof input.id === 'string') {
      const item = await db.notification.findFirst({ where: { ...where, id: input.id },
        select: { id: true, alertId: true } });
      if (!item) return sendError(res, 'Notifikasi tidak tersedia.', 404);
      await db.notification.updateMany({ where: { id: item.id, userId: id, isRead: false },
        data: { isRead: true, readAt: new Date() } });
      return sendSuccess(res, 'Sudah dibaca', item);
    }
    if (['test', 'bind'].includes(op) && input.expectedUserId != null && input.expectedUserId !== id) {
      return sendError(res, 'Akun berubah. Muat ulang halaman.', 409);
    }
    if (op === 'test' && !req.panel) {
      const now = Date.now();
      for (const [uid, until] of recentTests) if (until <= now) recentTests.delete(uid);
      if (recentTests.has(id)) return sendError(res, 'Tunggu 30 detik sebelum menguji lagi.', 429);
      recentTests.set(id, now + 30000);
      if (!await scheduleDeviceTest(db, id, input.endpoint)) {
        recentTests.delete(id);
        return sendError(res, 'Perangkat belum terdaftar. Muat ulang lonceng.', 409);
      }
      return sendSuccess(res, 'Uji dijadwalkan', { scheduled: true });
    }
    if (op === 'bind' && validSubscription(input.subscription)) {
      if (!publicKey()) return sendError(res, 'Notifikasi perangkat belum tersedia.', 503);
      const { endpoint, keys } = input.subscription;
      const record = { userId: id, surface, auth: keys.auth, p256dh: keys.p256dh };
      await db.pushSubscription.upsert({ where: { endpoint },
        update: record, create: { endpoint, ...record } });
      return sendSuccess(res, 'Notifikasi aktif', { active: true });
    }
    if (op === 'unbind' && typeof input.endpoint === 'string') {
      await db.pushSubscription.deleteMany({ where: { userId: id, surface, endpoint: input.endpoint } });
      return sendSuccess(res, 'Notifikasi dinonaktifkan');
    }
    if (op === 'review' && req.panel && typeof input.id === 'string') {
      const notification = await db.notification.findFirst({
        where: { id: input.id, type: 'GUARDIAN_VERIFY' },
        select: { id: true, userId: true, type: true, alert: {
          select: { id: true, userId: true, isPublic: true, isFalseAlarm: true, neighborhoodId: true } } },
      });
      if (!notification?.alert || (me.role !== 'ADMIN' && (!me.neighborhoodId ||
          me.neighborhoodId !== notification.alert.neighborhoodId))) return sendError(res, 'Ditolak.', 403);
      background(async () => {
        await Promise.all([deliver(db, [notification]),
          input.verified === true ? broadcast(db, notification.alert, 'ALERT_VERIFIED') : null]);
      });
      return sendSuccess(res, 'Diterima');
    }
    return sendError(res, 'Permintaan notifikasi tidak valid.', 400);
  } catch {
    return sendError(res, 'Notifikasi belum tersedia. Coba lagi.', 503);
  }
}
router.get('/', authMiddleware, handler);
router.post('/', authMiddleware, handler);
router.get('/panel', panelOnly, handler);
router.post('/panel', panelOnly, handler);
module.exports = router;
