// Lets Folio start without a connection. It keeps the app's own files and
// nothing else: the pages are the same for everyone, and whatever belongs to a
// person comes from /api or the socket, which this never touches.
//
// The server puts a digest of the files in place of VERSION, so a new app means
// a new worker, which fetches the new files together and drops the old ones.
// While there is a connection the network always comes first, so a page is never
// older than the server.

const cacheName = "folio-VERSION";
const files = ["/", "/assets/elm.js", "/assets/folio.js", "/assets/folio.css"];

addEventListener("install", (event) => {
  event.waitUntil(caches.open(cacheName)
    .then((cache) => cache.addAll(files.map((file) => new Request(file, { cache: "reload" }))))
    .then(() => skipWaiting()));
});

addEventListener("activate", (event) => {
  event.waitUntil(caches.keys()
    .then((names) => Promise.all(names.filter((name) => name.startsWith("folio-") && name !== cacheName).map((name) => caches.delete(name))))
    .then(() => clients.claim()));
});

addEventListener("fetch", (event) => {
  const { request } = event;
  const { origin, pathname } = new URL(request.url);
  if (request.method !== "GET" || origin !== location.origin) return;
  const page = request.mode === "navigate" && (pathname === "/" || pathname === "/login" || /^\/d\/[^/]+$/.test(pathname));
  if (!page && !(files.includes(pathname) && pathname !== "/")) return;
  const kept = () => caches.open(cacheName).then((cache) => cache.match(page ? "/" : pathname));
  event.respondWith(fetch(request).then(
    // A proxy answers for a server that is down.
    async (reply) => (reply.status >= 502 && await kept()) || reply,
    async (error) => { const reply = await kept(); if (reply) return reply; throw error; },
  ));
});
