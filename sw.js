const C = 'taxi-v5';
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(k => Promise.all(k.filter(x => x !== C).map(x => caches.delete(x)))).then(() => clients.claim())));
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  // لا نخزّن لوحة الإدارة ولا صفحة المتابعة ولا قاعدة البيانات
  if (e.request.method !== 'GET' || u.origin !== location.origin || /admin|panel-|track/.test(u.pathname)) return;
  e.respondWith(fetch(e.request).then(r => { const c = r.clone(); caches.open(C).then(x => x.put(e.request, c)); return r; }).catch(() => caches.match(e.request)));
});

self.addEventListener('push', e => {
  let d = {}; try { d = e.data.json() } catch (_) { d = { body: e.data ? e.data.text() : '' } }
  e.waitUntil(self.registration.showNotification(d.title || 'بنغازي تاكسي', { body: d.body || '', icon: 'icon-192.png', badge: 'icon-192.png', tag: d.tag, lang: 'ar', dir: 'rtl', vibrate: [200, 100, 200], renotify: !!d.tag, data: { url: d.url || 'app.html' } }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  const u = new URL((e.notification.data && e.notification.data.url) || 'app.html', self.registration.scope).href;
  e.waitUntil(clients.matchAll({ type: 'window', includeUncontrolled: true }).then(cs => {
    for (const c of cs) if (c.url.startsWith(self.registration.scope) && 'focus' in c) { c.navigate(u); return c.focus(); }
    return clients.openWindow(u);
  }));
});
