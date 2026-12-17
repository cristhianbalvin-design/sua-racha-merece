/*
 * Se importa en el service worker (vite.config.ts > workbox.importScripts).
 *
 * Problema: quien ya tenía guardada una versión vieja de la web recibe, la primera vez, el index.html
 * viejo del service worker anterior, que no conoce las páginas nuevas y muestra un 404.
 * Solución: cuando este service worker REEMPLAZA a uno anterior, recarga una sola vez las pestañas que
 * estén en esas páginas. A partir de ahí navigateFallbackDenylist hace que siempre vengan de la red.
 *
 * La marca en Cache Storage evita repetirlo: OneSignal vuelve a registrar /sw.js con otros parámetros,
 * así que hay activaciones frecuentes que no son versiones nuevas.
 */
(() => {
  const PAGES = ["/pagamento-concluido", "/comprar-fotos"];
  const MARK = "3buk-paginas-novas-v1";
  let reload = false;

  self.addEventListener("install", (event) => {
    event.waitUntil((async () => {
      if (await caches.has(MARK)) return;
      await caches.open(MARK);
      reload = Boolean(self.registration.active);
    })());
  });

  self.addEventListener("activate", (event) => {
    if (!reload) return;
    reload = false;
    event.waitUntil((async () => {
      await self.clients.claim();
      for (const client of await self.clients.matchAll({ type: "window" })) {
        const url = new URL(client.url);
        if (!PAGES.includes(url.pathname.replace(/\/$/, "")) || url.searchParams.has("atualizada")) continue;
        // Con un parámetro nuevo la navegación siempre recarga, aunque la URL lleve #.
        url.searchParams.set("atualizada", "1");
        // Sin await: la navegación espera a que termine la activación.
        client.navigate(url.href).catch(() => {});
      }
    })());
  });
})();
