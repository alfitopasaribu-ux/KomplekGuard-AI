(() => {
  if (typeof window === 'undefined') return;
  const scope = '/kg-push/';
  const ownerKey = 'kg.push.user.v1';
  let checkedForUpdate = false;

  async function install() {
    const reg = await navigator.serviceWorker.register('/kg-push-sw.js', { scope });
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

  async function perform(action, key, user) {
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
    // Request permission directly from a button click, before any asynchronous work.
    if (action === 'enable' && Notification.permission !== 'granted') {
      const permission = await Notification.requestPermission();
      if (permission !== 'granted') return { error: permission === 'denied'
        ? 'Izin diblokir. Izinkan notifikasi di pengaturan situs.'
        : 'Izin notifikasi belum diberikan.' };
    }
    const reg = action === 'enable' ? await install()
      : await navigator.serviceWorker.getRegistration(scope);
    // A root worker can also match getRegistration. Never change its subscription.
    if (reg?.scope !== new URL(scope, location.origin).href) return { active: false };
    // Existing subscribers don't visit /kg-push/. Refresh just this worker
    // once per page without re-prompting or delaying the inbox.
    if (action === 'status' && !checkedForUpdate && reg.active) {
      checkedForUpdate = true;
      reg.update().catch(() => { /* Keep the active worker when offline. */ });
    }
    let sub = await reg.pushManager.getSubscription();
    const owner = localStorage.getItem(ownerKey);
    if (action === 'off' || (sub && owner !== user)) {
      const endpoint = sub?.endpoint;
      if (sub && !(await sub.unsubscribe()) && await reg.pushManager.getSubscription()) {
        throw new Error('unsubscribe');
      }
      localStorage.removeItem(ownerKey);
      sub = null;
      if (reg.getNotifications) {
        try { for (const n of await reg.getNotifications()) n.close(); } catch { /* optional */ }
      }
      if (action === 'off') return { active: false, endpoint };
    }
    if (action === 'enable' && user && key) {
      const data = key.replace(/-/g, '+').replace(/_/g, '/');
      const bytes = Uint8Array.from(atob(data), c => c.charCodeAt(0));
      if (!sub) sub = await reg.pushManager.subscribe({
        userVisibleOnly: true, applicationServerKey: bytes,
      });
      localStorage.setItem(ownerKey, user);
    }
    if (!sub || Notification.permission !== 'granted') return { active: false };
    return { active: true, subscription: sub.toJSON() };
  }

  window.kgPush = async (action, key, user) => {
    try { return JSON.stringify(await perform(action, key, user)); }
    catch { return JSON.stringify({ error: 'Gagal mengatur notifikasi. Periksa izin browser dan koneksi lalu coba lagi.' }); }
  };
})();
