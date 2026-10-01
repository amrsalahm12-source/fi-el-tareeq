import { createContext, useCallback, useContext, useState, type ReactNode } from 'react';
import { Link, NavLink } from 'react-router-dom';
import { STATUS_TONE, statusLabel } from '../lib/format';
import { LOGO_TEXT } from '../i18n/brand';
import { t } from '../i18n';
import type { OrderStatus } from '../lib/types';

/* ---------- brand: the logo ----------
   Files in public/brand (vector, crisp at any size):
   logo-full  = the whole logo (wings + backpack + pin + name)   -> welcome, loading, splash
   logo-mark  = wings + backpack + pin, no name                   -> app bars next to the name
   logo-word  = the name only                                     -> app bars next to the mark
   icons/favicon.svg = backpack + pin in a navy square            -> browser tab, home-screen icon
   Every file has a "-white" twin for navy backgrounds. */
type LogoKind = 'full' | 'mark' | 'word' | 'lockup' | 'icon';
export function Logo({ kind = 'lockup', tone = 'color', h = 28, className = '' }: { kind?: LogoKind; tone?: 'color' | 'white'; h?: number; className?: string }) {
  const w = tone === 'white' ? '-white' : '';
  const name = LOGO_TEXT;
  if (kind === 'icon') return <img className={`logo ${className}`} src="/icons/favicon.svg" width={h} height={h} alt={name} />;
  if (kind === 'lockup') {
    return (
      <span className={`logo-lockup ${className}`} role="img" aria-label={name}>
        <img src={`/brand/logo-mark${w}.svg`} style={{ height: h }} alt="" />
        <img src={`/brand/logo-word${w}.svg`} style={{ height: Math.round(h * 0.6) }} alt="" />
      </span>
    );
  }
  return <img className={`logo ${className}`} src={`/brand/logo-${kind}${w}.svg`} style={{ height: h }} alt={name} />;
}

/** Square app icon (kept for old call sites). */
export function Mark({ size = 36 }: { size?: number; bg?: string; route?: string; pkg?: string }) {
  return <Logo kind="icon" h={size} />;
}

export function Wordmark({ light = false, size = 22 }: { light?: boolean; size?: number }) {
  return <Logo kind="lockup" tone={light ? 'white' : 'color'} h={Math.round(size * 1.5)} />;
}

/* ---------- toast ---------- */
const ToastCtx = createContext<(msg: string, tone?: 'ok' | 'bad') => void>(() => {});
export function ToastProvider({ children }: { children: ReactNode }) {
  const [t, setT] = useState<{ msg: string; tone: 'ok' | 'bad'; id: number } | null>(null);
  const show = useCallback((msg: string, tone: 'ok' | 'bad' = 'ok') => {
    const id = Date.now();
    setT({ msg, tone, id });
    setTimeout(() => setT((cur) => (cur?.id === id ? null : cur)), 3200);
  }, []);
  return (
    <ToastCtx.Provider value={show}>
      {children}
      {t && <div className={`toast ${t.tone}`} role="status">{t.msg}</div>}
    </ToastCtx.Provider>
  );
}
export const useToast = () => useContext(ToastCtx);

/* ---------- small pieces ---------- */
export function StatusPill({ status }: { status: OrderStatus }) {
  return <span className={`pill tone-${STATUS_TONE[status]}`}>{statusLabel(status)}</span>;
}

export function RouteLine({ from, to, light = false }: { from: string; to: string; light?: boolean }) {
  return (
    <div className={`routeline${light ? ' light' : ''}`}>
      <span className="rl-name">{from}</span><span className="st" /><i /><span className="st end" /><span className="rl-name">{to}</span>
    </div>
  );
}

export function Stepper({ steps, current }: { steps: { title: string; sub?: string }[]; current: number }) {
  return (
    <ol className="steps">
      {steps.map((s, i) => (
        <li key={i} className={i < current ? 'done' : i === current ? 'now' : 'todo'}>
          <span className="c num">{i < current ? '✓' : i + 1}</span>
          <div><b>{s.title}</b>{s.sub && <span>{s.sub}</span>}</div>
        </li>
      ))}
    </ol>
  );
}

export function Empty({ title, children }: { title: string; children?: ReactNode }) {
  return <div className="card empty"><img className="empty-mark" src="/brand/logo-mark.svg" alt="" /><b>{title}</b>{children}</div>;
}

export function Spinner({ label }: { label?: string }) {
  return <div className="spinner" role="status"><span />{label ?? t('c.loading')}</div>;
}

export function Sheet({ onClose, children, title, wide = false }: { onClose: () => void; children: ReactNode; title?: string; wide?: boolean }) {
  return (
    <div className={`sheet${wide ? ' wide' : ''}`} onClick={onClose}>
      <div className={`sheet-in${wide ? ' wide' : ''}`} onClick={(e) => e.stopPropagation()} role="dialog" aria-label={title}>
        <div className="grab" />
        {title && <h3 className="sheet-title">{title}</h3>}
        {children}
      </div>
    </div>
  );
}

