const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const vm = require('node:vm');
const script = readFileSync(require.resolve('../web/kg-push.js'), 'utf8');
const publicKey = Buffer.alloc(65, 4).toString('base64url');

function browser({ permission = 'granted', owner, failures = [], expired = false, root = false, late = false } = {}) {
  const count = { requests: 0, subscribe: 0, remove: 0 };
  let subscription, now = 100000, resets = 0;
  const storage = new Map();
  if (owner) storage.set('kg.push.user.v1', owner);
  function create(key) {
    return { endpoint: 'device', expirationTime: expired ? 1 : null,
      options: { applicationServerKey: key },
      async unsubscribe() { count.remove++; subscription = null; return true; },
      toJSON() { return { endpoint: this.endpoint }; } };
  }
  if (owner) subscription = create(Buffer.alloc(65, 4));
  const reg = { scope: root ? 'https://test/' : 'https://test/kg-push/',
    active: { state: 'activated' }, async update() {},
    async unregister() { resets++; return true; }, async getNotifications() { return []; },
    pushManager: {
      async getSubscription() { return subscription; },
      async subscribe(options) {
        count.subscribe++;
        if (late) subscription = create(options.applicationServerKey);
        if (failures.length) throw new DOMException('private endpoint', failures.shift());
        subscription = create(options.applicationServerKey);
        return subscription;
      },
    } };
  const Notification = { permission,
    async requestPermission() { count.requests++; this.permission = 'granted'; return this.permission; } };
  const context = {
    URL, Uint8Array, atob, setTimeout: fn => fn(), clearTimeout() {}, Notification,
    location: { origin: 'https://test' }, window: { PushManager: {}, isSecureContext: true, Notification },
    Date: { now: () => now },
    localStorage: { getItem: k => storage.get(k), setItem: (k,v) => storage.set(k,v), removeItem: k => storage.delete(k) },
    navigator: { serviceWorker: { async register() { return reg; }, async getRegistration() { return reg; } } },
  };
  vm.runInNewContext(script, context);
  return { count, advance(ms) { now += ms; }, resets: () => resets, async run(action, key = publicKey, user = 'ell') {
    return JSON.parse(await context.window.kgPush(action, key, user));
  } };
}

test('only an explicit click prompts and subsequent sync reuses the device', async () => {
  const b = browser({ permission: 'default' });
  assert.equal((await b.run('status')).active, false);
  assert.equal(b.count.requests, 0);
  assert.equal((await b.run('enable')).active, true);
  assert.equal((await b.run('status')).subscription.endpoint, 'device');
  assert.equal((await b.run('enable')).active, true);
  assert.deepEqual(b.count, { requests: 1, subscribe: 1, remove: 0 });
});
test('blocked permission has actionable guidance and is not requested again', async () => {
  const b = browser({ permission: 'denied' });
  assert.match((await b.run('enable')).error, /diblokir/);
  assert.equal(b.count.requests, 0);
});
test('transient registration failure retries once, persistent error is safe and specific', async () => {
  const b = browser({ failures: ['AbortError'] });
  assert.equal((await b.run('enable')).active, true);
  assert.equal(b.count.subscribe, 2);
  const failing = browser({ failures: Array(3).fill('AbortError') });
  const result = await failing.run('enable');
  assert.match(result.error, /AbortError/);
  assert.doesNotMatch(result.error, /private endpoint/);
  assert.equal(failing.count.subscribe, 3);
});
test('a stale key or expiry requires reactivation, does not silently claim success', async () => {
  const key = Buffer.alloc(65, 5);
  key[0] = 4;
  for (const expired of [true, false]) {
    const b = browser({ owner: 'ell', expired });
    const k = expired ? publicKey : key.toString('base64url');
    assert.match((await b.run('status', k)).error, /diperbarui/);
    assert.equal((await b.run('enable', k)).active, true);
    assert.equal(b.count.remove, 1);
    assert.equal(b.count.subscribe, 1);
  }
});
test('logout and account switch remove only the dedicated subscription', async () => {
  const previous = browser({ owner: 'other' });
  assert.equal((await previous.run('status')).active, false);
  assert.equal(previous.count.remove, 1);
  const b = browser({ owner: 'ell' });
  assert.equal((await b.run('off')).endpoint, 'device');
  assert.equal(b.count.remove, 1);
  const root = browser({ owner: 'ell', root: true });
  await root.run('off');
  assert.equal(root.count.remove, 0);
});

test('two aborts recover using only the empty resident worker', async () => {
  const b = browser({ failures: ['AbortError', 'AbortError'] });
  assert.equal((await b.run('enable')).subscription.endpoint, 'device');
  assert.equal(b.resets(), 1);
  assert.equal((await b.run('status')).active, true);
  assert.equal(b.count.subscribe, 3);
  const root = browser({ root: true, failures: ['AbortError', 'AbortError'] });
  assert.ok((await root.run('enable')).error);
  assert.equal(root.resets(), 0);
});
test('a late valid subscription survives an aborted response', async () => {
  const b = browser({ late: true, failures: ['AbortError'] });
  assert.equal((await b.run('enable')).active, true);
  assert.equal(b.count.subscribe, 1);
  assert.equal(b.resets(), 0);
});
test('an unsuccessful opt-in gets one delayed recovery without a new permission prompt', async () => {
  const b = browser({ failures: Array(3).fill('NetworkError') });
  assert.match((await b.run('enable')).error, /NetworkError/);
  assert.equal((await b.run('status')).active, false);
  b.advance(40000);
  assert.equal((await b.run('status')).active, true);
  assert.equal(b.resets(), 0);
  assert.equal(b.count.requests, 0);
  const stuck = browser({ failures: Array(4).fill('AbortError') });
  await stuck.run('enable');
  stuck.advance(40000);
  assert.match((await stuck.run('status')).error, /AbortError/);
  stuck.advance(40000);
  assert.equal((await stuck.run('status')).active, false);
  assert.equal(stuck.count.subscribe, 4);
});
test('delayed recovery cannot cross logout, account switch or expiry', async () => {
  for (const mode of ['off', 'switch', 'expired']) {
    const b = browser({ failures: Array(3).fill('AbortError') });
    await b.run('enable');
    if (mode === 'off') await b.run('off');
    if (mode === 'switch') await b.run('status', publicKey, 'other');
    b.advance(mode === 'expired' ? 301000 : 40000);
    assert.equal((await b.run('status')).active, false);
    assert.equal(b.count.subscribe, 3);
  }
});
test('activation, polling and opt-out serialize without a duplicate subscription', async () => {
  const b = browser();
  const rows = await Promise.all(['enable','status','enable','off','status'].map(op => b.run(op)));
  assert.deepEqual(rows.map(r => r.active), [true,true,true,false,false]);
  assert.equal(b.count.subscribe, 1);
  assert.equal(b.count.remove, 1);
});
