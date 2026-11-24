import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import App from './App';
import { I18nProvider } from './i18n';
// fonts are bundled with the app (no Google Fonts round-trip); the browser only downloads the Arabic/Latin files it needs
import '@fontsource/readex-pro/400.css';
import '@fontsource/readex-pro/500.css';
import '@fontsource/readex-pro/600.css';
import '@fontsource/readex-pro/700.css';
import '@fontsource/reem-kufi/700.css';
import './styles/app.css';

// build stamp: changes the main file name on every release, so no phone keeps an old copy
document.documentElement.dataset.build = '2026-11-24b';

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <I18nProvider>
      <App />
    </I18nProvider>
  </StrictMode>,
);
