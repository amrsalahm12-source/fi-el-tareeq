import { supabase } from './supabase';
import { t, type Key } from '../i18n';
import type {
  Kpis, KpisExtra, AvailableOrder, Candidate, Hero, IssueCategory, IssueStatus, MapData, OrderEvent, ParcelSize, Point, Quote,
  Referrals, Settings, Tracking, TrailPoint, WeekSummary, Activity, AdminReview, MyRating, PayMethod, RatingInput, Review, NamedEvent, Order, OrderDetail, Person, PersonRole, StaffAction,
} from './types';

// Server error codes (raised in SQL) → a message in the person's language (i18n keys e.*)
const CODES = ['NOT_ALLOWED', 'NOT_ADMIN', 'NO_PERMISSION', 'NOT_STUDENT', 'NOT_VERIFIED', 'ROUTE_REQUIRED', 'OFFLINE',
  'ORDER_TAKEN', 'TOO_MANY_ACTIVE', 'BAD_STATE', 'PHOTO_REQUIRED', 'CODE_LOCKED', 'CONTENTS_REQUIRED', 'BAD_PHONE',
  'PICKUP_TOO_SOON', 'PICKUP_TOO_FAR', 'OUTSIDE_AREA', 'TOO_FAR', 'TOO_LATE_TO_CANCEL', 'STUDENT_NOT_APPROVED',
  'BAD_AMOUNT', 'NOT_FOUND', 'WEATHER_PAUSE', 'BAD_CODE', 'SELF_REFERRAL',
  'ALREADY_REFERRED', 'TOO_LATE', 'TOO_MANY', 'BAD_LOCATION', 'BLOCKED', 'REASON_REQUIRED', 'TOO_CLOSE', 'EMAIL_EXISTS', 'BAD_EMAIL'] as const;
export type ErrorCode = (typeof CODES)[number];

/** Which server code is inside an error (longest match first: TOO_FAR vs PICKUP_TOO_FAR). */
export function errorCode(e: unknown): ErrorCode | null {
  const msg = (e as { message?: string })?.message || String(e);
  return [...CODES].sort((x, y) => y.length - x.length).find((k) => msg.includes(k)) ?? null;
}

export function humanError(e: unknown): string {
  const msg = (e as { message?: string })?.message || String(e);
  const code = errorCode(e);
  if (code) return t(`e.${code}` as Key);
  // Chrome: Failed to fetch • Safari/iPhone: Load failed • Firefox: NetworkError
  if (/Failed to fetch|Load failed|NetworkError/i.test(msg)) return t('e.network');
  if (msg.includes('Invalid login')) return t('e.login');
  // GoTrue refuses a sign-in for a banned (blocked) user
  if (/user is banned|banned/i.test(msg)) return t('e.BLOCKED');
  if (msg.includes('already registered') || msg.includes('already been registered')) return t('e.exists');
  if (/email not confirmed|email_not_confirmed/i.test(msg)) return t('e.notConfirmed');
  if (/rate limit/i.test(msg)) return t('e.rateLimit');
  if (/Database error saving new user/i.test(msg)) return t('e.dbSignup');
  return msg;
}

class AppError extends Error { constructor(msg: string, public code: ErrorCode | null) { super(msg); } }
async function rpc<T>(fn: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw new AppError(humanError(error), errorCode(error));
  return data as T;
}
// same values as the defaults in 0001_init.sql / 0003 / 0009 (tiered pricing) / 0010 (features)
const DEFAULT_SETTINGS: Settings = {
  dispatch_mode: 'first', commission_pct: 20, min_price: 25, max_price: 100, base_fee: 20, per_km: 5, road_factor: 1.3,
  band1_km: 5, band2_km: 25, per_km2: 0.5, per_km3: 2.25,
  payout_threshold: 50, max_active_per_student: 2, instapay_handle: 'fitareeq@instapay', require_payment_confirmation: true,
  pilot_days: 14, target_merchants: 5, target_reorders: 3, target_students: 15, target_success: 95,
  max_distance_km: 60, routing_url: 'https://router.project-osrm.org', ops_whatsapp: null, smart_wait_min: 10,
  weather_alert: false, weather_note: null, alert_max_km: 15, alert_surcharge: 10,
  fund_per_order: 1, fund_max_cover: 1000, fund_undeclared_cover: 200,
  referral_bonus: 30, referral_upline_bonus: 10, referral_min_deliveries: 5, referral_max_depth: 0,
  wallet_number: null,
};
let lastHousekeeping = 0;
const one = <T,>(rows: T[] | T | null): T | null => (Array.isArray(rows) ? rows[0] ?? null : rows);

