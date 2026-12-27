// QEMU needs shared memory, which browsers allow only on pages with the COOP
// and COEP headers. A static host such as GitHub Pages cannot send them, so
// this file is also a service worker that adds them, after one reload.
if (typeof document === 'undefined') {
  self.addEventListener('install', () => self.skipWaiting());
  self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));
  self.addEventListener('fetch', (event) => {
    if (new URL(event.request.url).origin !== self.location.origin) return;
    event.respondWith(fetch(event.request).then((response) => {
      if (response.status === 0) return response;
      const headers = new Headers(response.headers);
      headers.set('Cross-Origin-Opener-Policy', 'same-origin');
      headers.set('Cross-Origin-Embedder-Policy', 'require-corp');
      return new Response(response.body, { status: response.status, statusText: response.statusText, headers });
    }));
  });
} else if (!window.isSecureContext && location.protocol === 'http:') {
  window.isolating = new Promise(() => {});
  location.protocol = 'https:'; // shared memory needs it too
} else if (!window.crossOriginIsolated && window.isSecureContext && 'serviceWorker' in navigator) {
  window.isolating = navigator.serviceWorker.register('isolation.js')
    .then(() => navigator.serviceWorker.ready)
    .then(() => {
      if (sessionStorage.getItem('isolated')) throw new Error('This browser does not allow shared memory here.');
      sessionStorage.setItem('isolated', '1');
      location.reload();
      return new Promise(() => {});
    });
}
