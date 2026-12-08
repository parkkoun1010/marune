// Caches the app shell. Scoped to /app/. Every same-origin GET goes to the network first and its answer is
// kept, so the app is always fresh online and opens from the kept copies offline after one full load. The files
// below are fetched at install so that even a page never opened in full has its shell.

const CACHE = 'marune-app';
const SHELL = [
  './', './index.html', './app.css?v=20261208-full-calendar', './shell.js', './coach.js?v=20261208-guide-steps', './store.js', './ui.js', './grid.js', './clock.js', './weeks.js',
  '../assets/landing-theme.css',
  './track.js', './feedback.js', './manifest.webmanifest', './icons/icon-180.png', './icons/icon-192.png', './icons/icon-512.png',
  './account.js', './account-config.js', './cloud-backup.js',
  './manage/index.js', './manage/manage.css?v=20261208-guide-dock', './manage/menu.js', './manage/start.js', './manage/backup.js',
  './manage/category-icons.js', './manage/category-icons.svg',
  './reflect/index.js', './reflect/reflect.js', './reflect/reflect.css',
  '../assets/fonts/SUIT-Regular.woff', '../assets/fonts/SUIT-SemiBold.woff', '../assets/fonts/MaruBuri-SemiBold.woff',
  '../assets/fonts/GoogleSans-SignIn.woff', '../assets/google-signin-g.png',
  './plan/index.js', './plan/plan.js', './plan/event.js', './plan/manual.js', './plan/calendar.js', './plan/replan.js', './plan/usual.js', './plan/plan.css?v=20261208-full-calendar',
  '../core/time.js', '../core/model.js', '../core/week.js', '../core/calendar.js', '../core/manual-plan.js', '../core/replan.js', '../core/patch.js',
  '../engine/usual-week-engine.js', '../engine/apple-pow-flips.js', '../demo/preset.js',
  '../js/funnel.js', '../js/records.js', '../js/records.js?v=20261207-landing-feedback', '../js/transport.js', '../js/launch-notice.js',
  '../config.js', '../assets/favicon.png', '../assets/icon.png', '../assets/iru.png',
];

self.addEventListener('install', (event) => {
  event.waitUntil(caches.open(CACHE)
    .then((cache) => Promise.allSettled(SHELL.map((url) => cache.add(new Request(url, { cache: 'reload' })))))
    .then(() => self.skipWaiting()));
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET' || new URL(req.url).origin !== location.origin) return;
  event.respondWith((async () => {
    const cache = await caches.open(CACHE);
    try {
      // Revalidate with the server so a deploy shows at once; an unchanged file costs a 304.
      const res = await fetch(req, { cache: 'no-cache' });
      if (res.ok) await cache.put(req, res.clone());
      return res;
    } catch (err) {
      const kept = await cache.match(req, { ignoreSearch: req.mode === 'navigate' });
      if (kept) return kept;
      if (req.mode === 'navigate') {
        const page = await cache.match('./index.html') ?? await cache.match('./');
        if (page) return page;
      }
      throw err;
    }
  })());
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  event.waitUntil((async () => {
    const scope = new URL(self.registration.scope).pathname;
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const client = windows.find((c) => new URL(c.url).pathname.startsWith(scope)) ?? null;
    if (client) {
      await client.focus();
      client.postMessage({ type: 'marune-open', tab: 'today' });
      return;
    }
    await self.clients.openWindow('./?tab=today');
  })());
});
