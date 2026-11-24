export type Role = 'student' | 'merchant' | 'customer' | 'admin';
export type Verification = 'pending' | 'approved' | 'rejected';
export type OrderStatus =
  | 'awaiting_payment' | 'waiting' | 'requested' | 'accepted'
  | 'picked_up' | 'delivered' | 'expired' | 'cancelled';
export type ParcelSize = 'small' | 'medium' | 'large';

export interface Point { lat: number; lng: number; label: string }

export interface Profile {
  id: string; role: Role; full_name: string; phone: string | null; created_at: string;
  blocked?: boolean; blocked_reason?: string | null; last_seen_at?: string | null;
  must_change_password?: boolean; archived?: boolean;
}

export interface StudentProfile {
  id: string; university: string; faculty: string | null; study_year: string | null;
  verification: Verification; rejection_reason: string | null; is_online: boolean;
  route_a_label: string | null; route_a_lat: number | null; route_a_lng: number | null;
  route_b_label: string | null; route_b_lat: number | null; route_b_lng: number | null;
  route_radius_km: number; id_doc_path: string | null; selfie_path: string | null; card_path: string | null;
  payout_handle: string | null; deliveries_count: number; rating_avg: number;
  avatar_path: string | null; route_path: [number, number][] | null; weekly_goal: number;
  ref_code: string | null; referred_by: string | null; referral_rewarded: boolean;
  match_mode: MatchMode; here_lat: number | null; here_lng: number | null; here_at: string | null;
  // "about you" survey (0012) + pilot flag set by the team
  home_area?: string | null; work_pref?: WorkPref | null; free_times?: string[] | null;
  pains?: string | null; needs?: string | null; survey_at?: string | null; pilot?: boolean;
  payout_method?: PayMethod;
  /** 0015: payout_handle = InstaPay, payout_wallet = mobile wallet number; payout_method = which one we send to */
  payout_wallet?: string | null;
}
export type WorkPref = 'route' | 'nearby' | 'both';
/** route = orders along my daily route; nearby = orders picked up near where I am now (GPS) */
export type MatchMode = 'route' | 'nearby';

export interface MerchantProfile {
  id: string; store_name: string | null; store_label: string | null;
  store_lat: number | null; store_lng: number | null;
}

export interface Order {
  id: string; order_no: string; creator_id: string; creator_role: Role; sender_name: string;
  pickup_label: string; pickup_lat: number; pickup_lng: number;
  dropoff_label: string; dropoff_lat: number; dropoff_lng: number;
  recipient_name: string; recipient_phone: string; size: ParcelSize; contents: string; notes: string | null;
  pickup_at: string; distance_km: number; price: number; commission: number; student_net: number;
  status: OrderStatus; student_id: string | null; pickup_photo_path: string | null; cancel_reason: string | null;
  created_at: string; accepted_at: string | null; picked_up_at: string | null; delivered_at: string | null;
  declared_value: number; surcharge: number; created_by_staff: string | null;
}

export interface AvailableOrder {
  id: string; order_no: string; sender_name: string;
  pickup_label: string; pickup_lat: number; pickup_lng: number;
  dropoff_label: string; dropoff_lat: number; dropoff_lng: number;
  size: ParcelSize; contents: string; pickup_at: string; distance_km: number;
  student_net: number; price: number; requested: boolean; away_km: number | null;
}

export interface Settings {
  dispatch_mode: 'first' | 'ops' | 'smart'; commission_pct: number; min_price: number; max_price: number;
  base_fee: number; per_km: number; road_factor: number; payout_threshold: number;
  band1_km: number; band2_km: number; per_km2: number; per_km3: number;
  max_active_per_student: number; instapay_handle: string; require_payment_confirmation: boolean;
  pilot_start?: string; pilot_days?: number; target_merchants?: number; target_reorders?: number;
  target_students?: number; target_success?: number;
  max_distance_km: number; routing_url: string; ops_whatsapp: string | null; smart_wait_min: number;
  weather_alert: boolean; weather_note: string | null; alert_max_km: number; alert_surcharge: number;
  fund_per_order: number; fund_max_cover: number; fund_undeclared_cover: number;
  referral_bonus: number; referral_upline_bonus: number; referral_min_deliveries: number; referral_max_depth: number;
  wallet_number: string | null;
}

