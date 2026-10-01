import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from 'react';
import type { PostgrestError, Session } from '@supabase/supabase-js';
import { supabase } from './supabase';
import type { MerchantProfile, Profile, StudentProfile } from './types';

export type AuthProblem = { kind: 'expired' | 'no_profile' | 'network' | 'other'; detail?: string };

interface AuthState {
  session: Session | null;
  profile: Profile | null;
  student: StudentProfile | null;
  merchant: MerchantProfile | null;
  staff: { title: string; perms: string[] } | null;
  can: (perm: string) => boolean;
  loading: boolean;
  problem: AuthProblem | null;
  refresh: () => Promise<void>;
  signOut: () => Promise<void>;
  resetLogin: () => Promise<void>;
}

const Ctx = createContext<AuthState | null>(null);

// PostgREST answers 401 when the login token is expired/invalid (PGRST301/PGRST303) or missing
const isAuthError = (e: PostgrestError | null) =>
  !!e && (/JWT|jwt|PGRST30[0-9]/.test(`${e.code} ${e.message}`) || (e as unknown as { status?: number }).status === 401);
const isNetworkError = (e: unknown) => /Failed to fetch|NetworkError|Load failed/i.test(String((e as { message?: string })?.message ?? e));

/** Remove this app's saved login from the browser (keeps the Supabase connection + language). */
export function clearSavedLogin() {
  try { Object.keys(localStorage).filter((k) => k.startsWith('sb-') && k.endsWith('-auth-token')).forEach((k) => localStorage.removeItem(k)); } catch { /* ignore */ }
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [student, setStudent] = useState<StudentProfile | null>(null);
  const [merchant, setMerchant] = useState<MerchantProfile | null>(null);
  const [staff, setStaff] = useState<{ title: string; perms: string[] } | null>(null);
  const [loading, setLoading] = useState(true);
  const [problem, setProblem] = useState<AuthProblem | null>(null);
  const lastUid = useRef<string | null>(null);

  const clear = () => { setProfile(null); setStudent(null); setMerchant(null); setStaff(null); };

  const load = useCallback(async (s: Session | null) => {
    if (!s) { lastUid.current = null; clear(); return; }   // keep any problem message visible after a forced logout
    setProblem(null);
    const uid = s.user.id;
    try {
      // 1) the profile (created by a DB trigger right after sign-up: retry briefly if it isn't there yet)
      let res = await supabase.from('profiles').select('*').eq('id', uid).maybeSingle();
      if (isAuthError(res.error)) {
        // old/expired token saved in the browser: refresh once, then retry
        const r = await supabase.auth.refreshSession();
        if (r.error || !r.data.session) {
          await supabase.auth.signOut({ scope: 'local' }).catch(() => {});
          clearSavedLogin(); clear(); setSession(null);
          setProblem({ kind: 'expired', detail: res.error?.message });
          return;
        }
        res = await supabase.from('profiles').select('*').eq('id', uid).maybeSingle();
      }
      for (let i = 0; i < 3 && !res.error && !res.data; i++) {
        await new Promise((r) => setTimeout(r, 700));
        res = await supabase.from('profiles').select('*').eq('id', uid).maybeSingle();
      }
      if (res.error) { clear(); setProblem({ kind: isAuthError(res.error) ? 'expired' : 'other', detail: `${res.error.code ?? ''} ${res.error.message}`.trim() }); return; }
      if (!res.data) {
        // account made before the tables existed / from the dashboard: let the database repair it once
        await supabase.rpc('repair_my_account');
        res = await supabase.from('profiles').select('*').eq('id', uid).maybeSingle();
      }
      const prof = res.data as Profile | null;
      if (!prof) { clear(); setProblem({ kind: 'no_profile', detail: uid }); return; }

      // 2) only the one extra table this role needs
      let sp: StudentProfile | null = null, mp: MerchantProfile | null = null, st: { title: string; perms: string[] } | null = null;
      const roleRow = async (table: 'student_profiles' | 'merchant_profiles') => {
        let r = await supabase.from(table).select('*').eq('id', uid).maybeSingle();
        if (r.error) throw r.error;
        if (!r.data) {   // missing row (e.g. role changed by hand): repair once, then read again
          await supabase.rpc('repair_my_account');
          r = await supabase.from(table).select('*').eq('id', uid).maybeSingle();
          if (r.error) throw r.error;
        }
        return r.data;
      };
      if (prof.role === 'student') {
        sp = (await roleRow('student_profiles')) as StudentProfile | null;
        if (!sp) { clear(); setProblem({ kind: 'no_profile', detail: `student_profiles: ${uid}` }); return; }
      } else if (prof.role === 'merchant') {
        mp = (await roleRow('merchant_profiles')) as MerchantProfile | null;
        if (!mp) { clear(); setProblem({ kind: 'no_profile', detail: `merchant_profiles: ${uid}` }); return; }
      } else if (prof.role === 'admin') {
        const r = await supabase.rpc('my_staff');
        const row = Array.isArray(r.data) ? r.data[0] : r.data;
        st = row ? { title: row.title, perms: row.perms ?? [] } : { title: '', perms: [] };
      }
      lastUid.current = uid;
      setStudent(sp); setMerchant(mp); setStaff(st); setProfile(prof);
    } catch (e) {
      clear();
      setProblem({ kind: isNetworkError(e) ? 'network' : 'other', detail: (e as { message?: string })?.message ?? String(e) });
    }
  }, []);

  useEffect(() => {
    let alive = true;
    supabase.auth.getSession()
      .then(async ({ data, error }) => {
        if (error) {
          // weak network: keep the saved login and offer a retry; only a real auth error logs out
          if (isNetworkError(error)) { setProblem({ kind: 'network', detail: error.message }); return; }
          clearSavedLogin(); setProblem({ kind: 'expired', detail: error.message }); return;
        }
        if (!alive) return;
        setSession(data.session);
        await load(data.session);
      })
      .catch((e) => setProblem({ kind: isNetworkError(e) ? 'network' : 'other', detail: String(e?.message ?? e) }))
      .finally(() => alive && setLoading(false));
    const { data: sub } = supabase.auth.onAuthStateChange((event, s) => {
      setSession(s);
      if (event === 'INITIAL_SESSION' || event === 'TOKEN_REFRESHED') return;
      if (event === 'SIGNED_IN' && s?.user.id === lastUid.current) return;
      // Supabase: never call Supabase inside this callback (it can lock up the page); run it right after
      setTimeout(() => { load(s); }, 0);
    });
    return () => { alive = false; sub.subscription.unsubscribe(); };
  }, [load]);

  // keep the account fresh without a reload: approval, block, delivery count (every minute + when the app comes back)
  const soft = useCallback(async () => {
    const uid = lastUid.current;
    if (!uid) return;
    try {
      const p = await supabase.from('profiles').select('*').eq('id', uid).maybeSingle();
      if (p.data) setProfile((cur) => (JSON.stringify(cur) === JSON.stringify(p.data) ? cur : (p.data as Profile)));
      if ((p.data as Profile | null)?.role === 'student') {
        const s = await supabase.from('student_profiles').select('*').eq('id', uid).maybeSingle();
        if (s.data) setStudent((cur) => (JSON.stringify(cur) === JSON.stringify(s.data) ? cur : (s.data as StudentProfile)));
      }
    } catch { /* offline: try again next time */ }
  }, []);
  useEffect(() => {
    const tick = () => { if (document.visibilityState === 'visible') soft(); };
    const id = setInterval(tick, 60000);
    document.addEventListener('visibilitychange', tick);
    window.addEventListener('focus', tick);
    return () => { clearInterval(id); document.removeEventListener('visibilitychange', tick); window.removeEventListener('focus', tick); };
  }, [soft]);

  const value: AuthState = {
    session, profile, student, merchant, staff, loading, problem,
    can: (perm: string) => !!staff && (staff.perms.includes('*') || staff.perms.includes(perm)),
    refresh: () => (session ? load(session) : (window.location.reload(), Promise.resolve())),
    signOut: async () => {
      // a student who logs out is no longer online (otherwise ops may assign orders to nobody)
      if (profile?.role === 'student') { try { await supabase.rpc('set_online', { p_online: false }); } catch { /* ignore */ } }
      await supabase.auth.signOut().catch(() => {}); clearSavedLogin(); clear(); setSession(null);
    },
    resetLogin: async () => {
      await supabase.auth.signOut({ scope: 'local' }).catch(() => {});
      clearSavedLogin(); clear(); setSession(null); setProblem(null);
    },
  };
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

export function useAuth() {
  const v = useContext(Ctx);
  if (!v) throw new Error('useAuth outside provider');
  return v;
}

export const homeFor = (role?: string) =>
  role === 'student' ? '/s' : role === 'merchant' ? '/m' : role === 'admin' ? '/admin' : role === 'customer' ? '/c' : '/welcome';
