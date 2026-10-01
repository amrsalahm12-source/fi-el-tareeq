import { createClient } from '@supabase/supabase-js';

// Connection settings come from .env (VITE_*) or, if that file is missing,
// from the in-app setup screen (saved on this device only).
const LS_URL = 'ft_supabase_url';
const LS_KEY = 'ft_supabase_key';

function readLocal(k: string): string | undefined {
  try { return localStorage.getItem(k) || undefined; } catch { return undefined; }
}

const envUrl = import.meta.env.VITE_SUPABASE_URL as string | undefined;
const envKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined;
const envOk = Boolean(envUrl && envKey && !envUrl.includes('YOUR-PROJECT') && !envKey.includes('YOUR-ANON'));

const url = envOk ? envUrl : readLocal(LS_URL);
const key = envOk ? envKey : readLocal(LS_KEY);

export const supabaseConfigured = Boolean(url && key);
export const configSource: 'env' | 'device' | 'none' = envOk ? 'env' : supabaseConfigured ? 'device' : 'none';

export const supabase = createClient(url || 'http://localhost:54321', key || 'missing-key', {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
});

export function normalizeUrl(u: string): string {
  let v = u.trim().replace(/\/+$/, '');
  v = v.replace(/\/(rest|auth)\/v1.*$/, '');
  if (v && !/^https?:\/\//.test(v)) v = 'https://' + v;
  return v;
}

/** Check the values against the real project, then save them on this device. */
export async function saveConnection(rawUrl: string, rawKey: string): Promise<string | null> {
  const u = normalizeUrl(rawUrl);
  const k = rawKey.trim();
  if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/i.test(u)) return 'الـ Project URL لازم يكون بالشكل ده: https://xxxx.supabase.co';
  if (k.length < 20) return 'الـ key قصير. انسخه كامل.';
  if (k.startsWith('sb_secret_') || atobSafe(k.split('.')[1] || '').includes('service_role')) {
    return 'ده الـ service_role / secret key. استخدم الـ anon أو publishable key بس.';
  }
  try {
    const res = await fetch(`${u}/rest/v1/rpc/get_tracking`, {
      method: 'POST',
      headers: { apikey: k, 'Content-Type': 'application/json' },
      body: JSON.stringify({ p_token: 'connection-check' }),
    });
    if (res.status === 401 || res.status === 403) return 'الـ key مش مقبول. اتأكد إنك نسخت الـ anon / publishable key بتاع نفس المشروع.';
    if (res.status === 404) return 'اتصلنا بالمشروع بس قاعدة البيانات مش متجهزة. شغّل ملف 0001_init.sql في SQL Editor الأول.';
    if (!res.ok) return `المشروع رد بخطأ (${res.status}). اتأكد من الـ URL.`;
  } catch {
    return 'مقدرناش نوصل للمشروع. اتأكد من الـ URL والإنترنت.';
  }
  try { localStorage.setItem(LS_URL, u); localStorage.setItem(LS_KEY, k); }
  catch { return 'المتصفح مش سامح بالحفظ. جرّب متصفح تاني أو استخدم ملف .env'; }
  return null;
}

export function clearConnection() {
  try { localStorage.removeItem(LS_URL); localStorage.removeItem(LS_KEY); } catch { /* ignore */ }
}

function atobSafe(s: string): string {
  try { return atob(s.replace(/-/g, '+').replace(/_/g, '/')); } catch { return ''; }
}
