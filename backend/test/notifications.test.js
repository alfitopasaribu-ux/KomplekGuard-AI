const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const webpush = require('web-push');
const { audience, validSubscription, deliver, broadcast, background } = require('../src/notifications/delivery');

const keys = webpush.generateVAPIDKeys();
process.env.KG_VAPID_PUBLIC_KEY = keys.publicKey;
process.env.KG_VAPID_PRIVATE_KEY = keys.privateKey;
const sub = { endpoint: 'https://fcm.googleapis.com/fcm/send/simulated', keys: {
  p256dh: webpush.generateVAPIDKeys().publicKey, auth: crypto.randomBytes(16).toString('base64url'),
}};
const alert = { id: 'a', userId: 'owner', neighborhoodId: null, isPublic: true, isFalseAlarm: false };

test('only the pilot can include unassigned residents, never the reporter or inactive users', () => {
  const pilot = audience(alert, true);
  assert.equal(pilot.isActive, true);
  assert.deepEqual(pilot.id, { not: 'owner' });
  assert.deepEqual(pilot.OR, [{ role: 'ADMIN' }, { neighborhoodId: null, role: { in: ['WARGA','SATPAM'] } }]);
  assert.deepEqual(audience(alert, false).OR, [{ role: 'ADMIN' }]);
  assert.deepEqual(audience({ ...alert, neighborhoodId: 'east' }, false).OR[1],
    { neighborhoodId: 'east', role: { in: ['KETUA_RT', 'SATPAM', 'WARGA'] } });
});
test('private, false and rejected reports do not broadcast to residents', () => {
  for (const change of [{ isPublic: false }, { isFalseAlarm: true }, { rejected: true }]) {
    const result = audience({ ...alert, ...change, neighborhoodId: 'east' }, false,
      change.rejected ? 'DITOLAK' : 'BELUM_DIVERIFIKASI');
    assert.deepEqual(result.OR[1].role.in, ['KETUA_RT', 'SATPAM']);
  }
});
test('a new report creates a staff review and an explicitly unverified resident notice without opt-in', async () => {
  let rows;
  await broadcast({
    neighborhood: { count: async () => 0 },
    user: { findMany: async () => [{ id: '1', role: 'ADMIN' }, { id: '2', role: 'WARGA' }] },
    notification: { createManyAndReturn: async ({ data }) => (rows = data) },
    pushSubscription: { findMany: async () => [] },
  }, alert, 'ALERT_NEW');
  assert.deepEqual(rows.map(n => n.type), ['ALERT_REVIEW','ALERT_NEW']);
  assert.match(rows[1].message, /Belum diverifikasi/);
  assert.equal(rows[1].alertId, alert.id);
});
test('only supported push providers, HTTPS and browser keys are accepted', () => {
  assert.ok(validSubscription(sub));
  for (const endpoint of ['http://fcm.googleapis.com/send','https://example.com/push',
    'https://fcm.googleapis.com.example.com/fake','https://user@push.apple.com/fake']) {
    assert.equal(validSubscription({ ...sub, endpoint }), false);
  }
  assert.equal(validSubscription({ ...sub, keys: {} }), false);
});
test('encrypted Web Push request can be built locally, no private incident data on lock screen', async () => {
  const device = { endpoint: sub.endpoint, ...sub.keys, userId: '2', surface: 'resident' };
  let called = 0;
  await deliver({ pushSubscription: { findMany: async () => [device] } },
    [{ userId: '2', id: 'notice', type: 'ALERT_NEW', message: 'PRIVATE', alertId: 'PRIVATE' }],
    async (to, body, options) => {
      const details = webpush.generateRequestDetails(to, body, options);
      if (!body.includes('PRIVATE') && JSON.parse(body).id === 'notice' &&
          details.headers['Content-Encoding'] === 'aes128gcm' && details.body.length > 0) called++;
    });
  assert.equal(called, 1);
});
test('expired devices are removed and a delivery failure does not stop the other devices', async () => {
  const deleted = [], sent = [];
  const devices = [1,2,3].map(i => ({ endpoint: sub.endpoint + i, ...sub.keys, userId: 'a', surface: 'resident' }));
  await deliver({ pushSubscription: { findMany: async () => devices,
    deleteMany: async ({ where }) => deleted.push(where.endpoint) } },
    [{ userId: 'a', id: 'test', type: 'ALERT_NEW' }], async ({ endpoint }) => {
      if (endpoint.endsWith('1')) throw { statusCode: 410 };
      sent.push(endpoint);
    });
  assert.deepEqual(deleted, [devices[0].endpoint]);
  assert.equal(sent.length, 2);
});
test('preview deployments cannot send background broadcasts', async () => {
  const old = process.env.VERCEL_ENV;
  process.env.VERCEL_ENV = 'preview';
  let called = false;
  background(() => { called = true; });
  await Promise.resolve();
  if (old === undefined) delete process.env.VERCEL_ENV; else process.env.VERCEL_ENV = old;
  assert.equal(called, false);
});

test('a test push is scoped to one authenticated resident device and does not create a report', async () => {
  const { scheduleDeviceTest } = require('../src/notifications/delivery');
  const device = { userId: 'owner', endpoint: sub.endpoint, surface: 'resident', ...sub.keys };
  const db = { pushSubscription: { findFirst: async ({ where }) =>
    Object.entries(where).every(([k, v]) => device[k] === v) ? device : null,
    findMany: async () => [device, { ...device, surface: 'panel' },
      { ...device, auth: 'changed' }, { ...device, userId: 'other' },
      { ...device, endpoint: sub.endpoint + '2' }] } };
  const scheduled = [];
  assert.equal(await scheduleDeviceTest(db, 'other', sub.endpoint, fn => scheduled.push(fn)), false);
  assert.equal(await scheduleDeviceTest(db, 'owner', sub.endpoint, fn => scheduled.push(fn)), true);
  assert.equal(scheduled.length, 1);
  const sent = [];
  await deliver(db, [{ userId: 'owner', id: '' }], async (target, body) => sent.push(JSON.parse(body)),
    { endpoint: sub.endpoint, surface: 'resident', auth: sub.keys.auth });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].id, '');
  assert.match(sent[0].title, /^Uji/);
});
