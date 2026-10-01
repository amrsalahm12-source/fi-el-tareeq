import { useEffect, useMemo, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import { MapContainer, Marker, Polygon, Polyline, TileLayer, useMap, useMapEvents, Circle } from 'react-leaflet';
import { ALEX_CENTER, isInsideAlexandria, myLocation, reverseLabel, roadRoute, searchPlaces, SERVICE_AREA, type RoadRoute } from '../lib/geo';
import { ALEX_POLYGON } from '../lib/area';
import { t } from '../i18n';
import type { Point } from '../lib/types';

const TILES = (import.meta.env.VITE_MAP_TILES as string) || 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
const ATTR = (import.meta.env.VITE_MAP_ATTRIBUTION as string) || '© OpenStreetMap contributors';

// brand pins (pure CSS, no image assets)
// Brand pins (from the logo): pickup = navy dot, drop-off = the logo's yellow location pin, hero = the backpack
const DROP_SVG = '<svg viewBox="0 0 30 40" width="30" height="40" aria-hidden="true"><path d="M15 1C7.3 1 1 7.2 1 14.9 1 25.3 15 39 15 39s14-13.7 14-24.1C29 7.2 22.7 1 15 1z" fill="#FDC208" stroke="#092559" stroke-width="2"/><circle cx="15" cy="14.5" r="5.2" fill="#fff" stroke="#092559" stroke-width="1.6"/></svg>';
export const pin = (kind: 'start' | 'end') => kind === 'end'
  ? L.divIcon({ className: '', html: `<span class="pin-drop">${DROP_SVG}</span>`, iconSize: [30, 40], iconAnchor: [15, 39] })
  : L.divIcon({ className: '', html: '<span class="pin pin-start"></span>', iconSize: [26, 26], iconAnchor: [13, 13] });
export const START = pin('start');
/** the hero's live position: the logo's backpack in a pulsing ring */
export const HERO_ICON = L.divIcon({ className: '', html: '<span class="pin-hero"><img src="/icons/favicon.svg" alt="" /></span>', iconSize: [36, 36], iconAnchor: [18, 18] });
// the map can't be dragged far outside Alexandria
const AREA_BOUNDS = L.latLngBounds([SERVICE_AREA.minLat, SERVICE_AREA.minLng], [SERVICE_AREA.maxLat, SERVICE_AREA.maxLng]);
const MAX_BOUNDS = AREA_BOUNDS.pad(0.15);
// the service area drawn on the picker, so people see where the app works
const AREA_LATLNGS = ALEX_POLYGON.map(([lng, lat]) => [lat, lng] as [number, number]);
function ServiceArea() {
  return <Polygon positions={AREA_LATLNGS} interactive={false}
    pathOptions={{ color: '#1C7293', weight: 2, dashArray: '6 6', fillColor: '#1C7293', fillOpacity: 0.04 }} />;
}
export const END = pin('end');

export function Tiles() { return <TileLayer url={TILES} attribution={ATTR} maxZoom={19} />; }

export function FitTo({ points }: { points: [number, number][] }) {
  const map = useMap();
  useEffect(() => {
    if (points.length === 1) map.setView(points[0], 15);
    else if (points.length > 1) map.fitBounds(L.latLngBounds(points), { padding: [36, 36] });
  }, [map, JSON.stringify(points)]); // eslint-disable-line react-hooks/exhaustive-deps
  return null;
}

function ClickToSet({ onPick }: { onPick: (lat: number, lng: number) => void }) {
  useMapEvents({ click: (e) => onPick(e.latlng.lat, e.latlng.lng) });
  return null;
}

/** Pick one point: search, "my location", tap on the map, or drag the pin. */
export function MapPicker({ value, onChange, kind = 'end', height = 260 }: {
  value: Point | null; onChange: (p: Point) => void; kind?: 'start' | 'end'; height?: number;
}) {
  const [q, setQ] = useState('');
  const [results, setResults] = useState<Point[]>([]);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const last = useRef('');

  const setAt = async (lat: number, lng: number, label?: string) => {
    if (!isInsideAlexandria(lat, lng)) { setMsg(t('mp.outside')); return; }
    setMsg(null);
    const key = `${lat},${lng}`;
    last.current = key;
    onChange({ lat, lng, label: label || '...' });
    if (label) return;
    const name = await reverseLabel(lat, lng);
    if (last.current === key) onChange({ lat, lng, label: name });   // the pin moved again meanwhile: keep the newer spot
  };
  const search = async () => {
    setBusy(true); setMsg(null);
    try { const r = await searchPlaces(q); setResults(r); if (!r.length) setMsg(t('mp.notFound')); }
    catch { setMsg(t('mp.down')); }
    finally { setBusy(false); }
  };
  const locate = async () => {
    setBusy(true); setMsg(null);
    try { const p = await myLocation(); await setAt(p.lat, p.lng); }
    catch (e) { setMsg((e as Error).message); }
    finally { setBusy(false); }
  };
  const icon = kind === 'start' ? START : END;
  const center: [number, number] = value ? [value.lat, value.lng] : ALEX_CENTER;

  return (
    <div className="picker">
      <div className="picker-bar">
        <input value={q} onChange={(e) => setQ(e.target.value)} placeholder={t('mp.search')}
          onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); search(); } }} aria-label={t('mp.go')} />
        <button type="button" className="btn small primary" onClick={search} disabled={busy}>{t('mp.go')}</button>
        <button type="button" className="btn small ghost" onClick={locate} disabled={busy} title={t('mp.meTitle')}>{t('mp.me')}</button>
      </div>
      {results.length > 0 && (
        <ul className="picker-results">
          {results.map((r, i) => (
            <li key={i}><button type="button" onClick={() => { setAt(r.lat, r.lng, r.label); setResults([]); }}>{r.label}</button></li>
          ))}
        </ul>
      )}
      {msg && <p className="hint bad">{msg}</p>}
      <div className="map" style={{ height }}>
        <MapContainer center={center} zoom={13} minZoom={10} maxBounds={MAX_BOUNDS} maxBoundsViscosity={0.8} scrollWheelZoom style={{ height: '100%' }}>
          <Tiles />
          <ServiceArea />
          <ClickToSet onPick={(lat, lng) => setAt(lat, lng)} />
          {value && (
            <>
              <Marker position={[value.lat, value.lng]} icon={icon} draggable
                eventHandlers={{ dragend: (e) => { const ll = (e.target as L.Marker).getLatLng(); setAt(ll.lat, ll.lng); } }} />
              <FitTo points={[[value.lat, value.lng]]} />
            </>
          )}
        </MapContainer>
      </div>
      <p className="picker-label">{value ? <><span className="pl-dot" />{value.label}</> : <span className="hint">{t('mp.tap')}</span>}</p>
    </div>
  );
}

