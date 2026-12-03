// Nb.rim — service worker بسيط (يجعل الموقع قابلاً للتثبيت). لا يخزّن أي بيانات.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('fetch', () => {});