export interface Kpis {
  pilot: { start: string; days: number; day: number; target_merchants: number; target_reorders: number; target_students: number; target_success: number };
  merchants_total: number; merchants_active: number; merchants_reordered: number;
  customers_total: number; customers_repeat: number;
  students_registered: number; students_approved: number; students_pending: number; students_online: number; students_active: number;
  orders_total: number; orders_merchant: number; orders_customer: number;
  awaiting_payment: number; waiting: number; in_progress: number; delivered: number; expired: number; cancelled: number;
  failed_after_accept: number; accepted_ever: number; median_accept_min: number | null;
  on_time_pickups: number; pickups: number; avg_delivery_min: number | null;
  gmv: number; revenue: number; student_earnings: number; avg_net: number | null; avg_price: number | null;
  avg_rating: number | null; ratings_count: number; code_failures: number; released: number; issues: number; lecture_late: number;
  daily: { d: string; created: number; delivered: number }[];
}

export interface Quote { distance_km: number; price: number; commission: number; student_net: number }

export interface OrderEvent { id: number; order_id: string; actor_id: string | null; kind: string; note: string | null; created_at: string }

export interface Tracking {
  order_no: string; status: OrderStatus; sender_name: string;
  pickup_label: string; pickup_lat: number; pickup_lng: number;
  dropoff_label: string; dropoff_lat: number; dropoff_lng: number;
  recipient_name: string; pickup_at: string; created_at: string; accepted_at: string | null;
  picked_up_at: string | null; delivered_at: string | null; student_first_name: string | null;
  student_faculty: string | null; student_deliveries: number | null;
  delivery_code: string | null; rated: boolean;
  hero_lat: number | null; hero_lng: number | null; hero_seen_at: string | null; open_issue: boolean;
}

export interface Hero {
  student_id: string; full_name: string; phone: string | null; university: string | null; faculty: string | null;
  study_year: string | null; avatar_path: string | null; deliveries_count: number; rating_avg: number; verified: boolean;
}
export interface TrailPoint { lat: number; lng: number; created_at: string }

export interface WeekSummary {
  week_start: string; goal: number; earned: number; deliveries: number; rating: number | null;
  last_earned: number; last_deliveries: number; last_rating: number | null; total_deliveries: number;
}
export interface Referrals {
  code: string; referred_by: string | null; can_set: boolean; direct: number; direct_done: number;
  network: number; network_done: number; earned: number; bonus: number; upline: number; min: number;
  max_depth: number; my_progress: number; my_rewarded: boolean;
}

export type IssueCategory = 'late' | 'damaged' | 'lost' | 'behavior' | 'payment' | 'refused' | 'absent' | 'other';
export type IssueStatus = 'open' | 'in_progress' | 'resolved' | 'rejected';
export interface Issue {
  id: number; order_id: string; opened_by: string | null; opener: 'student' | 'sender' | 'recipient' | 'staff';
  category: IssueCategory; note: string | null; status: IssueStatus; assignee: string | null; resolution: string | null;
  compensation: number; created_at: string; updated_at: string; due_at: string; resolved_at: string | null;
}

export interface Candidate {
  student_id: string; full_name: string; score: number; fit_km: number | null; requested: boolean;
  online: boolean; rating: number; deliveries: number; active: number;
}

export interface MapStudent {
  id: string; name: string; online: boolean; radius: number; mode: MatchMode; a: [number, number] | null; b: [number, number] | null;
  a_label: string | null; b_label: string | null; path: [number, number][] | null; active: number;
  here: [number, number, string] | null;
}
export interface MapOrder {
  id: string; no: string; status: OrderStatus; price: number; created_at: string; pickup_at: string;
  pickup: [number, number]; dropoff: [number, number]; pickup_label: string; dropoff_label: string;
  fit_all: number; fit_online: number; hero: [number, number, string] | null;
}
export interface MapData { students: MapStudent[]; orders: MapOrder[] }

export interface KpisExtra {
  fund_balance: number; fund_claims: number; referral_paid: number; referred_students: number; referral_done: number;
  issues_open: number; issues_overdue: number; nearby_students: number;
  weather_alert: boolean; staff_orders: number;
}

export interface SavedRecipient { id: number; name: string; phone: string; label: string | null; lat: number | null; lng: number | null; uses: number; last_used_at: string }
export interface SavedPlace { id: number; label: string; lat: number; lng: number; uses: number; last_used_at: string }

