import type { OrderEvent, OrderStatus, ParcelSize } from './types';
import { locale, t, type Key } from '../i18n';

export const STATUS_TONE: Record<OrderStatus, 'wait' | 'info' | 'move' | 'done' | 'off'> = {
  awaiting_payment: 'wait', waiting: 'wait', requested: 'info', accepted: 'info',
  picked_up: 'move', delivered: 'done', expired: 'off', cancelled: 'off',
};
export const statusLabel = (s: OrderStatus) => t(`st.${s}` as Key);
export const sizeLabel = (s: ParcelSize) => t(`size.${s}` as Key);

const fmt = (o: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat(locale(), { ...o, numberingSystem: 'latn' });

export function when(iso: string): string {
  const d = new Date(iso);
  const now = new Date();
  const tomorrow = new Date(now); tomorrow.setDate(now.getDate() + 1);
  const same = (a: Date, b: Date) => a.toDateString() === b.toDateString();
  const tm = time(iso);
  if (same(d, now)) return t('c.today', { t: tm });
  if (same(d, tomorrow)) return t('c.tomorrow', { t: tm });
  return `${fmt({ weekday: 'long', day: 'numeric', month: 'short' }).format(d)} ${tm}`;
}

export const time = (iso: string) => fmt({ hour: 'numeric', minute: '2-digit' }).format(new Date(iso));
export const date = (iso: string, o: Intl.DateTimeFormatOptions = { day: 'numeric', month: 'long' }) => fmt(o).format(new Date(iso));
export const egp = (n: number) => t('c.egp', { n: Math.round(n) });
export const km = (n: number) => t('c.km', { n: Number(n).toFixed(1) });
export const firstName = (s?: string | null) => (s || '').trim().split(/\s+/)[0] || '';

// short, readable place name from a long geocoder string
export function shortLabel(s: string): string {
  return s.split(/[،,]/).map((x) => x.trim()).filter(Boolean).slice(0, 2).join('، ');
}

export function waLink(phone: string, text: string): string {
  const intl = phone.replace(/\D/g, '').replace(/^0/, '20');
  return `https://wa.me/${intl}?text=${encodeURIComponent(text)}`;
}

/** The exact spot in Google Maps: opens the Google Maps app on a phone that has it, otherwise the browser. */
export function mapLink(lat: number, lng: number): string {
  return `https://www.google.com/maps/search/?api=1&query=${lat},${lng}`;
}

/** Google Maps directions from wherever the person is now to this exact spot. */
export function directionsLink(lat: number, lng: number): string {
  return `https://www.google.com/maps/dir/?api=1&destination=${lat},${lng}`;
}

// events are stored with a kind; the text is shown in the reader's language (user-written notes stay as written)
export function eventText(e: OrderEvent, price?: number): string {
  if (e.kind === 'issue' || e.kind === 'cancelled') return e.note ? `${t(`ev.${e.kind}` as Key)}: ${e.note}` : t(`ev.${e.kind}` as Key);
  const key = `ev.${e.kind}` as Key;
  const txt = t(key, { price: price !== undefined ? egp(price) : '' });
  return txt === key ? e.note || e.kind : txt;
}
