import { useEffect } from 'react';
import { api } from '../lib/api';
import { useAuth } from '../lib/auth';
import { useLive } from '../lib/hooks';
import { waLink } from '../lib/format';
import { t } from '../i18n';
import { Logo } from './ui';

/** The team's WhatsApp number (from ops settings), or null when not set. */
export function useTeamWa() {
  const s = useLive(() => api.settings(), [], { every: 300000 });
  return s.data?.ops_whatsapp || null;
}

/** "Talk to the team on WhatsApp": a backup channel on every face. */
export function TeamContact({ text, className = 'btn ghost small' }: { text?: string; className?: string }) {
  const wa = useTeamWa();
  if (!wa) return null;
  return <a className={className} target="_blank" rel="noreferrer" href={waLink(wa, text || t('team.waMsg'))}>{t('team.wa')}</a>;
}

/** Shown instead of the app when the team has blocked this account. */
export function BlockedScreen() {
  const { profile, signOut } = useAuth();
  return (
    <div className="authframe blocked">
      <Logo kind="full" h={110} />
      <h1 className="h1">{t('bl.title')}</h1>
      <p className="sub">{t('bl.body')}</p>
      {profile?.blocked_reason && <div className="card banner-warn"><b>{t('bl.reason')}</b><p>{profile.blocked_reason}</p></div>}
      <div className="card stack">
        <TeamContact className="btn primary" text={t('bl.waMsg', { name: profile?.full_name ?? '' })} />
        <button className="btn ghost" onClick={signOut}>{t('c.logout')}</button>
      </div>
    </div>
  );
}

/** Counts minutes in the app for the team's activity numbers: one ping a minute while the page is visible. */
export function Heartbeat() {
  useEffect(() => {
    let alive = true;
    const ping = () => { if (alive && document.visibilityState === 'visible') api.touch().catch(() => null); };
    ping();
    const id = setInterval(ping, 60000);
    const onVis = () => { if (document.visibilityState === 'visible') ping(); };
    document.addEventListener('visibilitychange', onVis);
    return () => { alive = false; clearInterval(id); document.removeEventListener('visibilitychange', onVis); };
  }, []);
  return null;
}
