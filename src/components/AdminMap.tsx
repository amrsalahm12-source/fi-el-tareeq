import { Fragment, useMemo } from 'react';
import L from 'leaflet';
import { Circle, CircleMarker, MapContainer, Marker, Polygon, Polyline, Tooltip } from 'react-leaflet';
import { ALEX_CENTER, SERVICE_AREA } from '../lib/geo';
import { ALEX_POLYGON } from '../lib/area';
import { statusLabel, time } from '../lib/format';
import { t } from '../i18n';
import type { MapData, MapOrder } from '../lib/types';
import { HERO_ICON, Tiles } from './Maps';

const OPEN = ['awaiting_payment', 'waiting', 'requested'];
const MOVING = ['accepted', 'picked_up'];
const AREA = ALEX_POLYGON.map(([lng, lat]) => [lat, lng] as [number, number]);
const BOUNDS = L.latLngBounds([SERVICE_AREA.minLat, SERVICE_AREA.minLng], [SERVICE_AREA.maxLat, SERVICE_AREA.maxLng]);

/** colour of an order dot: does any student's daily route cover it? */
export function orderTone(o: MapOrder): 'gap' | 'thin' | 'ok' | 'moving' | 'done' | 'off' {
  if (MOVING.includes(o.status)) return 'moving';
  if (o.status === 'delivered') return 'done';
  if (!OPEN.includes(o.status)) return 'off';
  if (o.fit_all === 0) return 'gap';
  if (o.fit_online === 0) return 'thin';
  return 'ok';
}
const TONE_COLOR = { gap: '#C23B3B', thin: '#E08A00', ok: '#1F7A52', moving: '#39458A', done: '#1B2559', off: '#8B91AB' } as const;

export function AdminMap({ data, show, height = 540 }: {
  data: MapData; height?: number;
  show: { routes: boolean; orders: boolean; heroes: boolean; gapsOnly: boolean };
}) {
  const orders = useMemo(() => data.orders.filter((o) => !show.gapsOnly || ['gap', 'thin'].includes(orderTone(o))), [data.orders, show.gapsOnly]);
  return (
    <div className="map admin-map" style={{ height }}>
      <MapContainer center={ALEX_CENTER} bounds={BOUNDS} zoom={11} minZoom={9} scrollWheelZoom style={{ height: '100%' }}>
        <Tiles />
        <Polygon positions={AREA} interactive={false} pathOptions={{ color: '#1C7293', weight: 1.5, dashArray: '6 6', fillOpacity: 0.02 }} />
        {show.routes && data.students.map((s) => {
          const color = s.online ? '#1C7293' : '#8B91AB';
          if (s.mode === 'nearby') {
            // "around me now": the circle the student sees orders in
            return s.here ? (
              <Circle key={s.id} center={[s.here[0], s.here[1]]} radius={s.radius * 1000}
                pathOptions={{ color, weight: 2, dashArray: '4 6', fillColor: color, fillOpacity: s.online ? 0.1 : 0.04 }}>
                <Tooltip sticky>{s.name} • {s.online ? t('mp.a.online') : t('mp.a.offline')}<br />{t('mp.a.nearby', { n: s.radius, t: time(s.here[2]) })}{s.active ? ` • ${t('mp.a.busy', { n: s.active })}` : ''}</Tooltip>
              </Circle>
            ) : null;
          }
          if (!s.a || !s.b) return null;
          const line = s.path && s.path.length > 1 ? s.path : [s.a, s.b];
          return (
            <Polyline key={s.id} positions={line}
              pathOptions={{ color, weight: s.online ? 4 : 3, opacity: s.online ? 0.75 : 0.45, dashArray: s.path ? undefined : '4 8' }}>
              <Tooltip sticky>{s.name} • {s.online ? t('mp.a.online') : t('mp.a.offline')}<br />{s.a_label} ⟷ {s.b_label} • {t('mp.a.radius', { n: s.radius })}{s.active ? ` • ${t('mp.a.busy', { n: s.active })}` : ''}</Tooltip>
            </Polyline>
          );
        })}
        {show.orders && orders.map((o) => {
          const tone = orderTone(o);
          const c = TONE_COLOR[tone];
          const open = OPEN.includes(o.status) || MOVING.includes(o.status);
          return (
            <Fragment key={o.id}>
              {open && <Polyline positions={[o.pickup, o.dropoff]} pathOptions={{ color: c, weight: 2, dashArray: '2 6', opacity: 0.8 }} />}
              <CircleMarker center={o.pickup} radius={open ? 8 : 5} pathOptions={{ color: '#fff', weight: 2, fillColor: c, fillOpacity: 0.95 }}>
                <Tooltip>
                  <b>{o.no}</b> • {statusLabel(o.status)}<br />{o.pickup_label} {t('c.arrow')} {o.dropoff_label}<br />
                  {OPEN.includes(o.status) ? t('mp.a.fit', { a: o.fit_all, b: o.fit_online }) : ''}
                </Tooltip>
              </CircleMarker>
              {open && <CircleMarker center={o.dropoff} radius={4} pathOptions={{ color: c, weight: 2, fillColor: '#fff', fillOpacity: 1 }} />}
            </Fragment>
          );
        })}
        {show.heroes && data.orders.filter((o) => o.hero).map((o) => (
          <Marker key={`h-${o.id}`} position={[o.hero![0], o.hero![1]]} icon={HERO_ICON} zIndexOffset={1000}>
            <Tooltip>{o.no} • {t('loc.seen', { t: time(o.hero![2]) })}</Tooltip>
          </Marker>
        ))}
      </MapContainer>
    </div>
  );
}
