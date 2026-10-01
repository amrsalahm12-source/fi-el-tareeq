import { useCallback, useEffect, useRef, useState } from 'react';
import { supabase } from './supabase';

// load data, refresh on an interval and whenever the listed tables change (Supabase Realtime)
export function useLive<T>(loader: () => Promise<T>, deps: unknown[], opts: { every?: number; tables?: string[] } = {}) {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const ref = useRef(loader);
  ref.current = loader;
  const seq = useRef(0);

  // only the newest request may write: a slow old answer (e.g. after switching a tab) is dropped
  const reload = useCallback(async () => {
    const my = ++seq.current;
    try { const d = await ref.current(); if (my === seq.current) { setData(d); setError(null); } }
    catch (e) { if (my === seq.current) setError((e as Error).message); }
    finally { if (my === seq.current) setLoading(false); }
  }, []);

  useEffect(() => {
    reload();
    // several DB changes often arrive together: wait a moment and reload once
    let debounce: ReturnType<typeof setTimeout> | undefined;
    const soon = () => { clearTimeout(debounce); debounce = setTimeout(reload, 400); };
    // no polling while the app is in the background (saves battery + data on phones)
    const timer = opts.every ? setInterval(() => { if (document.visibilityState === 'visible') reload(); }, opts.every) : null;
    const channel = opts.tables?.length
      ? opts.tables.reduce(
          (ch, t) => ch.on('postgres_changes', { event: '*', schema: 'public', table: t }, soon),
          supabase.channel(`live-${opts.tables.join('-')}-${Math.random().toString(36).slice(2)}`),
        ).subscribe()
      : null;
    const onFocus = () => { if (document.visibilityState === 'visible') soon(); };
    window.addEventListener('focus', onFocus);
    document.addEventListener('visibilitychange', onFocus);
    return () => {
      clearTimeout(debounce);
      document.removeEventListener('visibilitychange', onFocus);
      if (timer) clearInterval(timer);
      if (channel) supabase.removeChannel(channel);
      window.removeEventListener('focus', onFocus);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);

  return { data, error, loading, reload, setData };
}
