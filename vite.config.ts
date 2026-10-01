import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import { VitePWA } from 'vite-plugin-pwa';

export default defineConfig({
  build: {
    target: 'es2019',
    rollupOptions: {
      output: {
        // libraries in their own files: an app update doesn't make phones re-download React/Supabase
        manualChunks: { react: ['react', 'react-dom', 'react-router-dom'], supabase: ['@supabase/supabase-js'] },
      },
    },
  },
  server: { host: true },   // `npm run dev` is also reachable from a phone on the same Wi-Fi
  plugins: [
    react(),
    VitePWA({
      registerType: 'autoUpdate',
      includeAssets: ['icons/apple-touch-icon.png', 'icons/favicon.svg'],
      manifest: {
        name: 'في الطريق',
        short_name: 'في الطريق',
        description: 'زوّد مصروفك من مشوارك: توصيل طرود صغيرة مع طلبة رايحين نفس الاتجاه',
        lang: 'ar',
        dir: 'rtl',
        start_url: '/',
        display: 'standalone',
        orientation: 'portrait',
        background_color: '#EEF0F5',
        theme_color: '#092559',
        icons: [
          { src: '/icons/icon-192.png', sizes: '192x192', type: 'image/png' },
          { src: '/icons/icon-512.png', sizes: '512x512', type: 'image/png' },
          { src: '/icons/maskable-512.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' }
        ]
      },
      workbox: {
        navigateFallback: '/index.html',
        // fonts are part of the app now: precache the Arabic + Latin files so the 2nd open is instant
        globPatterns: ['**/*.{js,css,html,svg,png,webmanifest}', '**/*{arabic,latin}-{400,500,600,700}-normal*.woff2'],
        runtimeCaching: [
          { urlPattern: /^https:\/\/[abc]?\.?tile\.openstreetmap\.org\/.*/, handler: 'StaleWhileRevalidate',
            options: { cacheName: 'map-tiles', expiration: { maxEntries: 400, maxAgeSeconds: 60 * 60 * 24 * 14 } } }
        ]
      }
    })
  ]
});
