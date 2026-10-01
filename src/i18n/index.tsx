import { createContext, useCallback, useContext, useEffect, useState, type ReactNode } from 'react';
import { ar } from './ar';
import { en } from './en';
import { BRAND, HERO, LEVELS, LOGO_TEXT } from './brand';

export type Lang = 'ar' | 'en';
export type Key = keyof typeof ar;
type Vars = Record<string, string | number | null | undefined>;

const DICTS: Record<Lang, Record<Key, string>> = { ar, en };
const LS = 'ft_lang';

function readLang(): Lang {
  try { return localStorage.getItem(LS) === 'en' ? 'en' : 'ar'; } catch { return 'ar'; }   // Arabic unless the person switched
}

/** Browser tabs lay text out left-to-right because the title starts with the Latin "X", so it showed "X" on the left.
 *  An RTL mark + RTL embedding makes it read like the logo: X on the right, then الطريق. */
export const rtlTitle = (s: string) => `\u200F\u202B${s}\u202C`;

let current: Lang = readLang();
applyToDocument(current);

function applyToDocument(l: Lang) {
  if (typeof document === 'undefined') return;
  document.documentElement.lang = l;
  document.documentElement.dir = l === 'ar' ? 'rtl' : 'ltr';
  document.title = rtlTitle(LOGO_TEXT);
}

export const getLang = () => current;
export const locale = () => (current === 'ar' ? 'ar-EG' : 'en-GB');

/** Translate a key. {name} placeholders come from `vars`; {hero}/{heroes}/{short}/{brand} are filled automatically. */
export function t(key: Key, vars: Vars = {}): string {
  const raw = DICTS[current][key] ?? ar[key] ?? String(key);
  const h = HERO[current];
  const all: Vars = {
    hero: h.one, heroes: h.many, short: h.short, brand: BRAND[current],
    ...vars,
  };
  return raw.replace(/\{(\w+)\}/g, (m, k) => (all[k] === undefined || all[k] === null ? m : String(all[k])));
}

export function levelFor(deliveries: number) {
  let i = 0;
  LEVELS.forEach((l, idx) => { if (deliveries >= l.min) i = idx; });
  const cur = LEVELS[i];
  const next = LEVELS[i + 1];
  return {
    name: cur[current], icon: cur.icon,
    next: next ? { name: next[current], icon: next.icon, left: next.min - deliveries, progress: (deliveries - cur.min) / (next.min - cur.min) } : null,
  };
}

const Ctx = createContext<{ lang: Lang; setLang: (l: Lang) => void }>({ lang: current, setLang: () => {} });

export function I18nProvider({ children }: { children: ReactNode }) {
  const [lang, set] = useState<Lang>(current);
  const setLang = useCallback((l: Lang) => {
    current = l;
    try { localStorage.setItem(LS, l); } catch { /* private mode: still switches for this visit */ }
    applyToDocument(l);
    set(l);
  }, []);
  useEffect(() => applyToDocument(lang), [lang]);
  return <Ctx.Provider value={{ lang, setLang }}>{children}</Ctx.Provider>;
}

/** Browser-tab title for a face ("في الطريق • التاجر"); follows the language switch. */
export function useTabTitle(key: Key) {
  const { lang } = useContext(Ctx);
  useEffect(() => {
    // the logo text once, then the face name, unless that would repeat "الطريق" (بطل الطريق)
    const face = t(key);
    document.title = rtlTitle(face.includes('الطريق') ? LOGO_TEXT : `${LOGO_TEXT} • ${face}`);
    return () => { document.title = rtlTitle(LOGO_TEXT); };
  }, [key, lang]);
}

export function useT() {
  const { lang, setLang } = useContext(Ctx);
  return { t, lang, setLang };
}

/** Small AR / EN switch used on every face. */
export function LangToggle({ light = false }: { light?: boolean }) {
  const { lang, setLang } = useT();
  return (
    <button type="button" className={`langbtn${light ? ' light' : ''}`} onClick={() => setLang(lang === 'ar' ? 'en' : 'ar')}
      aria-label={lang === 'ar' ? 'Switch to English' : 'التحويل للعربي'}>
      {lang === 'ar' ? 'EN' : 'ع'}
    </button>
  );
}
