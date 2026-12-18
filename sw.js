// Service Worker بسيط — الشرط الأساسي لتحويل الموقع لتطبيق (PWA)
// لا يقوم بتخزين مؤقت ثقيل، فقط يجعل المتصفح يعتبر الموقع "قابلاً للتنصيب"

const CACHE_NAME = 'berrah-physics-v1';

self.addEventListener('install', (event) => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

// استراتيجية بسيطة: جرب الشبكة أولاً، وإذا فشلت (بلا انترنت) استعمل النسخة المخزنة إن وجدت
self.addEventListener('fetch', (event) => {
  event.respondWith(
    fetch(event.request).catch(() => caches.match(event.request))
  );
});

// ---------- رسائل براح: إشعارات الهاتف (مكالمات ورسائل) ----------
self.addEventListener('push', (event) => {
  let d = {};
  try { d = event.data ? event.data.json() : {}; } catch (e) { d = { title: 'رسائل براح', body: event.data && event.data.text() }; }
  const isCall = d.type === 'call';
  const url = isCall ? '/chat/#call=' + d.call_id : (d.chat_id ? '/chat/#c=' + d.chat_id : '/chat/');
  event.waitUntil(self.registration.showNotification(d.title || 'رسائل براح', {
    body: d.body || '',
    icon: '/icon-192.png',
    badge: '/icon-192.png',
    tag: isCall ? 'call-' + d.call_id : 'chat-' + (d.chat_id || ''),
    renotify: true,
    requireInteraction: isCall,
    vibrate: isCall ? [500, 250, 500, 250, 500, 250, 500] : [200],
    dir: 'rtl', lang: 'ar',
    data: { url },
    actions: isCall ? [{ action: 'answer', title: 'ردّ' }] : []
  }));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const url = (event.notification.data && event.notification.data.url) || '/chat/';
  event.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const c of all) {
      if (c.url.includes('/chat/') && 'focus' in c) { await c.focus(); try { await c.navigate(url); } catch (e) {} return; }
    }
    if (self.clients.openWindow) await self.clients.openWindow(url);
  })());
});
