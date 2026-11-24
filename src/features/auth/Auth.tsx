import { useState, type FormEvent } from 'react';
import { Link, Navigate, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { api, humanError } from '../../lib/api';
import { waLink } from '../../lib/format';
import { useTeamWa } from '../../components/Team';
import { homeFor, useAuth } from '../../lib/auth';
import { Field, Logo, useToast } from '../../components/ui';
import { LangToggle, t, type Key } from '../../i18n';

const ROLE_KEYS = ['student', 'merchant', 'customer'] as const;
type SignRole = (typeof ROLE_KEYS)[number];
const role = (r: SignRole, part: 't' | 's' | 'cta') => t(`w.${r}.${part}` as Key);

export function Welcome() {
  const { profile } = useAuth();
  if (profile) return <Navigate to={homeFor(profile.role)} replace />;
  return (
    <div className="welcome">
      <header className="welcome-hero">
        <div className="row between"><span /><LangToggle light /></div>
        <Logo kind="full" tone="white" h={150} className="welcome-logo" />
        <p className="tagline">{t('w.tagline')}</p>
        <p className="lead">{t('w.lead')}</p>
      </header>
      <section className="welcome-roles">
        {ROLE_KEYS.map((r) => (
          <Link key={r} to={`/signup/${r}`} className={`role-card role-${r}`}>
            <b>{role(r, 't')}</b><span>{role(r, 's')}</span><i aria-hidden="true" className="chev">‹</i>
          </Link>
        ))}
        <p className="center">{t('w.have')} <Link to="/login">{t('w.login')}</Link></p>
        <p className="team-link">{t('w.team')} <Link to="/login">{t('w.teamLogin')}</Link></p>
      </section>
    </div>
  );
}

export function Login() {
  const nav = useNavigate();
  const toast = useToast();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const submit = async (e: FormEvent) => {
    e.preventDefault(); setBusy(true);
    const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
    setBusy(false);
    if (error) return toast(humanError(error), 'bad');
    nav('/', { replace: true });
  };
  return (
    <AuthFrame title={t('l.title')}>
      <form onSubmit={submit} className="stack">
        <Field label={t('l.email')}><input type="email" autoComplete="email" required value={email} onChange={(e) => setEmail(e.target.value)} dir="ltr" /></Field>
        <Field label={t('l.password')}><input type="password" autoComplete="current-password" required value={password} onChange={(e) => setPassword(e.target.value)} dir="ltr" /></Field>
        <button className="btn primary" disabled={busy}>{busy ? t('l.busy') : t('l.submit')}</button>
        <p className="center hint">{t('l.no')} <Link to="/welcome">{t('l.signup')}</Link></p>
        <Forgot email={email} />
      </form>
    </AuthFrame>
  );
}

/** Forgot password: the team sends a temporary password on WhatsApp (free; Supabase's free email can't reach users). */
function Forgot({ email }: { email: string }) {
  const wa = useTeamWa();
  const [open, setOpen] = useState(false);
  if (!open) return <p className="center hint"><button type="button" className="linkish" onClick={() => setOpen(true)}>{t('fp.link')}</button></p>;
  return (
    <div className="card soft">
      <b>{t('fp.title')}</b>
      <p className="hint">{t('fp.body')}</p>
      {wa ? <a className="btn primary" target="_blank" rel="noreferrer" href={waLink(wa, t('fp.waMsg', { email: email.trim() || '...' }))}>{t('team.wa')}</a>
        : <p className="hint">{t('fp.noWa')}</p>}
    </div>
  );
}

/** After the team set a temporary password: choose your own before using the app. */
export function ChangePasswordScreen() {
  const { profile, refresh, signOut } = useAuth();
  const toast = useToast();
  const [a, setA] = useState(''); const [b, setB] = useState(''); const [busy, setBusy] = useState(false);
  const save = async (e: FormEvent) => {
    e.preventDefault();
    if (a.length < 8) return toast(t('su.shortPw'), 'bad');
    if (a !== b) return toast(t('pw.mismatch'), 'bad');
    setBusy(true);
    const { error } = await supabase.auth.updateUser({ password: a });
    if (error) { setBusy(false); return toast(humanError(error), 'bad'); }
    try { await api.passwordChanged(); } catch { /* the flag clears next time */ }
    setBusy(false);
    toast(t('pw.ok'));
    await refresh();
  };
  return (
    <AuthFrame title={t('cp.title')}>
      <p className="sub">{t('cp.body', { name: (profile?.full_name ?? '').split(' ')[0] })}</p>
      <form onSubmit={save} className="stack">
        <Field label={t('pw.new')}><input type="password" dir="ltr" autoComplete="new-password" value={a} onChange={(e) => setA(e.target.value)} /></Field>
        <Field label={t('pw.again')}><input type="password" dir="ltr" autoComplete="new-password" value={b} onChange={(e) => setB(e.target.value)} /></Field>
        <button className="btn primary" disabled={busy}>{busy ? '...' : t('c.save')}</button>
        <button type="button" className="btn ghost" onClick={signOut}>{t('c.logout')}</button>
      </form>
    </AuthFrame>
  );
}

export function Signup() {
  const { role: param = 'customer' } = useParams();
  const r = ((ROLE_KEYS as readonly string[]).includes(param) ? param : 'customer') as SignRole;
  const nav = useNavigate();
  const toast = useToast();
  const [qs] = useSearchParams();
  const [f, setF] = useState({ full_name: '', phone: '', email: '', password: '', faculty: t('su.facultyDef'), study_year: '', store_name: '',
    ref_code: (qs.get('ref') || '').toUpperCase().slice(0, 8) });
  const [busy, setBusy] = useState(false);
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement>) => setF({ ...f, [k]: e.target.value });

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (!/^01[0-9]{9}$/.test(f.phone)) return toast(t('su.badPhone'), 'bad');
    if (f.password.length < 8) return toast(t('su.shortPw'), 'bad');
    setBusy(true);
    const { data, error } = await supabase.auth.signUp({
      email: f.email.trim(), password: f.password,
      options: { data: { role: r, full_name: f.full_name.trim(), phone: f.phone, faculty: f.faculty, study_year: f.study_year, store_name: f.store_name.trim(),
        ref_code: r === 'student' ? f.ref_code.trim() : '' } },
    });
    if (error) { setBusy(false); return toast(humanError(error), 'bad'); }
    // Supabase hides "email already used": it answers with a user that has no identities
    if (data.user && Array.isArray(data.user.identities) && data.user.identities.length === 0) {
      setBusy(false);
      return toast(t('e.exists'), 'bad');
    }
    if (!data.session) {
      // no session = the project still asks for email confirmation; try logging in straight away
      const li = await supabase.auth.signInWithPassword({ email: f.email.trim(), password: f.password });
      setBusy(false);
      if (li.error) { toast(humanError(li.error), 'bad'); return nav('/login'); }
    } else setBusy(false);
    nav('/', { replace: true });
  };

  return (
    <AuthFrame title={role(r, 't')} sub={role(r, 's')}>
      <form onSubmit={submit} className="stack">
        <Field label={t('su.name')}><input required value={f.full_name} onChange={set('full_name')} autoComplete="name" /></Field>
        {r === 'merchant' && <Field label={t('su.store')}><input required value={f.store_name} onChange={set('store_name')} /></Field>}
        {r === 'student' && (
          <div className="grid2c">
            <Field label={t('su.faculty')}><input required value={f.faculty} onChange={set('faculty')} /></Field>
            <Field label={t('su.year')}>
              <select required value={f.study_year} onChange={set('study_year')}>
                <option value="">{t('su.choose')}</option>
                {(['su.y1', 'su.y2', 'su.y3', 'su.y4'] as Key[]).map((k) => <option key={k}>{t(k)}</option>)}
              </select>
            </Field>
          </div>
        )}
        <Field label={t('su.phone')}><input required inputMode="tel" value={f.phone} onChange={set('phone')} dir="ltr" placeholder="01xxxxxxxxx" autoComplete="tel" /></Field>
        <Field label={t('l.email')}><input required type="email" value={f.email} onChange={set('email')} dir="ltr" autoComplete="email" /></Field>
        <Field label={t('l.password')} hint={t('su.pwHint')}><input required type="password" value={f.password} onChange={set('password')} dir="ltr" autoComplete="new-password" /></Field>
        {r === 'student' && (
          <Field label={t('su.ref')} hint={f.ref_code ? t('su.refHint') : undefined}>
            <input value={f.ref_code} onChange={(e) => setF({ ...f, ref_code: e.target.value.toUpperCase().slice(0, 8) })} dir="ltr" placeholder="ABC123" />
          </Field>
        )}
        {r === 'student' && <p className="hint">{t('su.studentNote')}</p>}
        <button className="btn primary" disabled={busy}>{busy ? t('su.busy') : role(r, 'cta')}</button>
        <p className="center hint">{t('w.have')} <Link to="/login">{t('w.login')}</Link></p>
      </form>
    </AuthFrame>
  );
}

function AuthFrame({ title, sub, children }: { title: string; sub?: string; children: React.ReactNode }) {
  return (
    <div className="authframe">
      <div className="row between"><Link to="/welcome" className="auth-brand"><Logo kind="lockup" h={40} /></Link><LangToggle /></div>
      <h1 className="h1">{title}</h1>
      {sub && <p className="sub">{sub}</p>}
      <div className="card">{children}</div>
    </div>
  );
}
