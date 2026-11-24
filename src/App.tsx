import { Component, lazy, Suspense, useEffect, useState, type ErrorInfo, type FormEvent, type ReactNode } from 'react';
import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom';
import { AuthProvider, clearSavedLogin, homeFor, useAuth } from './lib/auth';
import { saveConnection, supabaseConfigured } from './lib/supabase';
import { Logo, Spinner, ToastProvider } from './components/ui';
import { ChangePasswordScreen, Login, Signup, Welcome } from './features/auth/Auth';
import { BlockedScreen, Heartbeat } from './components/Team';
import { t, useT } from './i18n';

// each face is its own chunk: a student never downloads the admin dashboard
const StudentApp = lazy(() => import('./features/student/StudentApp'));
const SenderApp = lazy(() => import('./features/sender/SenderApp'));
const Track = lazy(() => import('./features/track/Track'));
const Admin = lazy(() => import('./features/admin/Admin'));

/** Shown instead of an endless spinner when the account can't be loaded. */
function AuthProblemScreen() {
  const { problem, refresh, resetLogin } = useAuth();
  if (!problem) return null;
  const title = problem.kind === 'expired' ? t('ae.expiredT') : problem.kind === 'network' ? t('ae.networkT')
    : problem.kind === 'no_profile' ? t('ae.noProfileT') : t('ae.otherT');
  const body = problem.kind === 'expired' ? t('ae.expired') : problem.kind === 'network' ? t('ae.network')
    : problem.kind === 'no_profile' ? t('ae.noProfile') : t('ae.other');
  return (
    <div className="authframe">
      <Logo kind="full" h={110} />
      <h1 className="h1">{title}</h1>
      <p className="sub">{body}</p>
      <div className="card stack">
        {problem.kind !== 'expired' && <button className="btn primary" onClick={() => refresh()}>{t('ae.retry')}</button>}
        <button className={`btn ${problem.kind === 'expired' ? 'primary' : 'ghost'}`}
          onClick={async () => { await resetLogin(); window.location.replace('/login'); }}>{t('ae.relogin')}</button>
        {problem.detail && <details className="hint"><summary>{t('ae.details')}</summary><code dir="ltr">{problem.detail}</code></details>}
      </div>
    </div>
  );
}

/** Loading screen that offers a way out if it takes too long. */
function Loading({ label }: { label?: string }) {
  const [slow, setSlow] = useState(false);
  const { resetLogin } = useAuth();
  useEffect(() => { const id = setTimeout(() => setSlow(true), 10000); return () => clearTimeout(id); }, []);
  return (
    <div>
      <Spinner label={label} />
      {slow && (
        <div className="authframe center">
          <p className="sub">{t('ae.slow')}</p>
          <button className="btn ghost" onClick={() => window.location.reload()}>{t('ae.retry')}</button>
          <button className="btn ghost" onClick={async () => { await resetLogin(); window.location.replace('/login'); }}>{t('ae.relogin')}</button>
        </div>
      )}
    </div>
  );
}

function Guard({ role, children }: { role: string | string[]; children: ReactNode }) {
  const { session, profile, loading, problem } = useAuth();
  if (problem) return <AuthProblemScreen />;
  if (loading) return <Loading />;
  if (!session) return <Navigate to="/welcome" replace />;
  if (!profile) return <Loading label={t('c.preparing')} />;
  const ok = Array.isArray(role) ? role.includes(profile.role) : profile.role === role;
  if (!ok) return <Navigate to={homeFor(profile.role)} replace />;
  if (profile.blocked && profile.role !== 'admin') return <BlockedScreen />;
  if (profile.must_change_password) return <ChangePasswordScreen />;
  return <><Heartbeat />{children}</>;
}

function Root() {
  const { session, profile, loading, problem } = useAuth();
  if (problem) return <AuthProblemScreen />;
  if (loading) return <Loading />;
  if (!session) return <Navigate to="/welcome" replace />;
  if (!profile) return <Loading label={t('c.preparing')} />;
  return <Navigate to={homeFor(profile.role)} replace />;
}

