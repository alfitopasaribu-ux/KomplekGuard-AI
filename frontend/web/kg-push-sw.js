// This worker owns only /kg-push/. The website's offline cache remains separate.
const target = '/';
const noticeId = /^[a-zA-Z0-9_-]{1,90}$/;
self.addEventListener('install', event => event.waitUntil(self.skipWaiting()));
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));
self.addEventListener('push', event => {
  let payload;
  try { payload = event.data.json(); } catch { payload = {}; }
  const id = noticeId.test(payload?.id || '') ? payload.id : '';
  event.waitUntil(self.registration.showNotification(payload?.title || 'KomplekGuard AI', {
    body: payload?.body || 'Periksa notifikasi di KomplekGuard AI.',
    icon: '/icons/Icon-192.png',
    tag: 'kg-' + id,
    data: { id },
  }));
});
self.addEventListener('notificationclick', event => {
  event.notification.close();
  const url = new URL(target, self.location.origin);
  const id = event.notification.data?.id;
  if (id && noticeId.test(id)) url.searchParams.set('kg_notice', id);
  // Do not replace a tab in which someone may be drafting a report.
  event.waitUntil(self.clients.openWindow(url.href));
});