export const api = {
  // maybeSingle: an empty result is not an error (single() answers 406 then); fall back to the defaults
  settings: async (): Promise<Settings> => {
    const { data, error } = await supabase.from('settings').select('*').eq('id', 1).maybeSingle();
    if (error) console.warn('settings:', error.message);
    return { ...DEFAULT_SETTINGS, ...((data as Partial<Settings> | null) ?? {}) };
  },
  quote: async (a: Point, b: Point) =>
    one(await rpc<Quote[]>('quote_price', { p_pickup_lat: a.lat, p_pickup_lng: a.lng, p_dropoff_lat: b.lat, p_dropoff_lng: b.lng })) as Quote,

  createOrder: async (o: NewOrderInput) =>
    one(await rpc<Created[]>('create_order', { ...orderArgs(o), p_payment_method: o.paymentMethod ?? 'instapay' }))!,
  /** ops creates an order for a merchant (orders that arrive on WhatsApp) */
  adminCreateOrder: async (merchantId: string, o: NewOrderInput, paid: boolean) =>
    one(await rpc<Created[]>('admin_create_order', { p_merchant: merchantId, ...orderArgs(o), p_paid: paid }))!,
  orderSecret: async (id: string) =>
    one(await rpc<{ delivery_code: string; tracking_token: string }[]>('get_order_secret', { p_order: id })),
  cancelOrder: (id: string, reason?: string) => rpc<void>('cancel_order', { p_order: id, p_reason: reason ?? null }),
  rateAsSender: (id: string, r: RatingInput) => rpc<void>('rate_order_as_sender', { p_order: id, p_stars: r.stars, p_comment: r.comment || null, p_tags: r.tags }),
  myRating: async (id: string) => one(await rpc<MyRating[]>('my_order_rating', { p_order: id })),
  heroReviews: (orderId: string) => rpc<Review[]>('hero_reviews', { p_order: orderId }),
  reportIssue: (id: string, note: string, category: IssueCategory = 'other') =>
    rpc<number>('report_issue', { p_order: id, p_note: note, p_category: category }),
  hero: async (orderId: string) => one(await rpc<Hero[]>('order_hero', { p_order: orderId })),
  trail: (orderId: string) => rpc<TrailPoint[]>('order_trail', { p_order: orderId }),
  housekeeping: () => rpc<{ expired: number; assigned: number }>('run_housekeeping'),
  /** Expire late orders, refund them, release stuck ones, auto-assign: at most once a minute from any open app (works even without the optional cron job). */
  housekeepingSoon: async () => {
    if (Date.now() - lastHousekeeping < 60000) return;
    lastHousekeeping = Date.now();
    await rpc('run_housekeeping').catch(() => null);
  },
  events: async (orderId: string): Promise<OrderEvent[]> => {
    const { data, error } = await supabase.from('order_events').select('*').eq('order_id', orderId).order('created_at');
    if (error) throw new Error(humanError(error));
    return data as OrderEvent[];
  },

  // student
  setOnline: (on: boolean) => rpc<boolean>('set_online', { p_online: on }),
  available: () => rpc<AvailableOrder[]>('available_orders'),
  accept: (id: string) => rpc<'accepted' | 'requested'>('accept_order', { p_order: id }),
  release: (id: string) => rpc<void>('release_order', { p_order: id, p_reason: null }),
  pickedUp: (id: string, path: string) => rpc<void>('mark_picked_up', { p_order: id, p_photo_path: path }),
  deliver: (id: string, code: string) => rpc<number>('complete_delivery', { p_order: id, p_code: code }),
  balance: () => rpc<number>('my_balance'),
  pushLocation: (lat: number, lng: number, accuracy?: number) =>
    rpc<number>('push_location', { p_lat: lat, p_lng: lng, p_accuracy: accuracy ?? null }),
  setHere: (lat: number, lng: number) => rpc<void>('set_here', { p_lat: lat, p_lng: lng }),
  myWeek: () => rpc<WeekSummary>('my_week'),
  myReferrals: () => rpc<Referrals>('my_referrals'),
  setReferrer: (code: string) => rpc<void>('set_referrer', { p_code: code }),

  // public tracking
  tracking: async (token: string) => one(await rpc<Tracking[]>('get_tracking', { p_token: token })),
  rateByToken: (token: string, r: RatingInput) =>
    rpc<void>('rate_by_token', { p_token: token, p_stars: r.stars, p_comment: r.comment || null, p_tags: r.tags }),
  ratingByToken: async (token: string) => one(await rpc<MyRating[]>('rating_by_token', { p_token: token })),
  heroReviewsByToken: (token: string) => rpc<Review[]>('hero_reviews_by_token', { p_token: token }),
  trackingTrail: (token: string) => rpc<TrailPoint[]>('get_tracking_trail', { p_token: token }),
  reportIssueByToken: (token: string, category: IssueCategory, note: string) =>
    rpc<number>('report_issue_by_token', { p_token: token, p_category: category, p_note: note }),

  // admin
  confirmPayment: (id: string, ref?: string) => rpc<void>('admin_confirm_payment', { p_order: id, p_reference: ref ?? null }),
  assign: (id: string, studentId: string) => rpc<void>('admin_assign', { p_order: id, p_student: studentId }),
  setVerification: (studentId: string, status: 'approved' | 'rejected', reason?: string) =>
    rpc<void>('admin_set_verification', { p_student: studentId, p_status: status, p_reason: reason ?? null }),
  recordPayout: (studentId: string, amount: number, ref: string) =>
    rpc<void>('admin_record_payout', { p_student: studentId, p_amount: amount, p_reference: ref }),
  balances: () => rpc<{ student_id: string; full_name: string; phone: string | null; payout_handle: string | null; payout_method: PayMethod | null; balance: number }[]>('admin_balances'),
  myReviews: () => rpc<Review[]>('my_reviews'),
  adminReviews: (student?: string, maxStars = 5, limit = 100) => rpc<AdminReview[]>('admin_reviews', { p_student: student ?? null, p_max_stars: maxStars, p_limit: limit }),
  hideReview: (id: number, hidden: boolean) => rpc<void>('admin_hide_review', { p_id: id, p_hidden: hidden }),
  createUser: async (role: PersonRole, fullName: string, phone: string, email: string, storeName?: string) =>
    one(await rpc<{ user_id: string; temp_password: string }[]>('admin_create_user', { p_role: role, p_full_name: fullName, p_phone: phone || null, p_email: email, p_store_name: storeName || null }))!,
  resetPassword: (id: string) => rpc<string>('admin_reset_password', { p_user: id }),
  removeUser: (id: string, reason?: string) => rpc<'deleted' | 'archived'>('admin_remove_user', { p_user: id, p_reason: reason ?? null }),
  passwordChanged: () => rpc<void>('password_changed'),
  updateSettings: (patch: Partial<Settings>) => rpc<void>('admin_update_settings', { p: patch }),
  expireOverdue: () => rpc<number>('expire_overdue'),
  kpis: () => rpc<Kpis>('admin_kpis'),
  listStaff: () => rpc<{ id: string; full_name: string; email: string; title: string; perms: string[] }[]>('admin_list_staff'),
  reportLectureLate: (id: string) => rpc<void>('report_lecture_late', { p_order: id }),
  kpisExtra: () => rpc<KpisExtra>('admin_kpis_extra'),
  candidates: (orderId: string) => rpc<Candidate[]>('admin_candidates', { p_order: orderId }),
  setWeather: (on: boolean, note?: string) => rpc<void>('admin_set_weather', { p_on: on, p_note: note ?? null }),
  mapData: (days: number) => rpc<MapData>('admin_map_data', { p_days: days }),
  updateIssue: (id: number, status: IssueStatus, resolution?: string, take = false) =>
    rpc<void>('admin_update_issue', { p_id: id, p_status: status, p_resolution: resolution ?? null, p_take: take }),
  // team dashboard: people, blocking, exports, activity (0012)
  touch: () => rpc<void>('touch_activity'),
  people: async (role: PersonRole, exportAll = false) => ((await rpc<(Person | null)[] | null>('admin_people', { p_role: role, p_export: exportAll })) ?? []).filter(Boolean) as Person[],
  personLog: (id: string) => rpc<StaffAction[]>('admin_person_log', { p_user: id }),
  setBlocked: (id: string, blocked: boolean, reason?: string) => rpc<void>('admin_set_blocked', { p_user: id, p_blocked: blocked, p_reason: reason ?? null }),
  setPilot: (id: string, on: boolean) => rpc<void>('admin_set_pilot', { p_student: id, p_on: on }),
  findOrders: (q: string) => rpc<Order[]>('admin_find_orders', { p_q: q }),
  orderDetail: (id: string) => rpc<OrderDetail>('admin_order_detail', { p_order: id }),
  namedEvents: (q?: string, limit = 80) => rpc<NamedEvent[]>('admin_events', { p_limit: limit, p_q: q || null }),
  ordersExport: (days: number) => rpc<Record<string, unknown>[]>('admin_orders_export', { p_days: days }),
  activity: () => rpc<Activity>('admin_activity'),
  compensateIssue: (id: number, amount: number, note?: string) =>
    rpc<void>('admin_compensate_issue', { p_id: id, p_amount: amount, p_note: note ?? null }),
};