function SetupNeeded() {
  const [url, setUrl] = useState('');
  const [key, setKey] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true); setErr(null);
    const problem = await saveConnection(url, key);
    setBusy(false);
    if (problem) return setErr(problem);
    window.location.replace('/');
  };
  return (
    <div className="authframe">
      <Logo kind="full" h={110} />
      <h1 className="h1">اربط التطبيق بـ Supabase</h1>
      <p className="sub">مرة واحدة بس على الجهاز ده. هتلاقي القيمتين في Supabase ← Project Settings ← API (أو Data API / API Keys).</p>
      <form className="card stack" onSubmit={submit}>
        <label className="field"><span className="field-l">Project URL</span>
          <input dir="ltr" required value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://xxxx.supabase.co" autoComplete="off" /></label>
        <label className="field"><span className="field-l">anon public key (أو publishable key)</span>
          <input dir="ltr" required value={key} onChange={(e) => setKey(e.target.value)} placeholder="eyJhbGciOi... أو sb_publishable_..." autoComplete="off" /></label>
        <p className="hint">⚠️ متحطش الـ service_role أو secret key هنا أبداً.</p>
        {err && <p className="hint bad">{err}</p>}
        <button className="btn primary" disabled={busy}>{busy ? 'بنتأكد من الاتصال...' : 'اربط وكمّل'}</button>
        <p className="hint">أو اعمل ملف <code>.env</code> جنب <code>package.json</code> (الشرح في README.md). الاتنين شغالين.</p>
      </form>
    </div>
  );
}

/** If any screen crashes, show a way back instead of a blank page. */
class ErrorBoundary extends Component<{ children: ReactNode }, { err: Error | null }> {
  state = { err: null as Error | null };
  static getDerivedStateFromError(err: Error) { return { err }; }
  componentDidCatch(err: Error, info: ErrorInfo) { console.error('App crashed:', err, info.componentStack); }
  render() {
    if (!this.state.err) return this.props.children;
    // a new version was deployed while the page was open: the old chunk is gone, so just reload
    if (/Failed to fetch dynamically imported module|Importing a module script failed|ChunkLoadError/i.test(this.state.err.message)) {
      window.location.reload();
      return null;
    }
    return (
      <div className="authframe">
        <Logo kind="full" h={110} />
        <h1 className="h1">{t('eb.title')}</h1>
        <p className="sub">{t('eb.body')}</p>
        <div className="card stack">
          <button className="btn primary" onClick={() => window.location.reload()}>{t('eb.reload')}</button>
          <button className="btn ghost" onClick={() => { clearSavedLogin(); window.location.replace('/welcome'); }}>{t('ae.relogin')}</button>
          <details className="hint"><summary>{t('ae.details')}</summary><code dir="ltr">{this.state.err.message}</code></details>
        </div>
      </div>
    );
  }
}

export default function App() {
  useT(); // re-render every screen when the language changes
  if (!supabaseConfigured) return <SetupNeeded />;
  return (
    <ErrorBoundary>
    <BrowserRouter>
      <ToastProvider>
        <AuthProvider>
          <Suspense fallback={<Spinner />}>
            <Routes>
              <Route path="/" element={<Root />} />
              <Route path="/welcome" element={<Welcome />} />
              <Route path="/login" element={<Login />} />
              <Route path="/signup/:role" element={<Signup />} />
              <Route path="/t/:token" element={<Track />} />
              <Route path="/s/*" element={<Guard role="student"><StudentApp /></Guard>} />
              <Route path="/m/*" element={<Guard role="merchant"><SenderApp base="/m" /></Guard>} />
              <Route path="/c/*" element={<Guard role="customer"><SenderApp base="/c" /></Guard>} />
              <Route path="/admin/*" element={<Guard role="admin"><Admin /></Guard>} />
              <Route path="*" element={<Navigate to="/" replace />} />
            </Routes>
          </Suspense>
        </AuthProvider>
      </ToastProvider>
    </BrowserRouter>
    </ErrorBoundary>
  );
}