/* ---------- team dashboard (0012) ---------- */
export type PersonRole = 'student' | 'merchant' | 'customer';
export interface Person {
  id: string; role: PersonRole; full_name: string; phone: string | null; email: string | null;
  created_at: string; last_seen_at: string | null;
  blocked: boolean; blocked_reason: string | null; blocked_at: string | null; blocked_by_name: string | null; archived?: boolean;
  payout_method?: PayMethod; payout_wallet?: string | null;
  active_days_30: number; minutes_30: number; opens_30: number; issues: number;
  // student
  university?: string; faculty?: string | null; study_year?: string | null; verification?: Verification;
  rejection_reason?: string | null; is_online?: boolean; match_mode?: MatchMode; route_a?: string | null; route_b?: string | null;
  radius_km?: number; home_area?: string | null; work_pref?: WorkPref | null; free_times?: string[] | null;
  pains?: string | null; needs?: string | null; survey_at?: string | null; pilot?: boolean;
  deliveries?: number; rating?: number; payout_handle?: string | null; balance?: number; earned_total?: number;
  bonus_total?: number; ref_code?: string | null; referred_by?: string | null; invited?: number; releases_30?: number;
  avatar_path?: string | null; id_doc_path?: string | null; selfie_path?: string | null; card_path?: string | null;
  // merchant
  store_name?: string | null; store_label?: string | null; store_lat?: number | null; store_lng?: number | null;
  // merchant + customer
  orders_total?: number; orders_delivered?: number; orders_cancelled?: number; spend_total?: number;
  last_order_at?: string | null; saved_recipients?: number;
}
export interface StaffAction { created_at: string; staff_name: string | null; action: string; note: string | null }
export type ActorRole = 'staff' | 'student' | 'sender' | 'recipient' | 'system' | Role;
export interface NamedEvent {
  id: number; order_id: string; order_no: string; kind: string; note: string | null; created_at: string;
  actor: string | null; actor_role: ActorRole; actor_title: string | null;
}
export interface OrderDetail {
  order: Order;
  sender: { id: string; name: string; phone: string | null; email: string | null; role: Role; blocked: boolean;
    store: string | null; store_label: string | null; orders_total: number } | null;
  student: { id: string; name: string; phone: string | null; email: string | null; blocked: boolean; faculty: string | null;
    study_year: string | null; rating: number; deliveries: number; avatar_path: string | null; home_area: string | null } | null;
  payment: { amount: number; method: string; reference: string | null; status: string; confirmed_at: string | null; confirmed_by: string | null } | null;
  staff_created_by: string | null; tracking_token: string | null; delivery_code: string | null;
  events: { at: string; kind: string; note: string | null; actor: string | null; actor_role: ActorRole; actor_title: string | null }[];
  issues: Issue[];
  ratings: { id: number; by: string; stars: number; comment: string | null; tags: string[] | null; hidden: boolean }[];
}
export interface RoleActivity { total: number; blocked: number; today: number; d7: number; d30: number; avg_min: number | null; avg_days: number | null }
export interface Activity {
  roles: Partial<Record<PersonRole, RoleActivity>>;
  daily: { d: string; student: number; merchant: number; customer: number }[];
}

/* ---------- payments + ratings + accounts (0014) ---------- */
export type PayMethod = 'instapay' | 'wallet';
/** Where a hero's money actually goes: the method they picked if it is filled, otherwise whichever one is filled. */
export function payoutTarget(x: { payout_handle?: string | null; payout_wallet?: string | null; payout_method?: PayMethod | null } | null | undefined): { m: PayMethod; v: string } | null {
  if (!x) return null;
  const i = x.payout_handle?.trim(), w = x.payout_wallet?.trim();
  if (x.payout_method === 'wallet' && w) return { m: 'wallet', v: w };
  if (i) return { m: 'instapay', v: i };
  if (w) return { m: 'wallet', v: w };
  return null;
}
export const RATING_TAGS = { good: ['on_time', 'polite', 'careful', 'quick_reply'], bad: ['late', 'rude', 'damaged', 'no_reply'] } as const;
export interface RatingInput { stars: number; comment?: string; tags: string[] }
export interface MyRating { stars: number; comment: string | null; tags: string[] | null; editable: boolean }
export interface Review { stars: number; tags: string[] | null; comment: string | null; created_at: string }
export interface AdminReview {
  id: number; order_id: string; order_no: string; rater_kind: 'sender' | 'recipient'; rater_name: string | null; rater_phone: string | null;
  student_id: string; student_name: string | null; stars: number; tags: string[] | null; comment: string | null; hidden: boolean;
  hidden_by: string | null; created_at: string; updated_at: string | null;
}
