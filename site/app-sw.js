// Serves the web app's files from the browser's own storage, where the lock
// page put them after the password opened them. Copied by ci/lock_app.py.
'use strict';
const PREFIX = 'nj-canvas-ai-app-';
const SCOPE = new URL('./', self.registration.scope);

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));

self.addEventListener('fetch', event => {
  const url = new URL(event.request.url);
  // The page itself always comes from the site, so a new build shows at once.
  if (event.request.method !== 'GET' || event.request.mode === 'navigate' || url.origin !== SCOPE.origin || !url.pathname.startsWith(SCOPE.pathname)) return;
  event.respondWith((async () => {
    for (const name of await caches.keys()) {
      if (!name.startsWith(PREFIX)) continue;
      const hit = await (await caches.open(name)).match(url.origin + url.pathname);
      if (hit) return hit;
    }
    return fetch(event.request);
  })());
});