/** Street route between two points (null while loading or if the free routing service is down). */
export function useRoadRoute(a: { lat: number; lng: number } | null, b: { lat: number; lng: number } | null) {
  const [route, setRoute] = useState<RoadRoute | null>(null);
  useEffect(() => {
    let alive = true;
    setRoute(null);
    if (a && b) roadRoute(a, b).then((r) => { if (alive) setRoute(r); });
    return () => { alive = false; };
  }, [a?.lat, a?.lng, b?.lat, b?.lng]); // eslint-disable-line react-hooks/exhaustive-deps
  return route;
}

type LL = { lat: number; lng: number };
/**
 * Read-only map: pickup → dropoff along the real streets (dashed straight line if routing is down).
 * Optional: the student's route corridor, the hero's live position, and the trip so far (trail).
 */
export function RouteMap({ a, b, height = 200, corridorKm, live, trail, path, caption = true }: {
  a: Point | LL; b: Point | LL; height?: number; corridorKm?: number;
  live?: LL | null; trail?: [number, number][]; path?: [number, number][] | null; caption?: boolean;
}) {
  const pts = useMemo<[number, number][]>(() => [[a.lat, a.lng], [b.lat, b.lng]], [a.lat, a.lng, b.lat, b.lng]);
  const road = useRoadRoute(path ? null : a, path ? null : b);
  const line = path && path.length > 1 ? path : road?.coords;
  const fit = useMemo<[number, number][]>(() => (live ? [...pts, [live.lat, live.lng]] : pts), [pts, live?.lat, live?.lng]); // eslint-disable-line react-hooks/exhaustive-deps
  return (
    <>
      <div className="map" style={{ height }}>
        <MapContainer center={pts[0]} zoom={13} scrollWheelZoom={false} dragging style={{ height: '100%' }} attributionControl>
          <Tiles />
          {line
            ? <Polyline positions={line} pathOptions={{ color: '#1B2559', weight: 5, opacity: 0.8, lineCap: 'round', lineJoin: 'round' }} />
            : <Polyline positions={pts} pathOptions={{ color: '#1B2559', weight: 4, dashArray: '2 10', lineCap: 'round' }} />}
          {corridorKm && line && <Polyline positions={line} interactive={false}
            pathOptions={{ color: '#F5B82E', weight: 18, opacity: 0.18, lineCap: 'round', lineJoin: 'round' }} />}
          {corridorKm && !line && <Circle center={pts[0]} radius={corridorKm * 1000} pathOptions={{ color: '#F5B82E', weight: 1, fillOpacity: 0.08 }} />}
          {trail && trail.length > 1 && <Polyline positions={trail} pathOptions={{ color: '#F5B82E', weight: 5, opacity: 0.95, lineCap: 'round' }} />}
          <Marker position={pts[0]} icon={START} />
          <Marker position={pts[1]} icon={END} />
          {live && <Marker position={[live.lat, live.lng]} icon={HERO_ICON} zIndexOffset={1000} />}
          <FitTo points={fit} />
        </MapContainer>
      </div>
      {caption && road && !path && <p className="hint map-cap">{t('mp.road', { km: road.km.toFixed(1), min: road.minutes })}</p>}
    </>
  );
}

