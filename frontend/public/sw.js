/*
 * The service worker. Hand-written, and deliberately small.
 *
 * It exists for one reason: this app sleeps. Render's free tier spins the API down and
 * Neon sleeps behind it, so opening Frankly on a phone meant a blank white page while the
 * shell downloaded, and only then a wait for the data. Caching the shell turns the first
 * half of that into nothing — the app is on screen immediately, asking for numbers.
 *
 * ## The rule that shapes everything here: never cache the API
 *
 * Not "cache it briefly". Not "stale-while-revalidate". Never.
 *
 * A cached balance is a *confidently wrong number* — the exact failure this whole
 * codebase is built to avoid, and the reason `SafeToSpend.income_known` exists. A safe-
 * to-spend figure from this morning looks precisely as authoritative as one from now, and
 * the person reading it has no way to tell which they are looking at. Offline it is worse
 * still: the figure would be as stale as the last time they had signal, presented as
 * fact.
 *
 * So requests to the API go to the network, always, and fail honestly when there is none.
 * The app shows "you're offline" rather than yesterday's money. Only the shell — the
 * HTML, the hashed JS and CSS, the icons — is cached, and those are the files that carry
 * no claims about anybody's money.
 *
 * That is also why there is no offline write queue yet. Replaying a queued POST is only
 * safe once the server can recognise a retry it has already applied; without that, a
 * request that actually succeeded before the connection dropped is logged twice. It is
 * the duplicate problem from statement import, on a surface where nobody would be
 * looking. It needs an idempotency key on the write path first.
 *
 * ## Versioning
 *
 * `CACHE` carries a version. Bumping it drops everything from the previous one on
 * activate, which is the whole update story: no manifest to keep in step with the build,
 * no precache list to go stale against Vite's content hashes.
 */

const VERSION = 'v1';
const CACHE = `frankly-shell-${VERSION}`;

/** The bare minimum for the app to paint. Everything else is cached as it is used. */
const SHELL = ['/', '/manifest.webmanifest', '/favicon.svg', '/icon-192.png', '/icon-512.png'];

self.addEventListener('install', (event) => {
  // `addAll` rejects the whole install if any one fails, which is right: a half-cached
  // shell is worse than none, because it is the version that boots broken.
  event.waitUntil(
    caches
      .open(CACHE)
      .then((cache) => cache.addAll(SHELL))
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

/**
 * Whether a request is for data rather than for the shell.
 *
 * Checked by *method and destination* rather than by matching the API's hostname. The API
 * origin is baked in at build time from `VITE_API_URL` and differs between production and
 * a preview deploy, so a hardcoded host here would be right in one environment and
 * silently wrong in the other — caching live financial data on previews, which is the one
 * place it must not happen.
 *
 * A cross-origin request that is not for a script, style, image or font is data.
 */
function isData(request, url) {
  if (request.method !== 'GET') return true;
  const sameOrigin = url.origin === self.location.origin;
  if (!sameOrigin) return !['script', 'style', 'image', 'font'].includes(request.destination);
  return url.pathname.startsWith('/api/');
}

self.addEventListener('fetch', (event) => {
  const { request } = event;
  const url = new URL(request.url);

  // Anything that is not a plain GET, and anything carrying money, goes straight out.
  if (isData(request, url)) return;

  // A navigation: network first, so a deployed change is picked up as soon as there is a
  // connection, and the cached shell only stands in when there is not.
  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request)
        .then((response) => {
          const copy = response.clone();
          caches.open(CACHE).then((cache) => cache.put('/', copy));
          return response;
        })
        .catch(() => caches.match('/').then((cached) => cached ?? offlinePage())),
    );
    return;
  }

  // Static assets. Vite fingerprints them, so a hit can be served from the cache
  // unconditionally — the URL changes when the file does.
  event.respondWith(
    caches.match(request).then((cached) => {
      if (cached) return cached;
      return fetch(request).then((response) => {
        if (response.ok && response.type === 'basic') {
          const copy = response.clone();
          caches.open(CACHE).then((cache) => cache.put(request, copy));
        }
        return response;
      });
    }),
  );
});

/** Last resort: a navigation with no connection and nothing cached to fall back to. */
function offlinePage() {
  return new Response(
    `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">` +
      `<title>Frankly</title>` +
      `<body style="margin:0;display:grid;place-items:center;min-height:100vh;background:#1B1A15;color:#F3F0E7;` +
      `font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;text-align:center;padding:24px">` +
      `<div><h1 style="font-size:20px;margin:0 0 8px">You're offline</h1>` +
      `<p style="margin:0;color:#8A8578;font-size:15px;line-height:1.5;max-width:34ch">` +
      `Frankly needs a connection to show your money. It won't show you an old figure instead.</p></div>`,
    { status: 200, headers: { 'Content-Type': 'text/html; charset=utf-8' } },
  );
}
