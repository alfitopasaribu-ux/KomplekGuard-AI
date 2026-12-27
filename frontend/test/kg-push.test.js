const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const vm = require('node:vm');
const script = readFileSync(require.resolve('../web/kg-push.js'), 'utf8');
const publicKey = Buffer.alloc(65, 4).toString('base64url');

function browser({ permission = 'granted', owner, failures = [], expired = false, root = false } = {}) {
  const count = { requests: 0, subscribe: 0, remove: 0 };
  let subscription;
  function create(key) {
    return { endpoint: 'device', expirationTime: expired ? 1 : null,
      options: { applicationServerKey: key },
      async unsubscribe() { count.remove++; subscription = null; return true; },
      toJSON() { return { endpoint: this.endpoint }; } };
  }
  if (owner) subscription = create(Buffer.alloc(65, 4));
  const reg = { scope: root ? 'https://test/' : 'https://test/kg-push/',
    active: { state: 'activated' }, async update() {}, async getNotifications() { return []; },
    pushManager: {
      async getSubscription() { return subscription; },
      async subscribe(options) {
        count.subscribe++;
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
    localStorage: { getItem: () => owner, setItem(k, v) { owner = v; }, removeItem() { owner = null; } },
    navigator: { serviceWorker: { async register() { return reg; }, async getRegistration() { return reg; } } },
  };
  vm.runInNewContext(script, context);
  return { count, async run(action, key = publicKey) {
    return JSON.parse(await context.window.kgPush(action, key, 'ell'));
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
  const failing = browser({ failures: ['AbortError', 'AbortError'] });
  const result = await failing.run('enable');
  assert.match(result.error, /AbortError/);
  assert.doesNotMatch(result.error, /private endpoint/);
  assert.equal(failing.count.subscribe, 2);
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
