import { defineConfig } from '@playwright/test';

// اختبار الشاشات: بيشغّل التطبيق على جهازك (npm run dev) ويمشي رحلة الطلب كاملة بمتصفح حقيقي.
// الشرح في README.md تحت "اختبار الشاشات".
const PORT = 5199;

export default defineConfig({
  testDir: 'tests/e2e',
  timeout: 4 * 60_000,
  expect: { timeout: 20_000 },
  workers: 1,
  retries: 0,
  reporter: [['line']],
  use: {
    baseURL: `http://localhost:${PORT}`,
    locale: 'ar-EG',
    timezoneId: 'Africa/Cairo',
    trace: 'off',
  },
  webServer: {
    command: `npm run dev -- --port ${PORT} --strictPort`,
    url: `http://localhost:${PORT}`,
    reuseExistingServer: true,
    timeout: 60_000,
  },
});
