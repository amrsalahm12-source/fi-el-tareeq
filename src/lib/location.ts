import { createContext, useContext, useEffect, useRef, useState } from 'react';
import { api } from './api';
import { metersBetween } from './geo';

export type ShareState = 'off' | 'starting' | 'on' | 'denied' | 'unsupported' | 'error';
export const ShareCtx = createContext<{ state: ShareState; last: { lat: number; lng: number } | null }>({ state: 'off', last: null });
export const useShare = () => useContext(ShareCtx);

/**
 * While the student has an order in progress, send the phone's location every ~15 s (or after moving 40 m)
 * so the sender, the recipient (after pickup) and the ops team can follow the whole trip live.
 * Works while the app is open on the screen (a web app can't track in the background).
 */
export function useShareLocation(active: boolean) {
  const [state, setState] = useState<ShareState>('off');
  const [last, setLast] = useState<{ lat: number; lng: number } | null>(null);
  const sent = useRef<{ lat: number; lng: number; at: number } | null>(null);

  useEffect(() => {
    if (!active) { setState('off'); return; }
    if (!('geolocation' in navigator)) { setState('unsupported'); return; }
    setState('starting');
    const push = (lat: number, lng: number, acc?: number, force = false) => {
      const prev = sent.current;
      const now = Date.now();
      if (!force && prev && now - prev.at < 15000 && metersBetween(prev, { lat, lng }) < 40) return;
      sent.current = { lat, lng, at: now };
      api.pushLocation(lat, lng, acc).catch(() => { /* offline for a moment: the next fix retries */ });
    };
    const id = navigator.geolocation.watchPosition(
      (p) => {
        setState('on');
        const here = { lat: p.coords.latitude, lng: p.coords.longitude };
        setLast(here);
        push(here.lat, here.lng, p.coords.accuracy);
      },
      (e) => setState(e.code === e.PERMISSION_DENIED ? 'denied' : 'error'),
      { enableHighAccuracy: true, maximumAge: 10000, timeout: 30000 },
    );
    // phones pause GPS updates when standing still: re-send every 30 s so the map shows "still here"
    const beat = setInterval(() => {
      const s = sent.current;
      if (s && document.visibilityState === 'visible' && Date.now() - s.at > 30000) push(s.lat, s.lng, undefined, true);
    }, 10000);
    return () => { navigator.geolocation.clearWatch(id); clearInterval(beat); };
  }, [active]);

  return { state, last };
}

/**
 * "Around me now" mode: while the student is online, keep their current spot fresh on the server
 * (every ~60 s or after moving 150 m) so orders picked up near them show up.
 */
export function useHere(active: boolean, onFix?: () => void) {
  const [state, setState] = useState<ShareState>('off');
  const sent = useRef<{ lat: number; lng: number; at: number } | null>(null);
  const cb = useRef(onFix);
  cb.current = onFix;
  useEffect(() => {
    if (!active) { setState('off'); return; }
    if (!('geolocation' in navigator)) { setState('unsupported'); return; }
    setState('starting');
    const id = navigator.geolocation.watchPosition(
      (p) => {
        setState('on');
        const here = { lat: p.coords.latitude, lng: p.coords.longitude };
        const prev = sent.current;
        if (prev && Date.now() - prev.at < 60000 && metersBetween(prev, here) < 150) return;
        sent.current = { ...here, at: Date.now() };
        api.setHere(here.lat, here.lng).then(() => cb.current?.()).catch(() => { /* retry on next fix */ });
      },
      (e) => setState(e.code === e.PERMISSION_DENIED ? 'denied' : 'error'),
      { enableHighAccuracy: false, maximumAge: 30000, timeout: 30000 },
    );
    return () => navigator.geolocation.clearWatch(id);
  }, [active]);
  return state;
}
