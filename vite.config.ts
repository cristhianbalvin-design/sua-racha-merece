import { defineConfig, loadEnv } from "vite";
import react from "@vitejs/plugin-react-swc";
import path from "path";
import { componentTagger } from "lovable-tagger";
import { VitePWA } from "vite-plugin-pwa";

// https://vitejs.dev/config/
export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, process.cwd(), '');
  return {
    server: {
      host: "::",
      port: 8080,
      hmr: {
        overlay: false,
      },
      proxy: {
        // Todo /supabase/* va a Supabase salvo el código compartido del motor de Buky
        // (supabase/functions/_shared), que Vite sirve como archivo local en desarrollo.
        "^/supabase/(?!functions/_shared/)": {
          target: env.VITE_SUPABASE_URL || "https://tmkhmndwmaxzozluqkme.supabase.co",
          changeOrigin: true,
          secure: true,
          rewrite: (proxyPath) => proxyPath.replace(/^\/supabase/, ""),
        },
      },
    },
  plugins: [
    react(),
    mode === "development" && componentTagger(),
    VitePWA({
      registerType: "autoUpdate",
      // El service worker se registra en main.tsx, solo en la web (no dentro de la app nativa).
      injectRegister: null,
      includeAssets: ["brand/icon-3buk-32.png", "brand/icon-3buk-180.png"],
      devOptions: { enabled: true },
      manifest: {
        name: "3BUK — Seu esforço merece patrocínio",
        short_name: "3BUK",
        description: "3BUK é a plataforma para atletas amadores no Brasil. Participe de campanhas, mostre sua atitude e ganhe patrocínios reais.",
        theme_color: "#000000",
        background_color: "#000000",
        display: "standalone",
        orientation: "portrait",
        scope: "/",
        start_url: "/login",
        icons: [
          { src: "/brand/icon-3buk-192.png", sizes: "192x192", type: "image/png" },
          { src: "/brand/icon-3buk-512.png", sizes: "512x512", type: "image/png" },
        ],
      },
      workbox: {
        importScripts: ["https://cdn.onesignal.com/sdks/web/v16/OneSignalSDK.sw.js", "/sw-paginas-novas.js"],
        // Estas páginas se piden siempre a la red: deben abrir aunque la web guardada sea vieja.
        navigateFallbackDenylist: [/^\/pagamento-concluido/, /^\/comprar-fotos/, /^\/\.well-known\//],
        globPatterns: ["**/*.{js,css,html,ico,png,svg,webp,woff2}"],
        globIgnores: ["**/OneSignalSDKWorker.js", "sw-paginas-novas.js", "pagamento-concluido/**"],
        cleanupOutdatedCaches: true,
        maximumFileSizeToCacheInBytes: 4 * 1024 * 1024,
      },
    }),
  ].filter(Boolean),
  resolve: {
    alias: {
      "@": path.resolve(__dirname, "./src"),
    },
  },
  };
});