export interface NewOrderInput {
  pickup: Point; dropoff: Point; recipientName: string; recipientPhone: string;
  size: ParcelSize; contents: string; notes: string; pickupAt: Date; paymentRef: string;
  declaredValue?: number;
  paymentMethod?: PayMethod;
}
type Created = { order_id: string; order_no: string; tracking_token: string; price: number };
function orderArgs(o: NewOrderInput) {
  return {
    p_pickup_label: o.pickup.label, p_pickup_lat: o.pickup.lat, p_pickup_lng: o.pickup.lng,
    p_dropoff_label: o.dropoff.label, p_dropoff_lat: o.dropoff.lat, p_dropoff_lng: o.dropoff.lng,
    p_recipient_name: o.recipientName, p_recipient_phone: o.recipientPhone,
    p_size: o.size, p_contents: o.contents, p_notes: o.notes, p_pickup_at: o.pickupAt.toISOString(),
    p_payment_reference: o.paymentRef, p_declared_value: Math.max(0, Math.round(o.declaredValue || 0)),
  };
}

export async function signedUrl(bucket: string, path: string | null, seconds = 600): Promise<string | null> {
  if (!path) return null;
  const { data } = await supabase.storage.from(bucket).createSignedUrl(path, seconds);
  return data?.signedUrl ?? null;
}

// shrink phone photos before upload (≈200-400 KB instead of 4-8 MB)
export async function compressImage(file: File, max = 1280, quality = 0.8): Promise<Blob> {
  const bmp = await createImageBitmap(file).catch(() => null);
  if (!bmp) return file;
  const scale = Math.min(1, max / Math.max(bmp.width, bmp.height));
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(bmp.width * scale);
  canvas.height = Math.round(bmp.height * scale);
  canvas.getContext('2d')!.drawImage(bmp, 0, 0, canvas.width, canvas.height);
  return new Promise((res) => canvas.toBlob((b) => res(b || file), 'image/jpeg', quality));
}

export async function uploadImage(bucket: string, path: string, file: File): Promise<string> {
  const blob = await compressImage(file);
  const { error } = await supabase.storage.from(bucket).upload(path, blob, { upsert: true, contentType: 'image/jpeg' });
  if (error) throw new Error(humanError(error));
  return path;
}