/**
 * ONE map for two points (pickup + drop-off, or home + college): pick which point you're setting,
 * then search, "my location", tap the map or drag the pin. The street route between them is drawn
 * as soon as both are set. Tapping the first point jumps to the second automatically.
 */
export function DualMapPicker({ a, b, onA, onB, labelA, labelB, height = 300, corridorKm, start = 'a' }: {
  a: Point | null; b: Point | null; onA: (p: Point) => void; onB: (p: Point) => void;
  labelA: string; labelB: string; height?: number; corridorKm?: number; start?: 'a' | 'b';
}) {
  const [active, setActive] = useState<'a' | 'b'>(start === 'b' || (a && !b) ? 'b' : 'a');
  const [q, setQ] = useState('');
  const [results, setResults] = useState<Point[]>([]);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const road = useRoadRoute(a && b ? a : null, a && b ? b : null);
  const cur = active === 'a' ? a : b;

  const last = useRef({ a: '', b: '' });
  const put = async (which: 'a' | 'b', lat: number, lng: number, label?: string) => {
    if (!isInsideAlexandria(lat, lng)) { setMsg(t('mp.outside')); return; }
    setMsg(null);
    const set = which === 'a' ? onA : onB;
    const key = `${lat},${lng}`;
    last.current[which] = key;
    set({ lat, lng, label: label || '...' });
    if (!label) {
      const name = await reverseLabel(lat, lng);
      if (last.current[which] === key) set({ lat, lng, label: name });   // a slow lookup never drags the pin back
    }
    // first point done and the second still empty: move on to it
    if (which === 'a' && !b) setActive('b');
  };
  const search = async () => {
    setBusy(true); setMsg(null);
    try { const r = await searchPlaces(q); setResults(r); if (!r.length) setMsg(t('mp.notFound')); }
    catch { setMsg(t('mp.down')); }
    finally { setBusy(false); }
  };
  const locate = async () => {
    setBusy(true); setMsg(null);
    try { const p = await myLocation(); await put(active, p.lat, p.lng); }
    catch (e) { setMsg((e as Error).message); }
    finally { setBusy(false); }
  };
  const fit = useMemo<[number, number][]>(() => [a, b].filter(Boolean).map((p) => [p!.lat, p!.lng] as [number, number]),
    [a?.lat, a?.lng, b?.lat, b?.lng]); // eslint-disable-line react-hooks/exhaustive-deps
  const line = road?.coords;

  return (
    <div className="picker dual">
      <div className="dual-tabs" role="tablist">
        <button type="button" role="tab" aria-selected={active === 'a'} className={`dual-tab ${active === 'a' ? 'on' : ''}`} onClick={() => { setActive('a'); setResults([]); }}>
          <span className="pl-dot start" /><span className="dual-t"><small>{labelA}</small><b>{a?.label || t('mp.choose')}</b></span>
        </button>
        <button type="button" role="tab" aria-selected={active === 'b'} className={`dual-tab ${active === 'b' ? 'on' : ''}`} onClick={() => { setActive('b'); setResults([]); }}>
          <span className="pl-dot end" /><span className="dual-t"><small>{labelB}</small><b>{b?.label || t('mp.choose')}</b></span>
        </button>
      </div>
      <div className="picker-bar">
        <input value={q} onChange={(e) => setQ(e.target.value)} placeholder={t('mp.searchFor', { what: active === 'a' ? labelA : labelB })}
          onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); search(); } }} aria-label={t('mp.go')} />
        <button type="button" className="btn small primary" onClick={search} disabled={busy}>{t('mp.go')}</button>
        <button type="button" className="btn small ghost" onClick={locate} disabled={busy} title={t('mp.meTitle')}>{t('mp.me')}</button>
      </div>
      {results.length > 0 && (
        <ul className="picker-results">
          {results.map((r, i) => (
            <li key={i}><button type="button" onClick={() => { put(active, r.lat, r.lng, r.label); setResults([]); setQ(''); }}>{r.label}</button></li>
          ))}
        </ul>
      )}
      {msg && <p className="hint bad">{msg}</p>}
      <div className="map" style={{ height }}>
        <MapContainer center={cur ? [cur.lat, cur.lng] : ALEX_CENTER} zoom={13} minZoom={10} maxBounds={MAX_BOUNDS} maxBoundsViscosity={0.8} scrollWheelZoom style={{ height: '100%' }}>
          <Tiles />
          <ServiceArea />
          <ClickToSet onPick={(lat, lng) => put(active, lat, lng)} />
          {line && corridorKm && <Polyline positions={line} interactive={false} pathOptions={{ color: '#FDC208', weight: 18, opacity: 0.2, lineCap: 'round' }} />}
          {line
            ? <Polyline positions={line} pathOptions={{ color: '#092559', weight: 5, opacity: 0.8, lineCap: 'round', lineJoin: 'round' }} />
            : a && b ? <Polyline positions={fit} pathOptions={{ color: '#092559', weight: 4, dashArray: '2 10', lineCap: 'round' }} /> : null}
          {a && <Marker position={[a.lat, a.lng]} icon={START} draggable
            eventHandlers={{ dragend: (e) => { const ll = (e.target as L.Marker).getLatLng(); put('a', ll.lat, ll.lng); } }} />}
          {b && <Marker position={[b.lat, b.lng]} icon={END} draggable
            eventHandlers={{ dragend: (e) => { const ll = (e.target as L.Marker).getLatLng(); put('b', ll.lat, ll.lng); } }} />}
          <FitTo points={fit} />
        </MapContainer>
      </div>
      <p className="hint map-cap">{road ? t('mp.road', { km: road.km.toFixed(1), min: road.minutes }) : t('mp.tapFor', { what: active === 'a' ? labelA : labelB })}</p>
    </div>
  );
}
