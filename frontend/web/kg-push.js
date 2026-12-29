(() => {
  if (typeof window === 'undefined') return;
  const scope = '/kg-push/';
  const ownerKey = 'kg.push.user.v1';
  const retryKey = 'kg.push.retry.v1';
  const dedicated = reg => reg?.scope === new URL(scope, location.origin).href;
  const transient = err => ['AbortError', 'InvalidStateError', 'NetworkError'].includes(err.name);
  let checkedForUpdate = false;

  async function install() {
    const reg = await navigator.serviceWorker.register('/kg-push-sw.js', { scope });
    if (!dedicated(reg)) throw new Error('scope');
    if (reg.active?.state === 'activated') return reg;
    const worker = reg.installing || reg.waiting || reg.active;
    if (!worker) throw new Error('worker');
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => finish(false), 15000);
      function finish(ok) {
        clearTimeout(timer);
        worker.removeEventListener('statechange', check);
        if (ok) resolve(); else reject(new Error('worker'));
      }
      function check() {
        if (worker.state === 'activated') finish(true);
        if (worker.state === 'redundant') finish(false);
      }
      worker.addEventListener('statechange', check);
      check();
    });
    return reg;
  }

  const blocked = 'Izin diblokir. Izinkan notifikasi situs ini di Chrome dan notifikasi Chrome di pengaturan HP.';
  const delay = ms => new Promise(resolve => setTimeout(resolve, ms));

  function decode(value) {
    const data = value.trim().replace(/-/g, '+').replace(/_/g, '/');
    const key = Uint8Array.from(atob(data.padEnd(Math.ceil(data.length / 4) * 4, '=')), c => c.charCodeAt(0));
    if (key.length !== 65 || key[0] !== 4) throw new Error('key');
    return key;
  }

  function stale(sub, bytes) {
    if (sub.expirationTime != null && sub.expirationTime <= Date.now()) return true;
    const key = sub.options?.applicationServerKey;
    if (!key) return false;
    const actual = new Uint8Array(key);
    return actual.length !== bytes.length || actual.some((v, i) => v !== bytes[i]);
  }

  async function remove(reg, sub) {
    if (sub && !(await sub.unsubscribe()) && await reg.pushManager.getSubscription()) {
      throw new Error('unsubscribe');
    }
    localStorage.removeItem(ownerKey);
    localStorage.removeItem(retryKey);
    try { for (const n of await reg.getNotifications()) n.close(); } catch { /* optional */ }
  }

  async function subscribe(reg, bytes, interactive) {
    const options = { userVisibleOnly: true, applicationServerKey: bytes };
    for (let attempt = 0; ; attempt++) {
      try {
        return await reg.pushManager.subscribe(options);
      } catch (err) {
        if (!transient(err) || Notification.permission !== 'granted') throw err;
        // Some browsers finish registration despite aborting the promise.
        await delay([900, 2400, 500][attempt]);
        const current = await reg.pushManager.getSubscription();
        if (current && !stale(current, bytes)) return current;
        if (attempt >= 2 || !interactive) throw err;
        if (current) await remove(reg, current);
        if (attempt === 1 && err.name !== 'NetworkError' && navigator.onLine !== false) {
          // Only recycle an empty, dedicated worker, never the Flutter root
          // worker or a functioning subscription belonging to another tab.
          const old = await navigator.serviceWorker.getRegistration(scope);
          if (!dedicated(old) || !old.unregister) throw err;
          const late = await old.pushManager.getSubscription();
          if (late && !stale(late, bytes)) return late;
          if (late || !(await old.unregister())) throw err;
          checkedForUpdate = false;
          reg = await install();
        }
      }
    }
  }

  async function perform(action, key, user, stage) {
    if (action === 'take') {
      const url = new URL(window.location.href);
      const id = url.searchParams.get('kg_notice');
      if (id) {
        url.searchParams.delete('kg_notice');
        history.replaceState(history.state, '', url.href);
      }
      return { id: id && /^[a-zA-Z0-9_-]{1,90}$/.test(id) ? id : null };
    }
    if (!window.isSecureContext || !navigator.serviceWorker ||
        !window.PushManager || !window.Notification) {
      return { error: 'Browser ini belum mendukung notifikasi. Di iPhone, tambahkan situs ke Layar Utama lalu buka dari ikonnya.' };
    }
    const interactive = action === 'enable';
    if (action !== 'off' && (!user || !key)) {
      return { error: 'Konfigurasi notifikasi belum tersedia. Muat ulang lonceng.' };
    }
    stage.message = 'Izinkan penyimpanan data situs di browser lalu coba lagi.';
    // A failed opt-in gets one delayed recovery on inbox refresh. No new
    // permission request, no retry after logout, opt-out or account switch.
    let retry;
    try { retry = JSON.parse(localStorage.getItem(retryKey) || 'null'); } catch (_) {}
    if (action === 'off' || interactive || retry?.user !== user ||
        Notification.permission !== 'granted' || retry?.until < Date.now()) {
      localStorage.removeItem(retryKey);
      retry = null;
    }
    if (action !== 'off' && Notification.permission === 'denied') return { error: blocked };
    const recover = action === 'status' && retry?.user === user &&
      retry.after <= Date.now() && navigator.onLine !== false;
    if (recover) localStorage.removeItem(retryKey);
    const enable = interactive || recover;
    stage.message = 'Layanan latar belakang belum siap. Buka situs langsung di Chrome, muat ulang dan coba lagi.';
    const reg = enable ? await install() : await navigator.serviceWorker.getRegistration(scope);
    if (!dedicated(reg)) {
      return enable ? { error: stage.message } : { active: false };
    }
    if (action === 'status' && !checkedForUpdate && reg.active) {
      checkedForUpdate = true;
      reg.update().catch(() => {});
    }
    stage.message = 'Pendaftaran perangkat tidak terbaca. Coba lagi dengan koneksi stabil.';
    let sub = await reg.pushManager.getSubscription();
    const endpoint = sub?.endpoint;
    if (action === 'off') {
      await remove(reg, sub);
      return { active: false, endpoint };
    }
    stage.message = 'Izinkan penyimpanan data situs di browser lalu coba lagi.';
    const owner = localStorage.getItem(ownerKey);
    if (sub && owner !== user) {
      await remove(reg, sub);
      sub = null;
    }
    stage.message = 'Kunci notifikasi situs tidak valid. Muat ulang halaman.';
    const bytes = decode(key);
    if (!enable && (!sub || stale(sub, bytes) || Notification.permission !== 'granted')) {
      return owner === user ? { error: 'Pendaftaran perlu diperbarui. Tekan Aktifkan notifikasi.' }
        : { active: false };
    }
    if (enable) {
      stage.message = 'Layanan push HP belum dapat mendaftar. Cek koneksi, izin notifikasi Chrome dan pembaruan browser, lalu coba lagi.';
      if (sub && stale(sub, bytes)) {
        await remove(reg, sub);
        sub = null;
      }
      if (!sub) {
        try {
          sub = await subscribe(reg, bytes, interactive);
        } catch (err) {
          if (transient(err) && Notification.permission === 'granted') {
            if (interactive) {
              localStorage.setItem(retryKey, JSON.stringify({
                user, after: Date.now() + 30000, until: Date.now() + 300000,
              }));
            }
            stage.message = interactive
              ? 'Notifikasi HP belum aktif. Biarkan beranda terbuka untuk satu percobaan otomatis. Lonceng tetap menerima laporan.'
              : 'Notifikasi HP belum aktif. Coba jaringan lain, lalu tekan Aktifkan notifikasi. Lonceng tetap tersedia.';
          }
          throw err;
        }
      }
      localStorage.removeItem(retryKey);
      stage.message = 'Izinkan penyimpanan data situs di browser lalu coba lagi.';
      localStorage.setItem(ownerKey, user);
    }
    if (localStorage.getItem(ownerKey) !== user || !sub) return { active: false };
    return { active: true, subscription: sub.toJSON() };
  }

  let pending;
  window.kgPush = async (action, key, user) => {
    const stage = { message: 'Buka situs di browser biasa melalui HTTPS.' };
    try {
      if (action === 'take') return JSON.stringify(await perform(action, key, user, stage));
      // Ask for permission directly in the click handler, before awaiting a lock.
      let permission;
      if (action === 'enable' && window.isSecureContext && window.Notification &&
          window.PushManager && navigator.serviceWorker && user && key &&
          Notification.permission === 'default') {
        stage.message = blocked;
        permission = Notification.requestPermission();
      }
      const run = async () => {
        if (permission) {
          const result = await permission;
          if (result !== 'granted') return { error: result === 'denied'
            ? blocked : 'Pilih Izinkan saat diminta, kemudian coba lagi.' };
        }
        const work = () => perform(action, key, user, stage);
        return navigator.locks?.request
          ? navigator.locks.request('kg-push-registration', work) : work();
      };
      const task = pending ? pending.then(run, run) : run();
      pending = task;
      try { return JSON.stringify(await task); }
      finally { if (pending === task) pending = null; }
    } catch (err) {
      const reason = err.name === 'NotAllowedError' ? blocked : stage.message;
      return JSON.stringify({ error: reason + ' (' + (err.name || 'Error') + ')' });
    }
  };
})();