export function Field({ label, children, hint }: { label: string; children: ReactNode; hint?: string }) {
  return (
    <label className="field">
      <span className="field-l">{label}</span>
      {children}
      {hint && <span className="hint">{hint}</span>}
    </label>
  );
}

export function Chips<T extends string>({ options, value, onChange }: { options: { v: T; t: string }[]; value: T | null; onChange: (v: T) => void }) {
  return (
    <div className="chips">
      {options.map((o) => (
        <button type="button" key={o.v} className="chip" aria-pressed={value === o.v} onClick={() => onChange(o.v)}>{o.t}</button>
      ))}
    </div>
  );
}

export function Verified() {
  return (
    <span className="verified">
      <svg width="13" height="13" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M12 2l8 3v6c0 5-3.4 9.4-8 11-4.6-1.6-8-6-8-11V5l8-3zm-1.2 13.6l6-6-1.4-1.4-4.6 4.6-2.2-2.2-1.4 1.4 3.6 3.6z" /></svg>
      {t('c.verified')}
    </span>
  );
}

export function CodeInput({ value, onChange, length = 4 }: { value: string; onChange: (v: string) => void; length?: number }) {
  return (
    <input className="codein num" inputMode="numeric" autoComplete="one-time-code" maxLength={length}
      value={value} onChange={(e) => onChange(e.target.value.replace(/\D/g, '').slice(0, length))}
      placeholder={'•'.repeat(length)} aria-label={t('c.code')} />
  );
}

export function Stars({ value, onChange }: { value: number; onChange?: (n: number) => void }) {
  return (
    <div className="stars">
      {[1, 2, 3, 4, 5].map((n) => (
        <button type="button" key={n} className={n <= value ? 'on' : ''} disabled={!onChange}
          onClick={() => onChange?.(n)} aria-label={t('c.of5', { n })}>★</button>
      ))}
    </div>
  );
}

/** Top of an inner page: a back link + the title. */
export function BackHead({ to, title, children }: { to: string; title: string; children?: ReactNode }) {
  return (
    <div className="backhead">
      <Link className="back" to={to} aria-label={t('c.back')}><svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M9 6l6 6-6 6" /></svg></Link>
      <h1 className="h1">{title}</h1>{children}
    </div>
  );
}

/** A tappable settings-style row (icon • title/sub • chevron). */
export function MenuRow({ to, href, onClick, icon, title, sub, done }: { to?: string; href?: string; onClick?: () => void; icon: string; title: string; sub?: string; done?: boolean }) {
  const body = (<><span className="mr-ic" aria-hidden="true">{icon}</span><span className="mr-t"><b>{title}</b>{sub && <small>{sub}</small>}</span>
    {done !== undefined && <span className={`mr-done ${done ? 'ok' : ''}`}>{done ? '✓' : '•'}</span>}<span className="mr-go" aria-hidden="true">‹</span></>);
  if (to) return <Link className="menu-row" to={to}>{body}</Link>;
  if (href) return <a className="menu-row" href={href} target="_blank" rel="noreferrer">{body}</a>;
  return <button type="button" className="menu-row" onClick={onClick}>{body}</button>;
}

/* ---------- mobile shell ---------- */
const ICONS: Record<string, ReactNode> = {
  list: <path d="M4 7h16M4 12h16M4 17h10" />,
  route: <><circle cx="6" cy="18" r="2.5" /><circle cx="18" cy="6" r="2.5" /><path d="M8 17c6-1 2-9 8-10" strokeDasharray="2 3" /></>,
  wallet: <><rect x="3" y="6" width="18" height="13" rx="3" /><path d="M16 12.5h2M6 6l9-3 1 3" /></>,
  user: <><circle cx="12" cy="8" r="4" /><path d="M4 21c1-4 4-6 8-6s7 2 8 6" /></>,
  plus: <path d="M12 5v14M5 12h14" />,
  box: <><path d="M3 8l9-4 9 4-9 4-9-4z" /><path d="M3 8v8l9 4 9-4V8" /></>,
};
export function Icon({ name, size = 22 }: { name: keyof typeof ICONS | string; size?: number }) {
  return <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{ICONS[name]}</svg>;
}

export function MobileShell({ nav, children }: { nav: { to: string; label: string; icon: string; end?: boolean; badge?: boolean }[]; children: ReactNode }) {
  return (
    <div className="mshell">
      {/* the logo only: no extra name next to it */}
      <header className="appbar"><Logo kind="lockup" h={30} /></header>
      <main className="mmain">{children}</main>
      <nav className="mnav" aria-label={t('c.nav')}>
        {nav.map((n) => (
          <NavLink key={n.to} to={n.to} end={n.end}>
            <Icon name={n.icon} />{n.label}{n.badge && <span className="dot" />}
          </NavLink>
        ))}
      </nav>
    </div>
  );
}
