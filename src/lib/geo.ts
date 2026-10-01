import type { Point } from './types';
import { shortLabel } from './format';

import { getLang, t } from '../i18n';
import { ALEX_POLYGON } from './area';

/** fetch that gives up after 8 seconds (a slow free map service must never leave a button stuck on "...").
 *  AbortController + setTimeout instead of AbortSignal.timeout so older iPhones work too. */
function fetchSoon(url: string, ms = 8000) {
  const ctl = new AbortController();
  const id = setTimeout(() => ctl.abort(), ms);
  return fetch(url, { signal: ctl.signal }).finally(() => clearTimeout(id));
}

// OpenStreetMap Nominatim: free, no key. Policy: max 1 request/second, no autocomplete-per-keystroke.
// We only call it on "search" and on pin drop. For heavy production traffic switch to MapTiler/Geoapify.
const NOMINATIM = 'https://nominatim.openstreetmap.org';
export const ALEX_CENTER: [number, number] = [31.2001, 29.9187];

// ===== service area: the real Alexandria Governorate boundary (lib/area.ts) =====
// The database checks the same polygon (0006_service_area_polygon.sql), so nobody can bypass it.
const lngs = ALEX_POLYGON.map((p) => p[0]);
const lats = ALEX_POLYGON.map((p) => p[1]);
export const SERVICE_AREA = { minLat: Math.min(...lats), maxLat: Math.max(...lats), minLng: Math.min(...lngs), maxLng: Math.max(...lngs) } as const;

/** Ray casting: is the point inside the governorate polygon? */
export function isInsideAlexandria(lat: number, lng: number): boolean {
  const a = SERVICE_AREA;
  if (lat < a.minLat || lat > a.maxLat || lng < a.minLng || lng > a.maxLng) return false;
  let inside = false;
  for (let i = 0, j = ALEX_POLYGON.length - 1; i < ALEX_POLYGON.length; j = i++) {
    const [xi, yi] = ALEX_POLYGON[i];
    const [xj, yj] = ALEX_POLYGON[j];
    if ((yi > lat) !== (yj > lat) && lng < ((xj - xi) * (lat - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

// place names in the person's language, falling back to the other one
const acceptLang = () => (getLang() === 'en' ? 'en,ar' : 'ar,en');

let last = 0;
async function politeFetch(url: string) {
  const wait = Math.max(0, 1100 - (Date.now() - last));
  if (wait) await new Promise((r) => setTimeout(r, wait));
  last = Date.now();
  const res = await fetchSoon(url);
  if (!res.ok) throw new Error('geocoder');
  return res.json();
}

export async function searchPlaces(q: string): Promise<Point[]> {
  if (q.trim().length < 3) return [];
  const url = `${NOMINATIM}/search?format=jsonv2&limit=6&countrycodes=eg&accept-language=${acceptLang()}` +
    `&viewbox=${SERVICE_AREA.minLng},${SERVICE_AREA.maxLat},${SERVICE_AREA.maxLng},${SERVICE_AREA.minLat}&bounded=1&q=${encodeURIComponent(q)}`;
  const rows: { lat: string; lon: string; display_name: string }[] = await politeFetch(url);
  return rows
    .map((r) => ({ lat: +r.lat, lng: +r.lon, label: shortLabel(r.display_name) }))
    .filter((p) => isInsideAlexandria(p.lat, p.lng));
}

export async function reverseLabel(lat: number, lng: number): Promise<string> {
  try {
    const r: { display_name?: string; name?: string } = await politeFetch(
      `${NOMINATIM}/reverse?format=jsonv2&zoom=17&accept-language=${acceptLang()}&lat=${lat}&lon=${lng}`);
    return shortLabel(r.name ? `${r.name}، ${r.display_name}` : r.display_name || '') || t('mp.point');
  } catch {
    return t('mp.point');
  }
}

export function myLocation(): Promise<{ lat: number; lng: number }> {
  return new Promise((resolve, reject) => {
    if (!navigator.geolocation) return reject(new Error(t('mp.noGeo')));
    navigator.geolocation.getCurrentPosition(
      (p) => resolve({ lat: p.coords.latitude, lng: p.coords.longitude }),
      () => reject(new Error(t('mp.geoFail'))),
      { enableHighAccuracy: true, timeout: 10000 });
  });
}

// ===== real street routes (OSRM, free, no key) =====
// Public demo server: fine for the pilot (light traffic). For real traffic run your own OSRM
// (or set VITE_ROUTING_URL). The database uses the same service for the price (settings.routing_url).
export const ROUTING_URL = ((import.meta.env.VITE_ROUTING_URL as string) || 'https://router.project-osrm.org').replace(/\/$/, '');

export interface RoadRoute { coords: [number, number][]; km: number; minutes: number }
const routeCache = new Map<string, Promise<RoadRoute | null>>();
let lastRoute = 0;

/** Street route between two points ([lat,lng] list for drawing). null if the service is down. */
export function roadRoute(a: { lat: number; lng: number }, b: { lat: number; lng: number }): Promise<RoadRoute | null> {
  const key = [a.lat, a.lng, b.lat, b.lng].map((n) => n.toFixed(5)).join(',');
  const hit = routeCache.get(key);
  if (hit) return hit;
  const job = (async () => {
    // be polite with the free server: at most ~1 request per second from this phone
    const wait = Math.max(0, 1000 - (Date.now() - lastRoute));
    if (wait) await new Promise((r) => setTimeout(r, wait));
    lastRoute = Date.now();
    try {
      const res = await fetchSoon(`${ROUTING_URL}/route/v1/driving/${a.lng},${a.lat};${b.lng},${b.lat}?overview=full&geometries=geojson`);
      if (!res.ok) return null;
      const j = await res.json();
      const r = j?.routes?.[0];
      if (j?.code !== 'Ok' || !r?.geometry?.coordinates?.length) return null;
      return {
        coords: (r.geometry.coordinates as [number, number][]).map(([lng, lat]) => [lat, lng] as [number, number]),
        km: Math.round(r.distance / 100) / 10,
        minutes: Math.round(r.duration / 60),
      };
    } catch { return null; }
  })();
  routeCache.set(key, job);
  job.then((r) => { if (!r) routeCache.delete(key); });   // failed: try again next time
  return job;
}

/** Keep a long route light enough to store and match against (every ~150 m, max 150 points). */
export function simplifyPath(coords: [number, number][], max = 150): [number, number][] {
  if (coords.length <= 2) return coords;
  const out: [number, number][] = [coords[0]];
  let last = coords[0];
  for (let i = 1; i < coords.length - 1; i++) {
    const c = coords[i];
    if (Math.hypot((c[0] - last[0]) * 111, (c[1] - last[1]) * 95) >= 0.15) { out.push(c); last = c; }
  }
  out.push(coords[coords.length - 1]);
  if (out.length <= max) return out.map(([la, ln]) => [+la.toFixed(5), +ln.toFixed(5)]);
  const step = (out.length - 1) / (max - 1);
  return Array.from({ length: max }, (_, i) => out[Math.round(i * step)]).map(([la, ln]) => [+la.toFixed(5), +ln.toFixed(5)]);
}

/** distance in meters between two points (for "did the phone really move?") */
export function metersBetween(a: { lat: number; lng: number }, b: { lat: number; lng: number }): number {
  const R = 6371000, toR = Math.PI / 180;
  const dLat = (b.lat - a.lat) * toR, dLng = (b.lng - a.lng) * toR;
  const x = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * toR) * Math.cos(b.lat * toR) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(x));
}
