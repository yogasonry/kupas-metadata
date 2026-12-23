// Keeps the browser version usable offline. Only the app page is stored, never the user's files.
const CACHE = 'bersihkan-v2', PAGE = '/app', FILES = [PAGE, '/manifest.json', '/pwa-192.png'];
self.addEventListener('install', e => e.waitUntil(caches.open(CACHE).then(c => c.addAll(FILES)).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(k => Promise.all(k.filter(n => n.startsWith('bersihkan-') && n !== CACHE).map(n => caches.delete(n)))).then(() => self.clients.claim())));
// Files shared to the app are held in memory for one minute, handed to the page once, and never stored.
let kiriman = null;
const terima = async r => { const f = (await r.formData()).getAll('berkas').filter(x => x instanceof File); kiriman = f; setTimeout(() => { if (kiriman === f) kiriman = null; }, 60000); return Response.redirect('/app?dibagikan', 303); };
self.addEventListener('message', e => { if (e.data !== 'ambil') return; e.source.postMessage({ berkas: kiriman || [] }); kiriman = null; });
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url); if (e.request.method === 'POST' && u.origin === location.origin && u.pathname === '/app') return e.respondWith(terima(e.request).catch(() => Response.redirect('/app', 303)));
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  const key = e.request.mode === 'navigate' ? PAGE : u.pathname; if (!FILES.includes(key)) return;
  e.respondWith(fetch(e.request).then(r => {
    if (r.ok && !r.redirected) { const copy = r.clone(); e.waitUntil(caches.open(CACHE).then(c => c.put(key, copy))); }
    return r;
  }).catch(async () => (await caches.match(key)) || Response.error()));
});
