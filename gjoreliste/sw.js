// Lar siden åpnes uten nett: henter alltid nyeste fra nettet, og bruker sist lagrede kopi når nettet er borte.
// Bare filene til denne siden (ikke Supabase-kall) mellomlagres.
const LAGER = "gjoreliste-v1";
self.addEventListener("install", (e) => { self.skipWaiting(); e.waitUntil(caches.open(LAGER).then((c) => c.addAll(["./", "vendor/supabase-2.120.0.js"]).catch(() => {}))); });
self.addEventListener("activate", (e) => { e.waitUntil(self.clients.claim()); });
self.addEventListener("fetch", (e) => {
  const u = new URL(e.request.url);
  if (e.request.method !== "GET" || u.origin !== location.origin || !u.pathname.startsWith(new URL("./", self.registration.scope).pathname)) return;
  e.respondWith(fetch(e.request).then((r) => {
    if (r.ok) { const kopi = r.clone(); caches.open(LAGER).then((c) => c.put(e.request, kopi)); }
    return r;
  }).catch(() => caches.match(e.request, { ignoreSearch: true }).then((r) => r || caches.match("./"))));
});
