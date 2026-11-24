-- =====================================================================
--  في الطريق — قاعدة البيانات كاملة في ملف واحد
--  للاستخدام على مشروع Supabase جديد أو فاضي:
--    Supabase → SQL Editor → New query → الصق الملف كله → Run
--  الملف ده = 0001 + 0003 + 0004 + 0005 + 0006 + 0007 + 0008 + 0009 + 0010 + 0011 + 0012 + 0013 + 0014 بالترتيب.
--  آمن لو اتشغّل أكتر من مرة (مش بيمسح بيانات موجودة).
-- =====================================================================


-- #####################################################################
-- ##  0001_init.sql
-- #####################################################################

-- =====================================================================
--  في الطريق  |  Fi El Tareeq  —  Database schema v1 (MVP)
--  Run this whole file once in Supabase → SQL Editor → New query → Run.
--  Safe design rules:
--    * Clients never write to tables directly. Every state change goes
--      through a SECURITY DEFINER function that checks role + state.
--    * Row Level Security is ON for every table.
--    * The delivery code lives in a separate table students cannot read.
-- =====================================================================

-- ---------- enums ----------------------------------------------------
do $$ begin
  create type public.user_role as enum ('student','merchant','customer','admin');
exception when duplicate_object then null; end $$;
do $$ begin
  create type public.verification_status as enum ('pending','approved','rejected');
exception when duplicate_object then null; end $$;
do $$ begin
  create type public.order_status as enum
    ('awaiting_payment','waiting','requested','accepted','picked_up','delivered','expired','cancelled');
exception when duplicate_object then null; end $$;
do $$ begin
  create type public.payment_status as enum ('pending','held','released','refunded');
exception when duplicate_object then null; end $$;
do $$ begin
  create type public.parcel_size as enum ('small','medium','large');
exception when duplicate_object then null; end $$;

-- ---------- settings (single row) -----------------------------------
create table if not exists public.settings (
  id               int primary key default 1 check (id = 1),
  dispatch_mode    text    not null default 'first' check (dispatch_mode in ('first','ops')),
  commission_pct   numeric not null default 15 check (commission_pct between 0 and 50),
  min_price        int     not null default 25,
  max_price        int     not null default 100,
  base_fee         numeric not null default 15,
  per_km           numeric not null default 6,
  road_factor      numeric not null default 1.3,   -- straight line × factor ≈ street distance
  payout_threshold int     not null default 50,
  max_active_per_student int not null default 2,
  instapay_handle  text    not null default 'fitareeq@instapay',
  require_payment_confirmation boolean not null default true,
  updated_at       timestamptz not null default now()
);
insert into public.settings (id) values (1) on conflict (id) do nothing;

-- ---------- people ---------------------------------------------------
create table if not exists public.profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  role       public.user_role not null,
  full_name  text not null,
  phone      text,
  created_at timestamptz not null default now()
);

create table if not exists public.student_profiles (
  id                uuid primary key references public.profiles(id) on delete cascade,
  university        text not null default 'جامعة الإسكندرية',
  faculty           text,
  study_year        text,
  verification      public.verification_status not null default 'pending',
  rejection_reason  text,
  is_online         boolean not null default false,
  route_a_label     text, route_a_lat double precision, route_a_lng double precision,
  route_b_label     text, route_b_lat double precision, route_b_lng double precision,
  route_radius_km   numeric not null default 1.5 check (route_radius_km between 0.3 and 5),
  id_doc_path       text,
  selfie_path       text,
  card_path         text,
  payout_handle     text,          -- InstaPay handle or wallet number
  deliveries_count  int not null default 0,
  rating_avg        numeric not null default 5,
  updated_at        timestamptz not null default now()
);

create table if not exists public.merchant_profiles (
  id            uuid primary key references public.profiles(id) on delete cascade,
  store_name    text,
  store_label   text,
  store_lat     double precision,
  store_lng     double precision,
  updated_at    timestamptz not null default now()
);

-- ---------- orders ---------------------------------------------------
create sequence if not exists public.order_no_seq start 10001;

create table if not exists public.orders (
  id               uuid primary key default gen_random_uuid(),
  order_no         text unique not null default ('FT-' || nextval('public.order_no_seq')),
  creator_id       uuid not null references public.profiles(id),
  creator_role     public.user_role not null,
  sender_name      text not null,
  pickup_label     text not null,
  pickup_lat       double precision not null,
  pickup_lng       double precision not null,
  dropoff_label    text not null,
  dropoff_lat      double precision not null,
  dropoff_lng      double precision not null,
  recipient_name   text not null,
  recipient_phone  text not null,
  size             public.parcel_size not null default 'small',
  contents         text not null,
  notes            text,
  pickup_at        timestamptz not null,
  distance_km      numeric not null,
  price            int not null,
  commission       int not null,
  student_net      int not null,
  status           public.order_status not null default 'awaiting_payment',
  student_id       uuid references public.profiles(id),
  pickup_photo_path text,
  cancel_reason    text,
  created_at       timestamptz not null default now(),
  accepted_at      timestamptz,
  picked_up_at     timestamptz,
  delivered_at     timestamptz,
  closed_at        timestamptz
);
create index if not exists orders_status_idx   on public.orders(status, pickup_at);
create index if not exists orders_creator_idx  on public.orders(creator_id, created_at desc);
create index if not exists orders_student_idx  on public.orders(student_id, status);

-- secrets that the student must never read
create table if not exists public.order_secrets (
  order_id        uuid primary key references public.orders(id) on delete cascade,
  delivery_code   text not null,
  tracking_token  text not null unique,
  failed_attempts int  not null default 0
);

-- append-only audit trail (every state change)
create table if not exists public.order_events (
  id         bigserial primary key,
  order_id   uuid not null references public.orders(id) on delete cascade,
  actor_id   uuid references public.profiles(id),
  kind       text not null,
  note       text,
  created_at timestamptz not null default now()
);
create index if not exists order_events_order_idx on public.order_events(order_id, created_at);
create index if not exists order_events_time_idx  on public.order_events(created_at desc);

-- used only when settings.dispatch_mode = 'ops'
create table if not exists public.order_requests (
  order_id   uuid references public.orders(id) on delete cascade,
  student_id uuid references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (order_id, student_id)
);

-- ---------- money ----------------------------------------------------
create table if not exists public.payments (
  id           uuid primary key default gen_random_uuid(),
  order_id     uuid not null unique references public.orders(id) on delete cascade,
  amount       int not null,
  method       text not null default 'instapay',
  reference    text,
  status       public.payment_status not null default 'pending',
  confirmed_by uuid references public.profiles(id),
  confirmed_at timestamptz,
  created_at   timestamptz not null default now()
);

create table if not exists public.ledger (
  id         bigserial primary key,
  student_id uuid not null references public.profiles(id) on delete cascade,
  order_id   uuid references public.orders(id),
  amount     int not null,                 -- + earning, − payout
  kind       text not null check (kind in ('earning','payout','adjustment')),
  note       text,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);
create index if not exists ledger_student_idx on public.ledger(student_id, created_at desc);

create table if not exists public.ratings (
  id         bigserial primary key,
  order_id   uuid not null references public.orders(id) on delete cascade,
  rater_kind text not null check (rater_kind in ('sender','recipient','student')),
  ratee_id   uuid references public.profiles(id),
  stars      int  not null check (stars between 1 and 5),
  comment    text,
  created_at timestamptz not null default now(),
  unique (order_id, rater_kind)
);

-- =====================================================================
--  helpers
-- =====================================================================
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin');
$$;

create or replace function public.my_role() returns public.user_role
language sql stable security definer set search_path = public as $$
  select role from public.profiles where id = auth.uid();
$$;

-- great-circle distance in km
create or replace function public.haversine_km(lat1 double precision, lng1 double precision,
                                               lat2 double precision, lng2 double precision)
returns double precision language sql immutable as $$
  select 2 * 6371 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2) +
    cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)));
$$;

-- distance (km) from point P to segment A-B, local flat projection (fine for city scale)
create or replace function public.point_segment_km(plat double precision, plng double precision,
  alat double precision, alng double precision, blat double precision, blng double precision)
returns double precision language plpgsql immutable as $$
declare
  kx double precision := 111.32 * cos(radians(alat));
  ky double precision := 110.57;
  qx double precision := (plng - alng) * kx;  qy double precision := (plat - alat) * ky;
  vx double precision := (blng - alng) * kx;  vy double precision := (blat - alat) * ky;
  len2 double precision := vx*vx + vy*vy;
  t double precision;
begin
  if len2 = 0 then return sqrt(qx*qx + qy*qy); end if;
  t := greatest(0, least(1, (qx*vx + qy*vy) / len2));
  return sqrt(power(qx - t*vx, 2) + power(qy - t*vy, 2));
end $$;

-- price quote (server is the only source of truth for money)
create or replace function public.quote_price(p_pickup_lat double precision, p_pickup_lng double precision,
                                              p_dropoff_lat double precision, p_dropoff_lng double precision)
returns table (distance_km numeric, price int, commission int, student_net int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare s public.settings; d numeric; p int; c int;
begin
  select * into s from public.settings where id = 1;
  d := round((public.haversine_km(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng) * s.road_factor)::numeric, 1);
  d := greatest(d, 0.5);
  p := (round((s.base_fee + s.per_km * d) / 5) * 5)::int;
  p := least(s.max_price, greatest(s.min_price, p));
  c := round(p * s.commission_pct / 100)::int;
  return query select d, p, c, p - c;
end $$;

create or replace function public.log_event(p_order uuid, p_kind text, p_note text default null)
returns void language sql security definer set search_path = public as $$
  insert into public.order_events(order_id, actor_id, kind, note) values (p_order, auth.uid(), p_kind, p_note);
$$;

-- =====================================================================
--  sign-up: create profile rows from auth metadata
-- =====================================================================
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare r public.user_role;
begin
  r := case coalesce(new.raw_user_meta_data->>'role','customer')
         when 'student' then 'student'::public.user_role
         when 'merchant' then 'merchant'::public.user_role
         else 'customer'::public.user_role end;          -- admin is never self-assigned
  insert into public.profiles(id, role, full_name, phone)
  values (new.id, r, coalesce(nullif(new.raw_user_meta_data->>'full_name',''), 'مستخدم'),
          new.raw_user_meta_data->>'phone');
  if r = 'student' then
    insert into public.student_profiles(id, faculty, study_year)
    values (new.id, new.raw_user_meta_data->>'faculty', new.raw_user_meta_data->>'study_year');
  elsif r = 'merchant' then
    insert into public.merchant_profiles(id, store_name) values (new.id, new.raw_user_meta_data->>'store_name');
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- =====================================================================
--  sender actions (merchant + customer)
-- =====================================================================
create or replace function public.create_order(
  p_pickup_label text, p_pickup_lat double precision, p_pickup_lng double precision,
  p_dropoff_label text, p_dropoff_lat double precision, p_dropoff_lng double precision,
  p_recipient_name text, p_recipient_phone text,
  p_size public.parcel_size, p_contents text, p_notes text,
  p_pickup_at timestamptz, p_payment_reference text)
returns table (order_id uuid, order_no text, tracking_token text, price int)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare
  me public.profiles; s public.settings; q record; o public.orders; tok text; sender text;
begin
  select * into me from public.profiles where id = auth.uid();
  if me.id is null or me.role not in ('merchant','customer') then raise exception 'NOT_ALLOWED'; end if;
  if coalesce(trim(p_contents),'') = '' then raise exception 'CONTENTS_REQUIRED'; end if;
  if coalesce(trim(p_recipient_phone),'') !~ '^01[0-9]{9}$' then raise exception 'BAD_PHONE'; end if;
  if p_pickup_at < now() + interval '15 minutes' then raise exception 'PICKUP_TOO_SOON'; end if;
  if p_pickup_at > now() + interval '7 days' then raise exception 'PICKUP_TOO_FAR'; end if;
  select * into s from public.settings where id = 1;
  select * into q from public.quote_price(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  if q.distance_km > 40 then raise exception 'TOO_FAR'; end if;

  sender := me.full_name;
  if me.role = 'merchant' then
    select coalesce(store_name, me.full_name) into sender from public.merchant_profiles where id = me.id;
  end if;

  insert into public.orders(creator_id, creator_role, sender_name,
      pickup_label, pickup_lat, pickup_lng, dropoff_label, dropoff_lat, dropoff_lng,
      recipient_name, recipient_phone, size, contents, notes, pickup_at,
      distance_km, price, commission, student_net, status)
  values (me.id, me.role, sender,
      p_pickup_label, p_pickup_lat, p_pickup_lng, p_dropoff_label, p_dropoff_lat, p_dropoff_lng,
      trim(p_recipient_name), trim(p_recipient_phone), p_size, trim(p_contents), nullif(trim(p_notes),''), p_pickup_at,
      q.distance_km, q.price, q.commission, q.student_net,
      case when s.require_payment_confirmation then 'awaiting_payment'::public.order_status else 'waiting'::public.order_status end)
  returning * into o;

  tok := replace(gen_random_uuid()::text, '-', '');
  insert into public.order_secrets(order_id, delivery_code, tracking_token)
  values (o.id, lpad((floor(random() * 10000))::int::text, 4, '0'), tok);

  insert into public.payments(order_id, amount, reference, status)
  values (o.id, o.price, nullif(trim(p_payment_reference),''),
          case when s.require_payment_confirmation then 'pending'::public.payment_status else 'held'::public.payment_status end);

  perform public.log_event(o.id, 'created', 'اتعمل الطلب بسعر ' || o.price || ' ج');
  return query select o.id, o.order_no, tok, o.price;
end $$;

-- sender (or admin) can see the code + tracking link of their own order
create or replace function public.get_order_secret(p_order uuid)
returns table (delivery_code text, tracking_token text)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not (public.is_admin() or exists (select 1 from public.orders where id = p_order and creator_id = auth.uid())) then
    raise exception 'NOT_ALLOWED';
  end if;
  return query select s.delivery_code, s.tracking_token from public.order_secrets s where s.order_id = p_order;
end $$;

create or replace function public.cancel_order(p_order uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  if public.is_admin() then
    if o.status in ('delivered','cancelled','expired') then raise exception 'BAD_STATE'; end if;
  elsif o.creator_id = auth.uid() then
    if o.status not in ('awaiting_payment','waiting','requested') then raise exception 'TOO_LATE_TO_CANCEL'; end if;
  else raise exception 'NOT_ALLOWED'; end if;
  update public.orders set status = 'cancelled', cancel_reason = p_reason, closed_at = now() where id = o.id;
  update public.payments set status = 'refunded' where order_id = o.id and status in ('held','pending');
  delete from public.order_requests where order_id = o.id;
  perform public.log_event(o.id, 'cancelled', p_reason);
end $$;

create or replace function public.rate_order_as_sender(p_order uuid, p_stars int, p_comment text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order and creator_id = auth.uid();
  if o.id is null or o.status <> 'delivered' then raise exception 'NOT_ALLOWED'; end if;
  insert into public.ratings(order_id, rater_kind, ratee_id, stars, comment)
  values (o.id, 'sender', o.student_id, p_stars, p_comment) on conflict (order_id, rater_kind) do nothing;
  perform public.refresh_student_rating(o.student_id);
end $$;

-- =====================================================================
--  student actions
-- =====================================================================
create or replace function public.assert_approved_student() returns public.student_profiles
language plpgsql stable security definer set search_path = public as $$
declare sp public.student_profiles;
begin
  select * into sp from public.student_profiles where id = auth.uid();
  if sp.id is null then raise exception 'NOT_STUDENT'; end if;
  if sp.verification <> 'approved' then raise exception 'NOT_VERIFIED'; end if;
  return sp;
end $$;

create or replace function public.set_online(p_online boolean)
returns boolean language plpgsql security definer set search_path = public as $$
declare sp public.student_profiles;
begin
  sp := public.assert_approved_student();
  if p_online and (sp.route_a_lat is null or sp.route_b_lat is null) then raise exception 'ROUTE_REQUIRED'; end if;
  update public.student_profiles set is_online = p_online, updated_at = now() where id = sp.id;
  return p_online;
end $$;

-- orders that fit the student's daily route (both ends near the route)
drop function if exists public.available_orders();   -- 0011 adds a column: re-running must not fail
create or replace function public.available_orders()
returns table (id uuid, order_no text, sender_name text, pickup_label text, pickup_lat double precision, pickup_lng double precision,
               dropoff_label text, dropoff_lat double precision, dropoff_lng double precision,
               size public.parcel_size, contents text, pickup_at timestamptz, distance_km numeric,
               student_net int, price int, requested boolean)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare sp public.student_profiles; s public.settings;
begin
  sp := public.assert_approved_student();
  select * into s from public.settings where id = 1;
  if not sp.is_online or sp.route_a_lat is null then return; end if;
  return query
    select o.id, o.order_no, o.sender_name, o.pickup_label, o.pickup_lat, o.pickup_lng,
           o.dropoff_label, o.dropoff_lat, o.dropoff_lng, o.size, o.contents, o.pickup_at, o.distance_km,
           o.student_net, o.price,
           exists (select 1 from public.order_requests r where r.order_id = o.id and r.student_id = sp.id)
    from public.orders o
    where o.status in ('waiting','requested')
      and o.pickup_at > now()
      and public.point_segment_km(o.pickup_lat, o.pickup_lng, sp.route_a_lat, sp.route_a_lng, sp.route_b_lat, sp.route_b_lng) <= sp.route_radius_km
      and public.point_segment_km(o.dropoff_lat, o.dropoff_lng, sp.route_a_lat, sp.route_a_lng, sp.route_b_lat, sp.route_b_lng) <= sp.route_radius_km
    order by o.pickup_at;
end $$;

create or replace function public.accept_order(p_order uuid)
returns text language plpgsql security definer set search_path = public as $$
declare sp public.student_profiles; s public.settings; o public.orders; active int;
begin
  sp := public.assert_approved_student();
  if not sp.is_online then raise exception 'OFFLINE'; end if;
  select * into s from public.settings where id = 1;
  select count(*) into active from public.orders where student_id = sp.id and status in ('accepted','picked_up');
  if active >= s.max_active_per_student then raise exception 'TOO_MANY_ACTIVE'; end if;

  select * into o from public.orders where id = p_order for update;
  if o.id is null or o.status not in ('waiting','requested') or o.pickup_at <= now() then raise exception 'ORDER_TAKEN'; end if;

  if s.dispatch_mode = 'ops' then
    insert into public.order_requests(order_id, student_id) values (o.id, sp.id) on conflict do nothing;
    update public.orders set status = 'requested' where id = o.id and status = 'waiting';
    perform public.log_event(o.id, 'requested', 'طالب طلب الطلب ومستني توزيع الفريق');
    return 'requested';
  end if;

  update public.orders set status = 'accepted', student_id = sp.id, accepted_at = now() where id = o.id;
  perform public.log_event(o.id, 'accepted', 'طالب قبل الطلب');
  return 'accepted';
end $$;

-- student gives the order back before pickup (it returns to the pool)
create or replace function public.release_order(p_order uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order and student_id = auth.uid() for update;
  if o.id is null or o.status <> 'accepted' then raise exception 'BAD_STATE'; end if;
  update public.orders set status = 'waiting', student_id = null, accepted_at = null where id = o.id;
  perform public.log_event(o.id, 'released', coalesce(p_reason, 'الطالب اعتذر عن الطلب قبل الاستلام'));
end $$;

create or replace function public.mark_picked_up(p_order uuid, p_photo_path text)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order and student_id = auth.uid() for update;
  if o.id is null or o.status <> 'accepted' then raise exception 'BAD_STATE'; end if;
  if coalesce(p_photo_path,'') = '' then raise exception 'PHOTO_REQUIRED'; end if;
  update public.orders set status = 'picked_up', picked_up_at = now(), pickup_photo_path = p_photo_path where id = o.id;
  perform public.log_event(o.id, 'picked_up', 'الطالب استلم الطرد مقفول واتصوّر');
end $$;

create or replace function public.complete_delivery(p_order uuid, p_code text)
returns int language plpgsql security definer set search_path = public as $$
declare o public.orders; sec public.order_secrets;
begin
  select * into o from public.orders where id = p_order and student_id = auth.uid() for update;
  if o.id is null or o.status <> 'picked_up' then raise exception 'BAD_STATE'; end if;
  select * into sec from public.order_secrets where order_id = o.id for update;
  if sec.failed_attempts >= 5 then raise exception 'CODE_LOCKED'; end if;
  if trim(p_code) <> sec.delivery_code then
    update public.order_secrets set failed_attempts = failed_attempts + 1 where order_id = o.id;
    perform public.log_event(o.id, 'code_failed', 'كود غلط');
    return -1;
  end if;
  update public.orders set status = 'delivered', delivered_at = now(), closed_at = now() where id = o.id;
  update public.payments set status = 'released' where order_id = o.id;
  insert into public.ledger(student_id, order_id, amount, kind, note)
  values (o.student_id, o.id, o.student_net, 'earning', o.order_no);
  update public.student_profiles set deliveries_count = deliveries_count + 1 where id = o.student_id;
  perform public.log_event(o.id, 'delivered', 'اتسلّم بالكود');
  return o.student_net;
end $$;

create or replace function public.report_issue(p_order uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.orders where id = p_order
                 and (student_id = auth.uid() or creator_id = auth.uid() or public.is_admin())) then
    raise exception 'NOT_ALLOWED';
  end if;
  perform public.log_event(p_order, 'issue', left(p_note, 500));
end $$;

create or replace function public.my_balance()
returns int language sql stable security definer set search_path = public as $$
  select coalesce(sum(amount), 0)::int from public.ledger where student_id = auth.uid();
$$;

-- =====================================================================
--  public tracking (recipient opens a link, no account)
-- =====================================================================
drop function if exists public.get_tracking(text);   -- 0010 adds columns: re-running this file must not fail
create or replace function public.get_tracking(p_token text)
returns table (order_no text, status public.order_status, sender_name text,
               pickup_label text, pickup_lat double precision, pickup_lng double precision,
               dropoff_label text, dropoff_lat double precision, dropoff_lng double precision,
               recipient_name text, pickup_at timestamptz, created_at timestamptz, accepted_at timestamptz,
               picked_up_at timestamptz, delivered_at timestamptz, student_first_name text,
               delivery_code text, rated boolean)
language sql stable security definer set search_path = public as $$
  select o.order_no, o.status, o.sender_name, o.pickup_label, o.pickup_lat, o.pickup_lng,
         o.dropoff_label, o.dropoff_lat, o.dropoff_lng, o.recipient_name, o.pickup_at, o.created_at,
         o.accepted_at, o.picked_up_at, o.delivered_at,
         split_part(p.full_name, ' ', 1),
         case when o.status in ('delivered','cancelled','expired') then null else s.delivery_code end,
         exists (select 1 from public.ratings r where r.order_id = o.id and r.rater_kind = 'recipient')
  from public.order_secrets s
  join public.orders o on o.id = s.order_id
  left join public.profiles p on p.id = o.student_id
  where s.tracking_token = p_token and length(p_token) >= 24;
$$;

create or replace function public.refresh_student_rating(p_student uuid)
returns void language sql security definer set search_path = public as $$
  update public.student_profiles
     set rating_avg = coalesce((select round(avg(stars)::numeric, 2) from public.ratings where ratee_id = p_student), 5)
   where id = p_student;
$$;

create or replace function public.rate_by_token(p_token text, p_stars int, p_comment text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select o2.* into o from public.orders o2 join public.order_secrets s on s.order_id = o2.id
   where s.tracking_token = p_token and length(p_token) >= 24;
  if o.id is null or o.status <> 'delivered' then raise exception 'NOT_ALLOWED'; end if;
  if p_stars not between 1 and 5 then raise exception 'BAD_STARS'; end if;
  insert into public.ratings(order_id, rater_kind, ratee_id, stars, comment)
  values (o.id, 'recipient', o.student_id, p_stars, left(p_comment, 300))
  on conflict (order_id, rater_kind) do nothing;
  perform public.refresh_student_rating(o.student_id);
end $$;

-- =====================================================================
--  ops team (admin)
-- =====================================================================
create or replace function public.assert_admin() returns void
language plpgsql stable security definer set search_path = public as $$
begin if not public.is_admin() then raise exception 'NOT_ADMIN'; end if; end $$;

create or replace function public.admin_confirm_payment(p_order uuid, p_reference text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  update public.payments set status = 'held', confirmed_by = auth.uid(), confirmed_at = now(),
         reference = coalesce(nullif(trim(p_reference),''), reference)
   where order_id = p_order and status = 'pending';
  update public.orders set status = 'waiting' where id = p_order and status = 'awaiting_payment';
  perform public.log_event(p_order, 'payment_confirmed', 'الفريق أكد الدفع والفلوس محجوزة');
end $$;

create or replace function public.admin_assign(p_order uuid, p_student uuid)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  perform public.assert_admin();
  if not exists (select 1 from public.student_profiles where id = p_student and verification = 'approved') then
    raise exception 'STUDENT_NOT_APPROVED'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.status not in ('waiting','requested') then raise exception 'BAD_STATE'; end if;
  update public.orders set status = 'accepted', student_id = p_student, accepted_at = now() where id = o.id;
  delete from public.order_requests where order_id = o.id;
  perform public.log_event(o.id, 'assigned', 'الفريق وزّع الطلب');
end $$;

create or replace function public.admin_set_verification(p_student uuid, p_status public.verification_status, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  update public.student_profiles
     set verification = p_status, rejection_reason = case when p_status = 'rejected' then p_reason end,
         is_online = case when p_status = 'approved' then is_online else false end, updated_at = now()
   where id = p_student;
end $$;

create or replace function public.admin_record_payout(p_student uuid, p_amount int, p_reference text)
returns void language plpgsql security definer set search_path = public as $$
declare bal int;
begin
  perform public.assert_admin();
  select coalesce(sum(amount),0) into bal from public.ledger where student_id = p_student;
  if p_amount <= 0 or p_amount > bal then raise exception 'BAD_AMOUNT'; end if;
  insert into public.ledger(student_id, amount, kind, note, created_by)
  values (p_student, -p_amount, 'payout', coalesce(p_reference, 'InstaPay'), auth.uid());
end $$;

create or replace function public.admin_update_settings(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_admin();
  update public.settings set
    dispatch_mode    = coalesce(p->>'dispatch_mode', dispatch_mode),
    commission_pct   = coalesce((p->>'commission_pct')::numeric, commission_pct),
    min_price        = coalesce((p->>'min_price')::int, min_price),
    max_price        = coalesce((p->>'max_price')::int, max_price),
    base_fee         = coalesce((p->>'base_fee')::numeric, base_fee),
    per_km           = coalesce((p->>'per_km')::numeric, per_km),
    payout_threshold = coalesce((p->>'payout_threshold')::int, payout_threshold),
    instapay_handle  = coalesce(p->>'instapay_handle', instapay_handle),
    require_payment_confirmation = coalesce((p->>'require_payment_confirmation')::boolean, require_payment_confirmation),
    updated_at = now()
  where id = 1;
end $$;

-- student balances for the payouts screen
drop function if exists public.admin_balances();   -- 0014 adds payout_method: re-running must not fail
create or replace function public.admin_balances()
returns table (student_id uuid, full_name text, phone text, payout_handle text, balance int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform public.assert_admin();
  return query
    select p.id, p.full_name, p.phone, sp.payout_handle, coalesce(sum(l.amount),0)::int
    from public.student_profiles sp join public.profiles p on p.id = sp.id
    left join public.ledger l on l.student_id = sp.id
    group by p.id, p.full_name, p.phone, sp.payout_handle
    having coalesce(sum(l.amount),0) > 0
    order by 5 desc;
end $$;

-- orders nobody took before pickup time → expired + refund
create or replace function public.expire_overdue()
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  with x as (
    update public.orders set status = 'expired', closed_at = now()
     where status in ('awaiting_payment','waiting','requested') and pickup_at < now()
    returning id)
  select count(*) into n from x;
  update public.payments p set status = 'refunded'
    from public.orders o where o.id = p.order_id and o.status = 'expired' and p.status in ('held','pending');
  insert into public.order_events(order_id, kind, note)
    select o.id, 'expired', 'محدش قبل الطلب قبل ميعاد الاستلام، والفلوس رجعت'
      from public.orders o
     where o.status = 'expired' and not exists (select 1 from public.order_events e where e.order_id = o.id and e.kind = 'expired');
  return n;
end $$;

-- =====================================================================
--  Row Level Security
-- =====================================================================
alter table public.settings         enable row level security;
alter table public.profiles         enable row level security;
alter table public.student_profiles enable row level security;
alter table public.merchant_profiles enable row level security;
alter table public.orders           enable row level security;
alter table public.order_secrets    enable row level security;
alter table public.order_events     enable row level security;
alter table public.order_requests   enable row level security;
alter table public.payments         enable row level security;
alter table public.ledger           enable row level security;
alter table public.ratings          enable row level security;

-- lock everything, then open exactly what each role needs
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;

grant select on public.settings to authenticated;
grant select on public.profiles, public.student_profiles, public.merchant_profiles to authenticated;
grant select on public.orders, public.order_events, public.order_requests, public.payments, public.ledger, public.ratings to authenticated;
grant update (full_name, phone) on public.profiles to authenticated;
grant update (faculty, study_year, route_a_label, route_a_lat, route_a_lng, route_b_label, route_b_lat, route_b_lng,
              route_radius_km, id_doc_path, selfie_path, card_path, payout_handle) on public.student_profiles to authenticated;
grant update (store_name, store_label, store_lat, store_lng) on public.merchant_profiles to authenticated;
-- order_secrets: no grants at all (only via functions)

drop policy if exists settings_read on public.settings;
create policy settings_read on public.settings for select to authenticated using (true);

drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_admin()
         or exists (select 1 from public.orders o where o.student_id = profiles.id and o.creator_id = auth.uid()));
drop policy if exists profiles_update on public.profiles;
create policy profiles_update on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists sp_read on public.student_profiles;
create policy sp_read on public.student_profiles for select to authenticated using (id = auth.uid() or public.is_admin());
drop policy if exists sp_update on public.student_profiles;
create policy sp_update on public.student_profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists mp_read on public.merchant_profiles;
create policy mp_read on public.merchant_profiles for select to authenticated using (id = auth.uid() or public.is_admin());
drop policy if exists mp_update on public.merchant_profiles;
create policy mp_update on public.merchant_profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists orders_read on public.orders;
create policy orders_read on public.orders for select to authenticated
  using (creator_id = auth.uid() or student_id = auth.uid() or public.is_admin());

drop policy if exists events_read on public.order_events;
create policy events_read on public.order_events for select to authenticated
  using (public.is_admin() or exists (select 1 from public.orders o where o.id = order_id
         and (o.creator_id = auth.uid() or o.student_id = auth.uid())));

drop policy if exists requests_read on public.order_requests;
create policy requests_read on public.order_requests for select to authenticated
  using (student_id = auth.uid() or public.is_admin());

drop policy if exists payments_read on public.payments;
create policy payments_read on public.payments for select to authenticated
  using (public.is_admin() or exists (select 1 from public.orders o where o.id = order_id and o.creator_id = auth.uid()));

drop policy if exists ledger_read on public.ledger;
create policy ledger_read on public.ledger for select to authenticated using (student_id = auth.uid() or public.is_admin());

drop policy if exists ratings_read on public.ratings;
create policy ratings_read on public.ratings for select to authenticated using (ratee_id = auth.uid() or public.is_admin());

-- =====================================================================
--  function permissions
-- =====================================================================
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
grant execute on function public.get_tracking(text) to anon;
grant execute on function public.rate_by_token(text, int, text) to anon;

-- =====================================================================
--  storage: private buckets for ID documents and parcel photos
-- =====================================================================
insert into storage.buckets (id, name, public) values ('verification', 'verification', false) on conflict (id) do nothing;
insert into storage.buckets (id, name, public) values ('parcels', 'parcels', false) on conflict (id) do nothing;

drop policy if exists "verification own upload" on storage.objects;
create policy "verification own upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'verification' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "verification own update" on storage.objects;
create policy "verification own update" on storage.objects for update to authenticated
  using (bucket_id = 'verification' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "verification read" on storage.objects;
create policy "verification read" on storage.objects for select to authenticated
  using (bucket_id = 'verification' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

drop policy if exists "parcels student upload" on storage.objects;
create policy "parcels student upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'parcels' and exists (
    select 1 from public.orders o where o.id::text = (storage.foldername(name))[1] and o.student_id = auth.uid()));
drop policy if exists "parcels student update" on storage.objects;
create policy "parcels student update" on storage.objects for update to authenticated
  using (bucket_id = 'parcels' and exists (
    select 1 from public.orders o where o.id::text = (storage.foldername(name))[1] and o.student_id = auth.uid()));
drop policy if exists "parcels read" on storage.objects;
create policy "parcels read" on storage.objects for select to authenticated
  using (bucket_id = 'parcels' and exists (
    select 1 from public.orders o where o.id::text = (storage.foldername(name))[1]
      and (o.student_id = auth.uid() or o.creator_id = auth.uid() or public.is_admin())));

-- =====================================================================
--  realtime (live status updates in the apps)
-- =====================================================================
do $$ begin
  alter publication supabase_realtime add table public.orders;
exception when duplicate_object then null; when undefined_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.order_events;
exception when duplicate_object then null; when undefined_object then null; end $$;

-- #####################################################################
-- ##  0003_team_and_kpis.sql
-- #####################################################################

-- =====================================================================
--  في الطريق — v2: team permissions + pilot KPIs
--  Run once in Supabase → SQL Editor (after 0001_init.sql). Safe to re-run.
-- =====================================================================

-- ---------- team members and what each one may do -------------------
create table if not exists public.staff (
  id         uuid primary key references public.profiles(id) on delete cascade,
  title      text not null,
  perms      text[] not null default '{}',
  created_at timestamptz not null default now()
);
alter table public.staff enable row level security;

-- permission keys:
--   dashboard        KPIs (aggregates only, no personal data)
--   orders.view      see orders, customers, merchants, event log
--   orders.manage    assign orders to students, cancel/refund
--   payments.confirm confirm InstaPay transfers
--   verify           see ID/selfie/university card, approve/reject students
--   payouts          student balances + record InstaPay payouts
--   settings         pricing, dispatch mode, pilot targets
--   *                everything (incl. team management)
create or replace function public.has_perm(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.staff s
                  where s.id = auth.uid() and ('*' = any(s.perms) or p = any(s.perms)));
$$;

create or replace function public.assert_perm(p text) returns void
language plpgsql stable security definer set search_path = public as $$
begin if not public.has_perm(p) then raise exception 'NO_PERMISSION'; end if; end $$;

create or replace function public.my_staff()
returns table (title text, perms text[])
language sql stable security definer set search_path = public as $$
  select title, perms from public.staff where id = auth.uid();
$$;

grant select on public.staff to authenticated;
drop policy if exists staff_read on public.staff;
create policy staff_read on public.staff for select to authenticated using (id = auth.uid() or public.has_perm('*'));

-- ---------- pilot targets live in settings -----------------------------
alter table public.settings add column if not exists pilot_start       date not null default current_date;
alter table public.settings add column if not exists pilot_days        int  not null default 14;
alter table public.settings add column if not exists target_merchants  int  not null default 5;
alter table public.settings add column if not exists target_reorders   int  not null default 3;
alter table public.settings add column if not exists target_students   int  not null default 15;
alter table public.settings add column if not exists target_success    int  not null default 95;

-- ---------- re-point admin functions to fine-grained permissions -------
create or replace function public.admin_confirm_payment(p_order uuid, p_reference text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_perm('payments.confirm');
  update public.payments set status = 'held', confirmed_by = auth.uid(), confirmed_at = now(),
         reference = coalesce(nullif(trim(p_reference),''), reference)
   where order_id = p_order and status = 'pending';
  update public.orders set status = 'waiting' where id = p_order and status = 'awaiting_payment';
  perform public.log_event(p_order, 'payment_confirmed', 'الفريق أكد الدفع والفلوس محجوزة');
end $$;

create or replace function public.admin_assign(p_order uuid, p_student uuid)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  perform public.assert_perm('orders.manage');
  if not exists (select 1 from public.student_profiles where id = p_student and verification = 'approved') then
    raise exception 'STUDENT_NOT_APPROVED'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.status not in ('waiting','requested') then raise exception 'BAD_STATE'; end if;
  update public.orders set status = 'accepted', student_id = p_student, accepted_at = now() where id = o.id;
  delete from public.order_requests where order_id = o.id;
  perform public.log_event(o.id, 'assigned', 'الفريق وزّع الطلب');
end $$;

create or replace function public.cancel_order(p_order uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  if public.has_perm('orders.manage') or public.has_perm('payments.confirm') then
    if o.status in ('delivered','cancelled','expired') then raise exception 'BAD_STATE'; end if;
    if not public.has_perm('orders.manage') and o.status <> 'awaiting_payment' then raise exception 'NO_PERMISSION'; end if;
  elsif o.creator_id = auth.uid() then
    if o.status not in ('awaiting_payment','waiting','requested') then raise exception 'TOO_LATE_TO_CANCEL'; end if;
  else raise exception 'NOT_ALLOWED'; end if;
  update public.orders set status = 'cancelled', cancel_reason = p_reason, closed_at = now() where id = o.id;
  update public.payments set status = 'refunded' where order_id = o.id and status in ('held','pending');
  delete from public.order_requests where order_id = o.id;
  perform public.log_event(o.id, 'cancelled', p_reason);
end $$;

create or replace function public.get_order_secret(p_order uuid)
returns table (delivery_code text, tracking_token text)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not (public.has_perm('orders.manage') or exists (select 1 from public.orders where id = p_order and creator_id = auth.uid())) then
    raise exception 'NOT_ALLOWED';
  end if;
  return query select s.delivery_code, s.tracking_token from public.order_secrets s where s.order_id = p_order;
end $$;

create or replace function public.admin_set_verification(p_student uuid, p_status public.verification_status, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_perm('verify');
  update public.student_profiles
     set verification = p_status, rejection_reason = case when p_status = 'rejected' then p_reason end,
         is_online = case when p_status = 'approved' then is_online else false end, updated_at = now()
   where id = p_student;
end $$;

create or replace function public.admin_record_payout(p_student uuid, p_amount int, p_reference text)
returns void language plpgsql security definer set search_path = public as $$
declare bal int;
begin
  perform public.assert_perm('payouts');
  select coalesce(sum(amount),0) into bal from public.ledger where student_id = p_student;
  if p_amount <= 0 or p_amount > bal then raise exception 'BAD_AMOUNT'; end if;
  insert into public.ledger(student_id, amount, kind, note, created_by)
  values (p_student, -p_amount, 'payout', coalesce(p_reference, 'InstaPay'), auth.uid());
end $$;

drop function if exists public.admin_balances();   -- 0014 adds payout_method: re-running must not fail
create or replace function public.admin_balances()
returns table (student_id uuid, full_name text, phone text, payout_handle text, balance int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform public.assert_perm('payouts');
  return query
    select p.id, p.full_name, p.phone, sp.payout_handle, coalesce(sum(l.amount),0)::int
    from public.student_profiles sp join public.profiles p on p.id = sp.id
    left join public.ledger l on l.student_id = sp.id
    group by p.id, p.full_name, p.phone, sp.payout_handle
    having coalesce(sum(l.amount),0) > 0
    order by 5 desc;
end $$;

create or replace function public.admin_update_settings(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_perm('settings');
  update public.settings set
    dispatch_mode    = coalesce(p->>'dispatch_mode', dispatch_mode),
    commission_pct   = coalesce((p->>'commission_pct')::numeric, commission_pct),
    min_price        = coalesce((p->>'min_price')::int, min_price),
    max_price        = coalesce((p->>'max_price')::int, max_price),
    base_fee         = coalesce((p->>'base_fee')::numeric, base_fee),
    per_km           = coalesce((p->>'per_km')::numeric, per_km),
    payout_threshold = coalesce((p->>'payout_threshold')::int, payout_threshold),
    instapay_handle  = coalesce(p->>'instapay_handle', instapay_handle),
    require_payment_confirmation = coalesce((p->>'require_payment_confirmation')::boolean, require_payment_confirmation),
    pilot_start      = coalesce((p->>'pilot_start')::date, pilot_start),
    pilot_days       = coalesce((p->>'pilot_days')::int, pilot_days),
    target_merchants = coalesce((p->>'target_merchants')::int, target_merchants),
    target_reorders  = coalesce((p->>'target_reorders')::int, target_reorders),
    target_students  = coalesce((p->>'target_students')::int, target_students),
    target_success   = coalesce((p->>'target_success')::int, target_success),
    updated_at = now()
  where id = 1;
end $$;

-- team management (full admins only)
create or replace function public.admin_list_staff()
returns table (id uuid, full_name text, email text, title text, perms text[])
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform public.assert_perm('*');
  return query select s.id, p.full_name, u.email::text, s.title, s.perms
    from public.staff s join public.profiles p on p.id = s.id join auth.users u on u.id = s.id order by s.created_at;
end $$;

-- student reports being late to a lecture because of an order (pilot guard metric)
create or replace function public.report_lecture_late(p_order uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.orders where id = p_order and student_id = auth.uid()) then raise exception 'NOT_ALLOWED'; end if;
  perform public.log_event(p_order, 'lecture_late', 'الطالب اتأخر على محاضرة أو امتحان بسبب الطلب');
end $$;

-- ---------- tighter read access: each person sees only their scope -----
drop policy if exists orders_read on public.orders;
create policy orders_read on public.orders for select to authenticated
  using (creator_id = auth.uid() or student_id = auth.uid() or public.has_perm('orders.view') or public.has_perm('payments.confirm'));

drop policy if exists events_read on public.order_events;
create policy events_read on public.order_events for select to authenticated
  using (public.has_perm('orders.view') or exists (select 1 from public.orders o where o.id = order_id
         and (o.creator_id = auth.uid() or o.student_id = auth.uid())));

drop policy if exists requests_read on public.order_requests;
create policy requests_read on public.order_requests for select to authenticated
  using (student_id = auth.uid() or public.has_perm('orders.view'));

drop policy if exists payments_read on public.payments;
create policy payments_read on public.payments for select to authenticated
  using (public.has_perm('orders.view') or public.has_perm('payments.confirm')
         or exists (select 1 from public.orders o where o.id = order_id and o.creator_id = auth.uid()));

drop policy if exists ledger_read on public.ledger;
create policy ledger_read on public.ledger for select to authenticated using (student_id = auth.uid() or public.has_perm('payouts'));

drop policy if exists ratings_read on public.ratings;
create policy ratings_read on public.ratings for select to authenticated using (ratee_id = auth.uid() or public.has_perm('orders.view'));

drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid()
         or public.has_perm('orders.view') or public.has_perm('verify') or public.has_perm('payouts') or public.has_perm('payments.confirm')
         or exists (select 1 from public.orders o where o.student_id = profiles.id and o.creator_id = auth.uid()));

drop policy if exists sp_read on public.student_profiles;
create policy sp_read on public.student_profiles for select to authenticated
  using (id = auth.uid() or public.has_perm('orders.view') or public.has_perm('verify') or public.has_perm('payouts'));

drop policy if exists mp_read on public.merchant_profiles;
create policy mp_read on public.merchant_profiles for select to authenticated
  using (id = auth.uid() or public.has_perm('orders.view'));

drop policy if exists "verification read" on storage.objects;
create policy "verification read" on storage.objects for select to authenticated
  using (bucket_id = 'verification' and ((storage.foldername(name))[1] = auth.uid()::text or public.has_perm('verify')));

drop policy if exists "parcels read" on storage.objects;
create policy "parcels read" on storage.objects for select to authenticated
  using (bucket_id = 'parcels' and (public.has_perm('orders.view') or exists (
    select 1 from public.orders o where o.id::text = (storage.foldername(name))[1]
      and (o.student_id = auth.uid() or o.creator_id = auth.uid()))));

-- =====================================================================
--  Pilot KPIs — aggregates only, safe for every team member
-- =====================================================================
create or replace function public.admin_kpis()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.settings; r jsonb;
begin
  if not public.has_perm('dashboard') and not public.has_perm('*') then raise exception 'NO_PERMISSION'; end if;
  select * into s from public.settings where id = 1;
  with
  o as (select o.*, p.confirmed_at from public.orders o left join public.payments p on p.order_id = o.id),
  merch as (select m.id, (select count(*) from public.orders x where x.creator_id = m.id and x.status <> 'cancelled') n
              from public.profiles m where m.role = 'merchant'),
  cust  as (select c.id, (select count(*) from public.orders x where x.creator_id = c.id and x.status <> 'cancelled') n
              from public.profiles c where c.role = 'customer'),
  ev as (select kind, count(*) n from public.order_events group by kind),
  days as (select generate_series(greatest(s.pilot_start, current_date - 13), current_date, interval '1 day')::date d)
  select jsonb_build_object(
    'pilot', jsonb_build_object('start', s.pilot_start, 'days', s.pilot_days,
             'day', greatest(1, least(s.pilot_days, (current_date - s.pilot_start) + 1)),
             'target_merchants', s.target_merchants, 'target_reorders', s.target_reorders,
             'target_students', s.target_students, 'target_success', s.target_success),
    'merchants_total',     (select count(*) from merch),
    'merchants_active',    (select count(*) from merch where n >= 1),
    'merchants_reordered', (select count(*) from merch where n >= 2),
    'customers_total',     (select count(*) from cust),
    'customers_repeat',    (select count(*) from cust where n >= 2),
    'students_registered', (select count(*) from public.student_profiles),
    'students_approved',   (select count(*) from public.student_profiles where verification = 'approved'),
    'students_pending',    (select count(*) from public.student_profiles where verification = 'pending'),
    'students_online',     (select count(*) from public.student_profiles where is_online),
    'students_active',     (select count(distinct student_id) from o where status = 'delivered'),
    'orders_total',        (select count(*) from o),
    'orders_merchant',     (select count(*) from o where creator_role = 'merchant'),
    'orders_customer',     (select count(*) from o where creator_role = 'customer'),
    'awaiting_payment',    (select count(*) from o where status = 'awaiting_payment'),
    'waiting',             (select count(*) from o where status in ('waiting','requested')),
    'in_progress',         (select count(*) from o where status in ('accepted','picked_up')),
    'delivered',           (select count(*) from o where status = 'delivered'),
    'expired',             (select count(*) from o where status = 'expired'),
    'cancelled',           (select count(*) from o where status = 'cancelled'),
    'failed_after_accept', (select count(*) from o where status = 'cancelled' and accepted_at is not null),
    'accepted_ever',       (select count(*) from o where accepted_at is not null),
    'median_accept_min',   (select round((percentile_cont(0.5) within group (order by extract(epoch from accepted_at - coalesce(confirmed_at, created_at)) / 60))::numeric, 0)
                              from o where accepted_at is not null),
    'on_time_pickups',     (select count(*) from o where picked_up_at is not null and picked_up_at <= pickup_at + interval '15 minutes'),
    'pickups',             (select count(*) from o where picked_up_at is not null),
    'avg_delivery_min',    (select round(avg(extract(epoch from delivered_at - picked_up_at) / 60)::numeric, 0) from o where delivered_at is not null),
    'gmv',                 (select coalesce(sum(price), 0) from o where status = 'delivered'),
    'revenue',             (select coalesce(sum(commission), 0) from o where status = 'delivered'),
    'student_earnings',    (select coalesce(sum(student_net), 0) from o where status = 'delivered'),
    'avg_net',             (select round(avg(student_net)::numeric, 0) from o where status = 'delivered'),
    'avg_price',           (select round(avg(price)::numeric, 0) from o),
    'avg_rating',          (select round(avg(stars)::numeric, 2) from public.ratings),
    'ratings_count',       (select count(*) from public.ratings),
    'code_failures',       coalesce((select n from ev where kind = 'code_failed'), 0),
    'released',            coalesce((select n from ev where kind = 'released'), 0),
    'issues',              coalesce((select n from ev where kind = 'issue'), 0),
    'lecture_late',        coalesce((select n from ev where kind = 'lecture_late'), 0),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object('d', d,
                'created',   (select count(*) from o where created_at::date = d),
                'delivered', (select count(*) from o where delivered_at::date = d)) order by d), '[]'::jsonb) from days)
  ) into r;
  return r;
end $$;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
grant execute on function public.get_tracking(text) to anon;
grant execute on function public.rate_by_token(text, int, text) to anon;

-- #####################################################################
-- ##  0004_team_accounts.sql
-- #####################################################################

-- =====================================================================
--  في الطريق — team accounts for the ops dashboard
--  Run once in Supabase → SQL Editor (after 0003). Safe to re-run:
--  existing accounts keep their data AND their password (only permissions
--  are reset). Passwords below are only for the first creation: change them
--  from the dashboard ("كلمة السر") right after the first login.
--  Login: the app → "ادخل" → email + password → opens /admin
-- =====================================================================
do $$
declare
  t record;
  uid uuid;
begin
  for t in
    select * from (values
      ('amr@fitareeq.team',     'Tareeq@Amr26',     'عمرو صلاح',  'الأعمال والاستراتيجية (Business) • أدمن',  array['*']),
      ('shaalan@fitareeq.team', 'Tareeq@Shaalan26', 'محمد شعلان', 'تقنية المعلومات (IT) • أدمن',               array['*']),
      ('heba@fitareeq.team',    'Tareeq@Heba26',    'هبة زكريا',  'المراجعة والمخاطر (Audit & Risk)',         array['dashboard','orders.view','payments.confirm','verify']),
      ('shorouk@fitareeq.team', 'Tareeq@Shorouk26', 'شروق محمد',  'اللوجستيات والعمليات (Logistics & Ops)',   array['dashboard','orders.view','orders.manage']),
      ('sara@fitareeq.team',    'Tareeq@Sara26',    'سارة دراز',  'الأعمال (Business)',                       array['dashboard','orders.view','payouts','settings']),
      ('naglaa@fitareeq.team',  'Tareeq@Naglaa26',  'نجلاء',      'التسويق (Marketing)',                      array['dashboard'])
    ) as v(email, pass, full_name, title, perms)
  loop
    select id into uid from auth.users where email = t.email;
    if uid is null then
      uid := gen_random_uuid();
      insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                              raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                              confirmation_token, email_change, email_change_token_new, recovery_token)
      values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', t.email,
              extensions.crypt(t.pass, extensions.gen_salt('bf')), now(),
              '{"provider":"email","providers":["email"]}'::jsonb,
              jsonb_build_object('full_name', t.full_name, 'role', 'customer'),
              now(), now(), '', '', '', '');
      insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
      values (gen_random_uuid(), uid, uid::text,
              jsonb_build_object('sub', uid::text, 'email', t.email, 'email_verified', true),
              'email', now(), now(), now());
    else
      -- الحساب موجود: منغيّرش كلمة السر (كل واحد بيغيّرها من زرار "كلمة السر" في اللوحة)
      update auth.users set email_confirmed_at = coalesce(email_confirmed_at, now()), updated_at = now()
       where id = uid;
    end if;

    -- the sign-up trigger created a profile; promote it to the ops team
    insert into public.profiles (id, role, full_name) values (uid, 'admin', t.full_name)
      on conflict (id) do update set role = 'admin', full_name = excluded.full_name;
    insert into public.staff (id, title, perms) values (uid, t.title, t.perms)
      on conflict (id) do update set title = excluded.title, perms = excluded.perms;
  end loop;
end $$;

-- #####################################################################
-- ##  0005_service_area.sql
-- #####################################################################

-- =====================================================================
--  في الطريق — service area: Alexandria only
--  Run once in Supabase → SQL Editor (after 0004). Safe to re-run.
--  The box matches isInsideAlexandria() in src/lib/geo.ts.
--  To change the area later: update public.settings set area_min_lat = ... where id = 1;
-- =====================================================================
alter table public.settings
  add column if not exists area_min_lat double precision not null default 30.85,
  add column if not exists area_max_lat double precision not null default 31.33,
  add column if not exists area_min_lng double precision not null default 29.50,
  add column if not exists area_max_lng double precision not null default 30.30;

create or replace function public.in_service_area(p_lat double precision, p_lng double precision)
returns boolean language sql stable security definer set search_path = public as $$
  select p_lat is not null and p_lng is not null
     and p_lat between s.area_min_lat and s.area_max_lat
     and p_lng between s.area_min_lng and s.area_max_lng
    from public.settings s where s.id = 1
$$;
grant execute on function public.in_service_area(double precision, double precision) to anon, authenticated;

-- orders: pickup and dropoff must both be inside
create or replace function public.guard_order_area() returns trigger
language plpgsql set search_path = public as $$
begin
  if not public.in_service_area(new.pickup_lat, new.pickup_lng)
     or not public.in_service_area(new.dropoff_lat, new.dropoff_lng) then
    raise exception 'OUTSIDE_AREA';
  end if;
  return new;
end $$;
drop trigger if exists orders_area on public.orders;
create trigger orders_area before insert or update of pickup_lat, pickup_lng, dropoff_lat, dropoff_lng
  on public.orders for each row execute function public.guard_order_area();

-- students: both ends of the daily route
create or replace function public.guard_student_area() returns trigger
language plpgsql set search_path = public as $$
begin
  if (new.route_a_lat is not null and not public.in_service_area(new.route_a_lat, new.route_a_lng))
     or (new.route_b_lat is not null and not public.in_service_area(new.route_b_lat, new.route_b_lng)) then
    raise exception 'OUTSIDE_AREA';
  end if;
  return new;
end $$;
drop trigger if exists student_area on public.student_profiles;
create trigger student_area before insert or update of route_a_lat, route_a_lng, route_b_lat, route_b_lng
  on public.student_profiles for each row execute function public.guard_student_area();

-- merchants: store location
create or replace function public.guard_merchant_area() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.store_lat is not null and not public.in_service_area(new.store_lat, new.store_lng) then
    raise exception 'OUTSIDE_AREA';
  end if;
  return new;
end $$;
drop trigger if exists merchant_area on public.merchant_profiles;
create trigger merchant_area before insert or update of store_lat, store_lng
  on public.merchant_profiles for each row execute function public.guard_merchant_area();

-- #####################################################################
-- ##  0006_service_area_polygon.sql
-- #####################################################################

-- =====================================================================
--  في الطريق — (1) service area = the real Alexandria Governorate shape
--               (2) fix: settings readable by everyone who opens the app (406 errors)
--  Run once in Supabase → SQL Editor (after 0005). Safe to re-run.
--  Boundary source: geoBoundaries gbOpen EGY ADM1 (CC BY 4.0, OpenStreetMap-based),
--  widened 1 km so the Corniche/beaches and GPS jitter at the edge still count as inside.
--  Same polygon as src/lib/area.ts. Points are (lng, lat).
-- =====================================================================

-- ---------- (2) settings: make sure the single row exists and can be read ----------
insert into public.settings (id) values (1) on conflict (id) do nothing;
grant select on public.settings to anon, authenticated;
drop policy if exists settings_read on public.settings;
create policy settings_read on public.settings for select to anon, authenticated using (true);

-- ---------- (1) the governorate polygon ----------
alter table public.settings add column if not exists service_area polygon;
update public.settings set service_area = polygon '((29.57468,31.00293),(29.65282,31.05391),(29.66598,31.06596),(29.67365,31.07086),(29.6747,31.06918),(29.7035,31.09201),(29.70231,31.0963),(29.71719,31.09982),(29.72486,31.10342),(29.7525,31.12285),(29.7717,31.14053),(29.76443,31.14493),(29.77264,31.15029),(29.77271,31.15297),(29.80475,31.165),(29.8164,31.16279),(29.81593,31.14775),(29.82114,31.15202),(29.82374,31.15052),(29.83061,31.15563),(29.83055,31.15836),(29.83504,31.16206),(29.84032,31.18867),(29.84174,31.19189),(29.84887,31.19765),(29.84656,31.2032),(29.85112,31.20371),(29.85486,31.2078),(29.86553,31.21188),(29.86993,31.21855),(29.87017,31.22328),(29.87709,31.22223),(29.88634,31.22531),(29.88676,31.22379),(29.89818,31.22429),(29.89916,31.22215),(29.90126,31.22417),(29.91118,31.22116),(29.91294,31.22376),(29.91611,31.22365),(29.92298,31.22806),(29.92189,31.22919),(29.92903,31.23337),(29.94029,31.24521),(29.94343,31.24431),(29.95062,31.25028),(29.94948,31.25423),(29.96083,31.2575),(29.97038,31.26344),(29.97863,31.27653),(29.98808,31.27998),(29.99558,31.29052),(30.00182,31.29451),(30.00258,31.30605),(30.00954,31.30237),(30.01108,31.30618),(30.02039,31.29945),(30.028,31.30044),(30.03416,31.30877),(30.03089,31.31403),(30.03454,31.31734),(30.0347,31.32073),(30.03886,31.32207),(30.04461,31.32907),(30.05238,31.32864),(30.05427,31.33046),(30.0367,31.34743),(30.0713,31.33854),(30.09385,31.34349),(30.09763,31.3242),(30.09093,31.32333),(30.08657,31.31952),(30.09063,31.31566),(30.09218,31.30921),(30.08747,31.30225),(30.09966,31.28931),(30.09782,31.28695),(30.1038,31.19385),(30.02477,31.10399),(29.92275,30.88992),(29.88273,30.86646),(29.97447,30.72668),(29.94728,30.69697),(30.00399,30.57499),(29.73192,30.45756),(29.60807,30.33693),(29.60157,30.46658),(29.59277,30.75252),(29.58185,30.98867))' where id = 1;

create or replace function public.in_service_area(p_lat double precision, p_lng double precision)
returns boolean language sql stable security definer set search_path = public as $$
  select p_lat is not null and p_lng is not null and case
      when s.service_area is not null then s.service_area @> point(p_lng, p_lat)
      else p_lat between s.area_min_lat and s.area_max_lat and p_lng between s.area_min_lng and s.area_max_lng
    end
    from public.settings s where s.id = 1
$$;
grant execute on function public.in_service_area(double precision, double precision) to anon, authenticated;

-- #####################################################################
-- ##  0007_fix_missing_rows.sql
-- #####################################################################

-- =====================================================================
--  في الطريق — repair accounts that are missing their data rows
--  Why: accounts created before the tables existed, or from the Supabase
--  dashboard, or whose role was changed by hand, have no profile /
--  student_profiles / merchant_profiles row, so the app waits forever.
--  Run once in Supabase → SQL Editor (after the other files). Safe to re-run.
-- =====================================================================

-- 1) every login gets a profile (role from sign-up data; never admin)
insert into public.profiles (id, role, full_name, phone)
select u.id,
       case coalesce(u.raw_user_meta_data->>'role', 'customer')
         when 'student' then 'student'::public.user_role
         when 'merchant' then 'merchant'::public.user_role
         else 'customer'::public.user_role end,
       coalesce(nullif(u.raw_user_meta_data->>'full_name', ''), split_part(u.email, '@', 1), 'مستخدم'),
       u.raw_user_meta_data->>'phone'
  from auth.users u
 where not exists (select 1 from public.profiles p where p.id = u.id);

-- 2) every student / merchant gets their extra row
insert into public.student_profiles (id, faculty, study_year)
select p.id, u.raw_user_meta_data->>'faculty', u.raw_user_meta_data->>'study_year'
  from public.profiles p join auth.users u on u.id = p.id
 where p.role = 'student' and not exists (select 1 from public.student_profiles s where s.id = p.id);

insert into public.merchant_profiles (id, store_name)
select p.id, u.raw_user_meta_data->>'store_name'
  from public.profiles p join auth.users u on u.id = p.id
 where p.role = 'merchant' and not exists (select 1 from public.merchant_profiles m where m.id = p.id);

-- 3) from now on: if someone's role is changed by hand, create the matching row automatically
create or replace function public.ensure_role_row() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.role = 'student' then
    insert into public.student_profiles (id) values (new.id) on conflict (id) do nothing;
  elsif new.role = 'merchant' then
    insert into public.merchant_profiles (id) values (new.id) on conflict (id) do nothing;
  end if;
  return new;
end $$;
drop trigger if exists profiles_role_row on public.profiles;
create trigger profiles_role_row after update of role on public.profiles
  for each row execute function public.ensure_role_row();

-- 4) the app calls this if it still finds a missing row for the logged-in person (self-repair)
create or replace function public.repair_my_account() returns text
language plpgsql security definer set search_path = public as $$
declare u auth.users; r public.user_role;
begin
  select * into u from auth.users where id = auth.uid();
  if u.id is null then raise exception 'NOT_ALLOWED'; end if;
  insert into public.profiles (id, role, full_name, phone)
  values (u.id,
          case coalesce(u.raw_user_meta_data->>'role', 'customer')
            when 'student' then 'student'::public.user_role
            when 'merchant' then 'merchant'::public.user_role
            else 'customer'::public.user_role end,
          coalesce(nullif(u.raw_user_meta_data->>'full_name', ''), split_part(u.email, '@', 1), 'مستخدم'),
          u.raw_user_meta_data->>'phone')
  on conflict (id) do nothing;
  select role into r from public.profiles where id = u.id;
  if r = 'student' then
    insert into public.student_profiles (id, faculty, study_year)
    values (u.id, u.raw_user_meta_data->>'faculty', u.raw_user_meta_data->>'study_year') on conflict (id) do nothing;
  elsif r = 'merchant' then
    insert into public.merchant_profiles (id, store_name)
    values (u.id, u.raw_user_meta_data->>'store_name') on conflict (id) do nothing;
  end if;
  return r::text;
end $$;
revoke execute on function public.repair_my_account() from public, anon;
grant execute on function public.repair_my_account() to authenticated;

-- #####################################################################
-- ##  0008_confirm_emails.sql
-- #####################################################################

-- =====================================================================
--  في الطريق — activate accounts stuck at "email not confirmed"
--  Accounts made while Supabase → Authentication → Email → "Confirm email"
--  was ON can't log in until confirmed. For the pilot we confirm them here.
--  Run in SQL Editor any time. Safe to re-run.
--  (Also turn "Confirm email" OFF so new sign-ups don't get stuck again.)
-- =====================================================================
update auth.users
   set email_confirmed_at = coalesce(email_confirmed_at, now()),
       updated_at = now()
 where email_confirmed_at is null;

-- #####################################################################
-- ##  0009_tiered_pricing.sql
-- #####################################################################

-- =====================================================================
--  0009 — تسعير بالشرايح (مناسب لنطاق إسكندرية)
--
--  السعر = رسوم ثابتة
--        + سعر الكيلو (الشريحة 1) × أول band1_km كم
--        + سعر الكيلو (الشريحة 2) × المسافة من band1_km لحد band2_km
--        + سعر الكيلو (الشريحة 3) × اللي بعد band2_km
--  مقرّب لأقرب 5 ج، وبين min_price و max_price.
--  العمولة = commission_pct % من السعر، والطالب بيتحوّله الباقي.
--
--  القيم الافتراضية: 20 ج + 5 ج/كم لأول 5 كم + 0.5 ج/كم لحد 25 كم + 2.25 ج/كم بعد كده
--    1 كم = 25 | 3 كم = 35 | 5 كم = 45 | 10 كم = 50 | 24 كم = 55 | 35 كم = 80 | 45 كم فأكتر = 100
--
--  آمن لو اتشغّل أكتر من مرة.
-- =====================================================================

alter table public.settings add column if not exists band1_km  numeric not null default 5;
alter table public.settings add column if not exists band2_km  numeric not null default 25;
alter table public.settings add column if not exists per_km2   numeric not null default 0.5;
alter table public.settings add column if not exists per_km3   numeric not null default 2.25;

-- per_km بقى سعر الكيلو في الشريحة الأولى
alter table public.settings alter column base_fee set default 20;
alter table public.settings alter column per_km   set default 5;

update public.settings
   set base_fee = 20, per_km = 5, band1_km = 5, band2_km = 25, per_km2 = 0.5, per_km3 = 2.25,
       min_price = 25, max_price = 100, commission_pct = 15, updated_at = now()
 where id = 1;

-- ---------- السعر (السيرفر بس هو اللي بيحسبه) ------------------------
create or replace function public.quote_price(p_pickup_lat double precision, p_pickup_lng double precision,
                                              p_dropoff_lat double precision, p_dropoff_lng double precision)
returns table (distance_km numeric, price int, commission int, student_net int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare s public.settings; d numeric; b1 numeric; b2 numeric; raw numeric; p int; c int;
begin
  select * into s from public.settings where id = 1;
  d := round((public.haversine_km(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng) * s.road_factor)::numeric, 1);
  d := greatest(d, 0.5);
  b1 := greatest(s.band1_km, 0);
  b2 := greatest(s.band2_km, b1);                       -- الشريحة التانية مينفعش تبدأ قبل الأولى
  raw := s.base_fee
       + s.per_km  * least(d, b1)
       + s.per_km2 * greatest(least(d, b2) - b1, 0)
       + s.per_km3 * greatest(d - b2, 0);
  p := (round(raw / 5) * 5)::int;
  p := least(s.max_price, greatest(s.min_price, p));
  c := round(p * s.commission_pct / 100)::int;          -- عمولة المنصة من سعر التوصيل بس
  return query select d, p, c, p - c;                   -- p - c = صافي الطالب
end $$;

-- ---------- حفظ الإعدادات من لوحة الفريق -----------------------------
create or replace function public.admin_update_settings(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_perm('settings');
  update public.settings set
    dispatch_mode    = coalesce(p->>'dispatch_mode', dispatch_mode),
    commission_pct   = coalesce((p->>'commission_pct')::numeric, commission_pct),
    min_price        = coalesce((p->>'min_price')::int, min_price),
    max_price        = coalesce((p->>'max_price')::int, max_price),
    base_fee         = coalesce((p->>'base_fee')::numeric, base_fee),
    per_km           = coalesce((p->>'per_km')::numeric, per_km),
    band1_km         = coalesce((p->>'band1_km')::numeric, band1_km),
    band2_km         = coalesce((p->>'band2_km')::numeric, band2_km),
    per_km2          = coalesce((p->>'per_km2')::numeric, per_km2),
    per_km3          = coalesce((p->>'per_km3')::numeric, per_km3),
    payout_threshold = coalesce((p->>'payout_threshold')::int, payout_threshold),
    instapay_handle  = coalesce(p->>'instapay_handle', instapay_handle),
    require_payment_confirmation = coalesce((p->>'require_payment_confirmation')::boolean, require_payment_confirmation),
    pilot_start      = coalesce((p->>'pilot_start')::date, pilot_start),
    pilot_days       = coalesce((p->>'pilot_days')::int, pilot_days),
    target_merchants = coalesce((p->>'target_merchants')::int, target_merchants),
    target_reorders  = coalesce((p->>'target_reorders')::int, target_reorders),
    target_students  = coalesce((p->>'target_students')::int, target_students),
    target_success   = coalesce((p->>'target_success')::int, target_success),
    updated_at = now()
  where id = 1;
end $$;

-- #####################################################################
-- ##  0010_features.sql
-- #####################################################################

-- =====================================================================
--  0010 — حزمة المميزات الجديدة
--   1) مسافة الشوارع الحقيقية (OSRM مجاني) + طريق الطالب الحقيقي
--   2) مشاركة موقع الرحلة لايف (للفريق وصاحب الطلب والمستلم)
--   3) بيانات بطل الطريق لصاحب الطلب بعد القبول (صورة، تليفون، كلية، سنة)
--   4) عناوين وعملاء محفوظين
--   5) تحصيل ثمن المنتج بالتحويل (من غير كاش مع الطالب)
--   6) دعوة صحاب (سلسلة مفتوحة) + ملخص أسبوعي وهدف
--   7) توزيع أذكى (الأنسب) + تنبيه النوة + صندوق الضمان + مركز المشاكل
--   8) الفريق يعمل طلب بالنيابة عن تاجر (طلبات واتساب) + خريطة الطلبات قصاد طرق الطلبة
--  شغّله بعد 0009. آمن لو اتشغّل أكتر من مرة.
-- =====================================================================

-- ---------------------------------------------------------------------
--  0) مكتبة HTTP لمسافة الشوارع (موجودة في Supabase). لو مش متاحة،
--     التطبيق بيرجع تلقائي لتقدير الخط المستقيم × 1.3.
-- ---------------------------------------------------------------------
do $$ begin
  create extension if not exists http with schema extensions;
exception when others then
  raise notice 'http extension not available: road distance falls back to straight line x road_factor';
end $$;

-- ---------------------------------------------------------------------
--  1) الإعدادات الجديدة
-- ---------------------------------------------------------------------
alter table public.settings
  add column if not exists max_distance_km          numeric not null default 60,
  add column if not exists routing_url              text    not null default 'https://router.project-osrm.org',
  add column if not exists ops_whatsapp             text,
  add column if not exists smart_wait_min           int     not null default 10,
  add column if not exists weather_alert            boolean not null default false,
  add column if not exists weather_note             text,
  add column if not exists alert_max_km             numeric not null default 15,
  add column if not exists alert_surcharge          int     not null default 10,
  add column if not exists fund_per_order           int     not null default 1,
  add column if not exists fund_max_cover           int     not null default 1000,
  add column if not exists fund_undeclared_cover    int     not null default 200,
  add column if not exists referral_bonus           int     not null default 30,
  add column if not exists referral_upline_bonus    int     not null default 10,
  add column if not exists referral_min_deliveries  int     not null default 5,
  add column if not exists referral_max_depth       int     not null default 0;   -- 0 = سلسلة مفتوحة

alter table public.settings drop constraint if exists settings_dispatch_mode_check;
alter table public.settings add constraint settings_dispatch_mode_check check (dispatch_mode in ('first','ops','smart'));

alter table public.ledger drop constraint if exists ledger_kind_check;
alter table public.ledger add constraint ledger_kind_check check (kind in ('earning','payout','adjustment','bonus'));

-- ---------------------------------------------------------------------
--  2) أعمدة جديدة
-- ---------------------------------------------------------------------
alter table public.student_profiles
  add column if not exists avatar_path        text,
  add column if not exists route_path         jsonb,           -- [[lat,lng], ...] طريق الشوارع الحقيقي
  add column if not exists weekly_goal        int not null default 300,
  add column if not exists ref_code           text,
  add column if not exists referred_by        uuid references public.profiles(id) on delete set null,
  add column if not exists referral_rewarded  boolean not null default false;
create unique index if not exists student_ref_code_idx on public.student_profiles(ref_code);

alter table public.merchant_profiles
  add column if not exists collect_handle text;                -- InstaPay أو محفظة التاجر لثمن المنتج

alter table public.orders
  add column if not exists declared_value       int  not null default 0,
  add column if not exists collect_amount       int  not null default 0,
  add column if not exists collect_handle       text,
  add column if not exists collect_status       text not null default 'none',
  add column if not exists collect_ref          text,
  add column if not exists collect_claimed_at   timestamptz,
  add column if not exists collect_confirmed_at timestamptz,
  add column if not exists surcharge            int  not null default 0,
  add column if not exists created_by_staff     uuid references public.profiles(id);
alter table public.orders drop constraint if exists orders_collect_status_check;
alter table public.orders add constraint orders_collect_status_check check (collect_status in ('none','pending','claimed','confirmed'));

-- كود دعوة لكل طالب
create or replace function public.gen_ref_code() returns text
language plpgsql volatile set search_path = public as $$
declare c text; abc text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; i int;   -- من غير حروف بتتلخبط (O/0، I/1)
begin
  loop
    c := '';
    for i in 1..6 loop c := c || substr(abc, 1 + floor(random() * length(abc))::int, 1); end loop;
    exit when not exists (select 1 from public.student_profiles where ref_code = c);
  end loop;
  return c;
end $$;

create or replace function public.student_ref_code_default() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.ref_code is null then new.ref_code := public.gen_ref_code(); end if;
  return new;
end $$;
drop trigger if exists student_ref_code on public.student_profiles;
create trigger student_ref_code before insert on public.student_profiles
  for each row execute function public.student_ref_code_default();
update public.student_profiles set ref_code = public.gen_ref_code() where ref_code is null;

-- التسجيل: الطالب اللي جاي بكود دعوة يتربط باللي دعاه
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare r public.user_role; ref uuid;
begin
  r := case coalesce(new.raw_user_meta_data->>'role','customer')
         when 'student' then 'student'::public.user_role
         when 'merchant' then 'merchant'::public.user_role
         else 'customer'::public.user_role end;          -- admin is never self-assigned
  insert into public.profiles(id, role, full_name, phone)
  values (new.id, r, coalesce(nullif(new.raw_user_meta_data->>'full_name',''), 'مستخدم'),
          new.raw_user_meta_data->>'phone');
  if r = 'student' then
    select id into ref from public.student_profiles
     where ref_code = upper(trim(coalesce(new.raw_user_meta_data->>'ref_code', '')));
    insert into public.student_profiles(id, faculty, study_year, referred_by)
    values (new.id, new.raw_user_meta_data->>'faculty', new.raw_user_meta_data->>'study_year', ref);
  elsif r = 'merchant' then
    insert into public.merchant_profiles(id, store_name) values (new.id, new.raw_user_meta_data->>'store_name');
  end if;
  return new;
end $$;

grant update (avatar_path, route_path, weekly_goal) on public.student_profiles to authenticated;
grant update (collect_handle) on public.merchant_profiles to authenticated;

-- ---------------------------------------------------------------------
--  3) مسافة الشوارع الحقيقية (OSRM) + كاش
-- ---------------------------------------------------------------------
create table if not exists public.route_cache (
  k          text primary key,
  km         numeric not null,
  created_at timestamptz not null default now()
);
alter table public.route_cache enable row level security;   -- مفيش صلاحيات مباشرة

create or replace function public.road_km(alat double precision, alng double precision,
                                          blat double precision, blng double precision)
returns numeric language plpgsql volatile security definer set search_path = public as $$
declare s public.settings; key text; v numeric; st int; body text; straight numeric;
begin
  key := round(alat::numeric, 4) || ',' || round(alng::numeric, 4) || ';' || round(blat::numeric, 4) || ',' || round(blng::numeric, 4);
  select km into v from public.route_cache where route_cache.k = key and created_at > now() - interval '30 days';
  if v is not null then return v; end if;
  select * into s from public.settings where id = 1;
  if coalesce(s.routing_url, '') = '' then return null; end if;
  begin
    perform extensions.http_set_curlopt('CURLOPT_TIMEOUT_MS', '4000');
    select h.status, h.content into st, body
      from extensions.http_get(s.routing_url || '/route/v1/driving/'
             || round(alng::numeric, 6) || ',' || round(alat::numeric, 6) || ';'
             || round(blng::numeric, 6) || ',' || round(blat::numeric, 6) || '?overview=false') h;
    if st = 200 and (body::jsonb->>'code') = 'Ok' then
      v := round(((body::jsonb->'routes'->0->>'distance')::numeric / 1000), 1);
    end if;
  exception when others then
    v := null;                                   -- الخدمة واقعة أو المكتبة مش متاحة: نرجع للتقدير
  end;
  if v is null or v <= 0 then return null; end if;
  -- حماية من نتيجة غريبة (نقطة اتلزقت في طريق بعيد)
  straight := public.haversine_km(alat, alng, blat, blng)::numeric;
  v := least(greatest(v, round(straight, 1)), round(straight * 2.5 + 1, 1));
  insert into public.route_cache(k, km) values (key, v)
    on conflict (k) do update set km = excluded.km, created_at = now();
  return v;
end $$;

-- السعر: مسافة الشوارع لو متاحة، وإلا خط مستقيم × 1.3. + رسوم الجو لو تنبيه النوة شغال.
create or replace function public.quote_price(p_pickup_lat double precision, p_pickup_lng double precision,
                                              p_dropoff_lat double precision, p_dropoff_lng double precision)
returns table (distance_km numeric, price int, commission int, student_net int)
language plpgsql volatile security definer set search_path = public as $$
#variable_conflict use_column
declare s public.settings; d numeric; b1 numeric; b2 numeric; raw numeric; p int; c int;
begin
  select * into s from public.settings where id = 1;
  d := public.road_km(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  if d is null then
    d := round((public.haversine_km(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng) * s.road_factor)::numeric, 1);
  end if;
  d := greatest(d, 0.5);
  b1 := greatest(s.band1_km, 0);
  b2 := greatest(s.band2_km, b1);
  raw := s.base_fee
       + s.per_km  * least(d, b1)
       + s.per_km2 * greatest(least(d, b2) - b1, 0)
       + s.per_km3 * greatest(d - b2, 0);
  p := (round(raw / 5) * 5)::int;
  p := least(s.max_price, greatest(s.min_price, p));
  if s.weather_alert then p := p + greatest(s.alert_surcharge, 0); end if;   -- رسوم الجو (بتتقسم زي باقي السعر)
  c := round(p * s.commission_pct / 100)::int;
  return query select d, p, c, p - c;
end $$;

-- ---------------------------------------------------------------------
--  4) طريق الطالب الحقيقي: المسافة من نقطة لأقرب جزء من الطريق
-- ---------------------------------------------------------------------
create or replace function public.point_path_km(plat double precision, plng double precision, path jsonb)
returns double precision language plpgsql immutable as $$
declare n int := coalesce(jsonb_array_length(path), 0); best double precision; d double precision; i int;
begin
  if n = 0 then return null; end if;
  if n = 1 then return public.haversine_km(plat, plng, (path->0->>0)::float8, (path->0->>1)::float8); end if;
  for i in 1..n-1 loop
    d := public.point_segment_km(plat, plng, (path->(i-1)->>0)::float8, (path->(i-1)->>1)::float8,
                                              (path->i->>0)::float8, (path->i->>1)::float8);
    if best is null or d < best then best := d; end if;
  end loop;
  return best;
end $$;

create or replace function public.route_fit_km(sp public.student_profiles, plat double precision, plng double precision)
returns double precision language sql immutable as $$
  select case
    when sp.route_path is not null and jsonb_typeof(sp.route_path) = 'array' and jsonb_array_length(sp.route_path) >= 2
      then public.point_path_km(plat, plng, sp.route_path)
    else public.point_segment_km(plat, plng, sp.route_a_lat, sp.route_a_lng, sp.route_b_lat, sp.route_b_lng)
  end;
$$;

-- ---------------------------------------------------------------------
--  5) الطلبات اللي على طريق الطالب (بالطريق الحقيقي)
-- ---------------------------------------------------------------------
drop function if exists public.available_orders();   -- 0011 adds a column: re-running must not fail
create or replace function public.available_orders()
returns table (id uuid, order_no text, sender_name text, pickup_label text, pickup_lat double precision, pickup_lng double precision,
               dropoff_label text, dropoff_lat double precision, dropoff_lng double precision,
               size public.parcel_size, contents text, pickup_at timestamptz, distance_km numeric,
               student_net int, price int, requested boolean)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare sp public.student_profiles;
begin
  sp := public.assert_approved_student();
  if not sp.is_online or sp.route_a_lat is null then return; end if;
  return query
    select o.id, o.order_no, o.sender_name, o.pickup_label, o.pickup_lat, o.pickup_lng,
           o.dropoff_label, o.dropoff_lat, o.dropoff_lng, o.size, o.contents, o.pickup_at, o.distance_km,
           o.student_net, o.price,
           exists (select 1 from public.order_requests r where r.order_id = o.id and r.student_id = sp.id)
    from public.orders o
    where o.status in ('waiting','requested')
      and o.pickup_at > now()
      and public.route_fit_km(sp, o.pickup_lat, o.pickup_lng) <= sp.route_radius_km
      and public.route_fit_km(sp, o.dropoff_lat, o.dropoff_lng) <= sp.route_radius_km
    order by o.pickup_at;
end $$;

-- ---------------------------------------------------------------------
--  6) مشاركة الموقع لايف
-- ---------------------------------------------------------------------
create table if not exists public.order_tracks (
  id         bigserial primary key,
  order_id   uuid not null references public.orders(id) on delete cascade,
  student_id uuid references public.profiles(id) on delete set null,
  lat        double precision not null,
  lng        double precision not null,
  accuracy   real,
  created_at timestamptz not null default now()
);
create index if not exists order_tracks_order_idx on public.order_tracks(order_id, created_at);
alter table public.order_tracks enable row level security;
grant select on public.order_tracks to authenticated;
drop policy if exists tracks_read on public.order_tracks;
create policy tracks_read on public.order_tracks for select to authenticated
  using (public.has_perm('orders.view') or exists (select 1 from public.orders o where o.id = order_id
         and (o.creator_id = auth.uid() or o.student_id = auth.uid())));

-- الطالب بيبعت موقعه كل شوية طول ما عنده طلب شغال (بيتسجل لكل طلب شغال معاه)
create or replace function public.push_location(p_lat double precision, p_lng double precision, p_accuracy real default null)
returns int language plpgsql security definer set search_path = public as $$
declare o record; n int := 0;
begin
  if p_lat is null or p_lng is null or p_lat not between 29.5 and 32.5 or p_lng not between 28.5 and 31.5 then
    raise exception 'BAD_LOCATION';
  end if;
  for o in select id from public.orders where student_id = auth.uid() and status in ('accepted','picked_up') loop
    if not exists (select 1 from public.order_tracks t where t.order_id = o.id and t.created_at > now() - interval '12 seconds') then
      insert into public.order_tracks(order_id, student_id, lat, lng, accuracy) values (o.id, auth.uid(), p_lat, p_lng, p_accuracy);
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;

-- الرحلة كاملة لطلب: صاحب الطلب والطالب والفريق (من وقت القبول)
create or replace function public.order_trail(p_order uuid)
returns table (lat double precision, lng double precision, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  if not (o.creator_id = auth.uid() or o.student_id = auth.uid() or public.has_perm('orders.view')) then raise exception 'NOT_ALLOWED'; end if;
  if o.accepted_at is null then return; end if;
  return query select t.lat, t.lng, t.created_at from public.order_tracks t
    where t.order_id = o.id and t.created_at >= o.accepted_at
      and (o.delivered_at is null or t.created_at <= o.delivered_at + interval '2 minutes')
    order by t.created_at desc limit 600;
end $$;

-- المستلم (من غير حساب): الموقع بيظهر بس بعد ما الطالب يستلم الطرد
create or replace function public.get_tracking_trail(p_token text)
returns table (lat double precision, lng double precision, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select t.lat, t.lng, t.created_at
    from public.order_secrets s join public.orders o on o.id = s.order_id
    join public.order_tracks t on t.order_id = o.id
   where s.tracking_token = p_token and length(p_token) >= 24
     and o.status = 'picked_up' and t.created_at >= o.picked_up_at
   order by t.created_at desc limit 400;
$$;

-- لو الطالب اعتذر، الطلب يرجع للقائمة
create or replace function public.release_order(p_order uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order and student_id = auth.uid() for update;
  if o.id is null or o.status <> 'accepted' then raise exception 'BAD_STATE'; end if;
  update public.orders set status = 'waiting', student_id = null, accepted_at = null where id = o.id;
  perform public.log_event(o.id, 'released', coalesce(p_reason, 'الطالب اعتذر عن الطلب قبل الاستلام'));
end $$;

-- ---------------------------------------------------------------------
--  7) بيانات بطل الطريق لصاحب الطلب (بعد القبول)
-- ---------------------------------------------------------------------
create or replace function public.order_hero(p_order uuid)
returns table (student_id uuid, full_name text, phone text, university text, faculty text, study_year text,
               avatar_path text, deliveries_count int, rating_avg numeric, verified boolean)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare o public.orders; staff boolean;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  staff := public.has_perm('orders.view');
  if not (o.creator_id = auth.uid() or staff) then raise exception 'NOT_ALLOWED'; end if;
  if o.student_id is null or o.status not in ('accepted','picked_up','delivered') then return; end if;
  return query
    select p.id, p.full_name,
           case when staff or o.status in ('accepted','picked_up') then p.phone end,   -- التليفون طول ما الطلب شغال بس
           sp.university, sp.faculty, sp.study_year, sp.avatar_path, sp.deliveries_count, sp.rating_avg,
           sp.verification = 'approved'
      from public.profiles p join public.student_profiles sp on sp.id = p.id
     where p.id = o.student_id;
end $$;

-- صورة شخصية (مخزن خاص): الطالب نفسه، والفريق، وصاحب طلب الطالب ده شغال عليه
insert into storage.buckets (id, name, public) values ('avatars', 'avatars', false) on conflict (id) do nothing;
drop policy if exists "avatars own upload" on storage.objects;
create policy "avatars own upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "avatars own update" on storage.objects;
create policy "avatars own update" on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists "avatars read" on storage.objects;
create policy "avatars read" on storage.objects for select to authenticated
  using (bucket_id = 'avatars' and (
    (storage.foldername(name))[1] = auth.uid()::text
    or public.has_perm('orders.view') or public.has_perm('verify')
    or exists (select 1 from public.orders o where o.student_id::text = (storage.foldername(name))[1]
                 and o.creator_id = auth.uid() and o.status in ('accepted','picked_up','delivered'))));

-- ---------------------------------------------------------------------
--  8) عناوين وعملاء محفوظين
-- ---------------------------------------------------------------------
create table if not exists public.saved_recipients (
  id           bigserial primary key,
  owner_id     uuid not null references public.profiles(id) on delete cascade,
  name         text not null,
  phone        text not null,
  label        text,
  lat          double precision,
  lng          double precision,
  uses         int not null default 1,
  last_used_at timestamptz not null default now(),
  unique (owner_id, phone)
);
create table if not exists public.saved_places (
  id           bigserial primary key,
  owner_id     uuid not null references public.profiles(id) on delete cascade,
  label        text not null,
  lat          double precision not null,
  lng          double precision not null,
  uses         int not null default 1,
  last_used_at timestamptz not null default now(),
  unique (owner_id, label)
);
alter table public.saved_recipients enable row level security;
alter table public.saved_places     enable row level security;
grant select, delete on public.saved_recipients, public.saved_places to authenticated;
drop policy if exists saved_r_own on public.saved_recipients;
create policy saved_r_own on public.saved_recipients for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
drop policy if exists saved_p_own on public.saved_places;
create policy saved_p_own on public.saved_places for all to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());

-- ---------------------------------------------------------------------
--  9) صندوق الضمان
-- ---------------------------------------------------------------------
create table if not exists public.fund_ledger (
  id         bigserial primary key,
  order_id   uuid references public.orders(id) on delete set null,
  issue_id   bigint,
  amount     int not null,                    -- + مساهمة من العمولة، − تعويض
  kind       text not null check (kind in ('contribution','claim','adjustment')),
  note       text,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);
alter table public.fund_ledger enable row level security;
grant select on public.fund_ledger to authenticated;
drop policy if exists fund_read on public.fund_ledger;
create policy fund_read on public.fund_ledger for select to authenticated
  using (public.has_perm('payouts') or public.has_perm('orders.view'));

-- ---------------------------------------------------------------------
--  10) مركز المشاكل
-- ---------------------------------------------------------------------
create table if not exists public.issues (
  id           bigserial primary key,
  order_id     uuid not null references public.orders(id) on delete cascade,
  opened_by    uuid references public.profiles(id),
  opener       text not null check (opener in ('student','sender','recipient','staff')),
  category     text not null default 'other'
               check (category in ('late','damaged','lost','behavior','payment','refused','absent','other')),
  note         text,
  status       text not null default 'open' check (status in ('open','in_progress','resolved','rejected')),
  assignee     uuid references public.profiles(id),
  resolution   text,
  compensation int not null default 0,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  due_at       timestamptz not null default now() + interval '24 hours',
  resolved_at  timestamptz
);
create index if not exists issues_status_idx on public.issues(status, created_at desc);
create index if not exists issues_order_idx on public.issues(order_id);
alter table public.issues enable row level security;
grant select on public.issues to authenticated;
drop policy if exists issues_read on public.issues;
create policy issues_read on public.issues for select to authenticated
  using (public.has_perm('orders.view') or opened_by = auth.uid()
         or exists (select 1 from public.orders o where o.id = order_id and (o.creator_id = auth.uid() or o.student_id = auth.uid())));

create or replace function public._open_issue(p_order uuid, p_opener text, p_category text, p_note text, p_by uuid)
returns bigint language plpgsql security definer set search_path = public as $$
declare iid bigint; cat text;
begin
  cat := case when p_category in ('late','damaged','lost','behavior','payment','refused','absent','other') then p_category else 'other' end;
  insert into public.issues(order_id, opened_by, opener, category, note, due_at)
  values (p_order, p_by, p_opener, cat, left(nullif(trim(p_note), ''), 1000),
          now() + case when cat in ('lost','damaged','refused','absent') then interval '6 hours' else interval '24 hours' end)
  returning id into iid;
  insert into public.order_events(order_id, actor_id, kind, note) values (p_order, p_by, 'issue', left(coalesce(p_note, cat), 500));
  return iid;
end $$;

drop function if exists public.report_issue(uuid, text);
create or replace function public.report_issue(p_order uuid, p_note text, p_category text default 'other')
returns bigint language plpgsql security definer set search_path = public as $$
declare o public.orders; who text;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  who := case when o.student_id = auth.uid() then 'student'
              when o.creator_id = auth.uid() then 'sender'
              when public.has_perm('orders.view') then 'staff' end;
  if who is null then raise exception 'NOT_ALLOWED'; end if;
  return public._open_issue(o.id, who, p_category, p_note, auth.uid());
end $$;

create or replace function public.report_issue_by_token(p_token text, p_category text, p_note text)
returns bigint language plpgsql security definer set search_path = public as $$
declare oid uuid;
begin
  select s.order_id into oid from public.order_secrets s where s.tracking_token = p_token and length(p_token) >= 24;
  if oid is null then raise exception 'NOT_FOUND'; end if;
  if (select count(*) from public.issues where order_id = oid and opener = 'recipient' and created_at > now() - interval '1 hour') >= 3 then
    raise exception 'TOO_MANY';
  end if;
  return public._open_issue(oid, 'recipient', p_category, p_note, null);
end $$;

create or replace function public.admin_update_issue(p_id bigint, p_status text, p_resolution text default null, p_take boolean default false)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_perm('orders.view');
  if p_status not in ('open','in_progress','resolved','rejected') then raise exception 'BAD_STATE'; end if;
  update public.issues set
    status = p_status,
    resolution = coalesce(nullif(trim(p_resolution), ''), resolution),
    assignee = case when p_take then auth.uid() else coalesce(assignee, auth.uid()) end,
    resolved_at = case when p_status in ('resolved','rejected') then now() else null end,
    updated_at = now()
  where id = p_id;
  if not found then raise exception 'NOT_FOUND'; end if;
end $$;

-- تعويض من صندوق الضمان (بحد أقصى قيمة الطرد المعلنة أو حد الطرد اللي من غير قيمة)
create or replace function public.admin_compensate_issue(p_id bigint, p_amount int, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare i public.issues; o public.orders; s public.settings; cap int; bal int;
begin
  if not (public.has_perm('payouts') or public.has_perm('*')) then raise exception 'NO_PERMISSION'; end if;
  select * into i from public.issues where id = p_id for update;
  if i.id is null then raise exception 'NOT_FOUND'; end if;
  if i.compensation > 0 then raise exception 'BAD_STATE'; end if;
  select * into o from public.orders where id = i.order_id;
  select * into s from public.settings where id = 1;
  cap := least(s.fund_max_cover, case when o.declared_value > 0 then o.declared_value else s.fund_undeclared_cover end);
  select coalesce(sum(amount), 0) into bal from public.fund_ledger;
  if p_amount is null or p_amount <= 0 or p_amount > cap or p_amount > bal then raise exception 'BAD_AMOUNT'; end if;
  insert into public.fund_ledger(order_id, issue_id, amount, kind, note, created_by)
  values (o.id, i.id, -p_amount, 'claim', coalesce(nullif(trim(p_note), ''), 'تعويض مشكلة #' || i.id), auth.uid());
  update public.issues set compensation = p_amount, status = 'resolved', resolved_at = now(), updated_at = now(),
         resolution = coalesce(nullif(trim(p_note), ''), resolution, 'اتعوّض من صندوق الضمان'), assignee = coalesce(assignee, auth.uid())
   where id = i.id;
  insert into public.order_events(order_id, actor_id, kind, note) values (o.id, auth.uid(), 'compensated', p_amount || ' ج');
end $$;

-- ---------------------------------------------------------------------
--  11) إنشاء الطلب (المرسل نفسه، أو الفريق بالنيابة عن تاجر من واتساب)
-- ---------------------------------------------------------------------
drop function if exists public.create_order(text, double precision, double precision, text, double precision, double precision,
                                            text, text, public.parcel_size, text, text, timestamptz, text);

create or replace function public._new_order(
  me public.profiles,
  p_pickup_label text, p_pickup_lat double precision, p_pickup_lng double precision,
  p_dropoff_label text, p_dropoff_lat double precision, p_dropoff_lng double precision,
  p_recipient_name text, p_recipient_phone text,
  p_size public.parcel_size, p_contents text, p_notes text,
  p_pickup_at timestamptz, p_payment_reference text,
  p_declared_value int, p_collect_amount int, p_paid boolean, p_staff uuid)
returns table (order_id uuid, order_no text, tracking_token text, price int)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare
  s public.settings; q record; o public.orders; tok text; sender text; handle text;
  paid boolean; decl int; coll int;
begin
  if me.id is null or me.role not in ('merchant','customer') then raise exception 'NOT_ALLOWED'; end if;
  if coalesce(trim(p_contents),'') = '' then raise exception 'CONTENTS_REQUIRED'; end if;
  if coalesce(trim(p_recipient_phone),'') !~ '^01[0-9]{9}$' then raise exception 'BAD_PHONE'; end if;
  if p_pickup_at < now() + interval '15 minutes' then raise exception 'PICKUP_TOO_SOON'; end if;
  if p_pickup_at > now() + interval '7 days' then raise exception 'PICKUP_TOO_FAR'; end if;
  select * into s from public.settings where id = 1;
  select * into q from public.quote_price(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  if q.distance_km > s.max_distance_km then raise exception 'TOO_FAR'; end if;
  if s.weather_alert and s.alert_max_km > 0 and q.distance_km > s.alert_max_km then raise exception 'WEATHER_PAUSE'; end if;

  decl := greatest(0, least(coalesce(p_declared_value, 0), 1000000));
  coll := coalesce(p_collect_amount, 0);
  if coll < 0 or coll > 50000 then raise exception 'BAD_AMOUNT'; end if;

  sender := me.full_name;
  if me.role = 'merchant' then
    select coalesce(store_name, me.full_name), collect_handle into sender, handle from public.merchant_profiles where id = me.id;
  end if;
  if coll > 0 and (me.role <> 'merchant' or coalesce(trim(handle), '') = '') then raise exception 'COLLECT_HANDLE_REQUIRED'; end if;

  paid := coalesce(p_paid, false) or not s.require_payment_confirmation;

  insert into public.orders(creator_id, creator_role, sender_name,
      pickup_label, pickup_lat, pickup_lng, dropoff_label, dropoff_lat, dropoff_lng,
      recipient_name, recipient_phone, size, contents, notes, pickup_at,
      distance_km, price, commission, student_net, status,
      declared_value, collect_amount, collect_handle, collect_status, surcharge, created_by_staff)
  values (me.id, me.role, sender,
      p_pickup_label, p_pickup_lat, p_pickup_lng, p_dropoff_label, p_dropoff_lat, p_dropoff_lng,
      trim(p_recipient_name), trim(p_recipient_phone), p_size, trim(p_contents), nullif(trim(p_notes),''), p_pickup_at,
      q.distance_km, q.price, q.commission, q.student_net,
      case when paid then 'waiting'::public.order_status else 'awaiting_payment'::public.order_status end,
      decl, coll, case when coll > 0 then trim(handle) end, case when coll > 0 then 'pending' else 'none' end,
      case when s.weather_alert then greatest(s.alert_surcharge, 0) else 0 end, p_staff)
  returning * into o;

  tok := replace(gen_random_uuid()::text, '-', '');
  insert into public.order_secrets(order_id, delivery_code, tracking_token)
  values (o.id, lpad((floor(random() * 10000))::int::text, 4, '0'), tok);

  insert into public.payments(order_id, amount, reference, status, confirmed_by, confirmed_at)
  values (o.id, o.price, nullif(trim(p_payment_reference),''),
          case when paid then 'held'::public.payment_status else 'pending'::public.payment_status end,
          case when coalesce(p_paid, false) then p_staff end, case when coalesce(p_paid, false) then now() end);

  insert into public.order_events(order_id, actor_id, kind, note)
  values (o.id, coalesce(p_staff, me.id), 'created',
          case when p_staff is not null then 'الفريق عمل الطلب بالنيابة عن التاجر (واتساب) بسعر ' else 'اتعمل الطلب بسعر ' end || o.price || ' ج');
  if coalesce(p_paid, false) then
    insert into public.order_events(order_id, actor_id, kind, note) values (o.id, p_staff, 'payment_confirmed', 'الفريق أكد الدفع والفلوس محجوزة');
  end if;

  -- عملاء وأماكن محفوظة (للطلب الجاي بضغطة)
  insert into public.saved_recipients(owner_id, name, phone, label, lat, lng)
  values (me.id, trim(p_recipient_name), trim(p_recipient_phone), p_dropoff_label, p_dropoff_lat, p_dropoff_lng)
  on conflict (owner_id, phone) do update set name = excluded.name, label = excluded.label, lat = excluded.lat, lng = excluded.lng,
     uses = saved_recipients.uses + 1, last_used_at = now();
  if coalesce(trim(p_pickup_label), '') <> '' then
    insert into public.saved_places(owner_id, label, lat, lng) values (me.id, trim(p_pickup_label), p_pickup_lat, p_pickup_lng)
    on conflict (owner_id, label) do update set lat = excluded.lat, lng = excluded.lng, uses = saved_places.uses + 1, last_used_at = now();
  end if;

  return query select o.id, o.order_no, tok, o.price;
end $$;

create or replace function public.create_order(
  p_pickup_label text, p_pickup_lat double precision, p_pickup_lng double precision,
  p_dropoff_label text, p_dropoff_lat double precision, p_dropoff_lng double precision,
  p_recipient_name text, p_recipient_phone text,
  p_size public.parcel_size, p_contents text, p_notes text,
  p_pickup_at timestamptz, p_payment_reference text,
  p_declared_value int default 0, p_collect_amount int default 0)
returns table (order_id uuid, order_no text, tracking_token text, price int)
language plpgsql security definer set search_path = public as $$
declare me public.profiles;
begin
  select * into me from public.profiles where id = auth.uid();
  return query select * from public._new_order(me, p_pickup_label, p_pickup_lat, p_pickup_lng,
    p_dropoff_label, p_dropoff_lat, p_dropoff_lng, p_recipient_name, p_recipient_phone, p_size, p_contents, p_notes,
    p_pickup_at, p_payment_reference, p_declared_value, p_collect_amount, false, null);
end $$;

-- الفريق بيعمل الطلب بالنيابة عن تاجر (الطلبات اللي جاية على واتساب)
create or replace function public.admin_create_order(
  p_merchant uuid,
  p_pickup_label text, p_pickup_lat double precision, p_pickup_lng double precision,
  p_dropoff_label text, p_dropoff_lat double precision, p_dropoff_lng double precision,
  p_recipient_name text, p_recipient_phone text,
  p_size public.parcel_size, p_contents text, p_notes text,
  p_pickup_at timestamptz, p_payment_reference text,
  p_declared_value int default 0, p_collect_amount int default 0, p_paid boolean default false)
returns table (order_id uuid, order_no text, tracking_token text, price int)
language plpgsql security definer set search_path = public as $$
declare me public.profiles;
begin
  perform public.assert_perm('orders.manage');
  if coalesce(p_paid, false) and not (public.has_perm('payments.confirm') or public.has_perm('*')) then
    raise exception 'NO_PERMISSION';
  end if;
  select * into me from public.profiles where id = p_merchant and role = 'merchant';
  if me.id is null then raise exception 'NOT_FOUND'; end if;
  return query select * from public._new_order(me, p_pickup_label, p_pickup_lat, p_pickup_lng,
    p_dropoff_label, p_dropoff_lat, p_dropoff_lng, p_recipient_name, p_recipient_phone, p_size, p_contents, p_notes,
    p_pickup_at, p_payment_reference, p_declared_value, p_collect_amount, p_paid, auth.uid());
end $$;

-- ---------------------------------------------------------------------
--  12) تحصيل ثمن المنتج بالتحويل
-- ---------------------------------------------------------------------
-- المستلم بيقول "حوّلت" من لينك التتبع
create or replace function public.claim_collect_by_token(p_token text, p_ref text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select o2.* into o from public.orders o2 join public.order_secrets s on s.order_id = o2.id
   where s.tracking_token = p_token and length(p_token) >= 24 for update of o2;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  if o.collect_amount <= 0 or o.collect_status not in ('pending','claimed') or o.status not in ('accepted','picked_up') then
    raise exception 'BAD_STATE';
  end if;
  update public.orders set collect_status = 'claimed', collect_claimed_at = now(),
         collect_ref = coalesce(nullif(left(trim(p_ref), 80), ''), collect_ref) where id = o.id;
  insert into public.order_events(order_id, kind, note) values (o.id, 'collect_claimed', 'المستلم قال إنه حوّل ' || o.collect_amount || ' ج');
end $$;

-- التاجر (أو الفريق) بيأكد إن ثمن المنتج وصل، فكود التسليم يظهر للمستلم
create or replace function public.confirm_collect(p_order uuid)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order for update;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  if not (o.creator_id = auth.uid() or public.has_perm('orders.manage')) then raise exception 'NOT_ALLOWED'; end if;
  if o.collect_amount <= 0 or o.collect_status not in ('pending','claimed') then raise exception 'BAD_STATE'; end if;
  update public.orders set collect_status = 'confirmed', collect_confirmed_at = now() where id = o.id;
  perform public.log_event(o.id, 'collect_confirmed', 'التاجر أكد إن ثمن المنتج وصل (' || o.collect_amount || ' ج)');
end $$;

-- ---------------------------------------------------------------------
--  13) التتبع العام (المستلم): + الموقع لايف + التحصيل + بيانات بسيطة عن الطالب
-- ---------------------------------------------------------------------
drop function if exists public.get_tracking(text);
create or replace function public.get_tracking(p_token text)
returns table (order_no text, status public.order_status, sender_name text,
               pickup_label text, pickup_lat double precision, pickup_lng double precision,
               dropoff_label text, dropoff_lat double precision, dropoff_lng double precision,
               recipient_name text, pickup_at timestamptz, created_at timestamptz, accepted_at timestamptz,
               picked_up_at timestamptz, delivered_at timestamptz, student_first_name text, student_faculty text,
               student_deliveries int, delivery_code text, rated boolean,
               collect_amount int, collect_handle text, collect_status text,
               hero_lat double precision, hero_lng double precision, hero_seen_at timestamptz, open_issue boolean)
language sql stable security definer set search_path = public as $$
  select o.order_no, o.status, o.sender_name, o.pickup_label, o.pickup_lat, o.pickup_lng,
         o.dropoff_label, o.dropoff_lat, o.dropoff_lng, o.recipient_name, o.pickup_at, o.created_at,
         o.accepted_at, o.picked_up_at, o.delivered_at,
         split_part(p.full_name, ' ', 1), sp.faculty, sp.deliveries_count,
         case when o.status in ('delivered','cancelled','expired') then null
              when o.collect_amount > 0 and o.collect_status <> 'confirmed' then null
              else s.delivery_code end,
         exists (select 1 from public.ratings r where r.order_id = o.id and r.rater_kind = 'recipient'),
         o.collect_amount, o.collect_handle, o.collect_status,
         lt.lat, lt.lng, lt.created_at,
         exists (select 1 from public.issues i where i.order_id = o.id and i.opener = 'recipient' and i.status in ('open','in_progress'))
  from public.order_secrets s
  join public.orders o on o.id = s.order_id
  left join public.profiles p on p.id = o.student_id
  left join public.student_profiles sp on sp.id = o.student_id
  left join lateral (select t.lat, t.lng, t.created_at from public.order_tracks t
                      where t.order_id = o.id and o.status = 'picked_up' and t.created_at >= o.picked_up_at
                      order by t.created_at desc limit 1) lt on true
  where s.tracking_token = p_token and length(p_token) >= 24;
$$;

-- ---------------------------------------------------------------------
--  14) دعوة صحاب (سلسلة مفتوحة)
--   أ يدعو ب: لما ب يكمّل N توصيلات، ب يكسب bonus، وأ يكسب bonus.
--   وكل اللي فوق أ في السلسلة يكسبوا upline_bonus (لحد max_depth، و0 = مفتوحة).
--   المكافأة بتتحسب مرة واحدة بس لكل طالب، وبعد توصيلات حقيقية اتسلّمت بالكود.
-- ---------------------------------------------------------------------
create or replace function public._pay_referrals(p_student uuid)
returns int language plpgsql security definer set search_path = public as $$
declare s public.settings; sp public.student_profiles; cur uuid; depth int := 1; amt int; paid int := 0; seen uuid[];
begin
  select * into s from public.settings where id = 1;
  select * into sp from public.student_profiles where id = p_student for update;
  if sp.id is null or sp.referral_rewarded or sp.referred_by is null or sp.deliveries_count < s.referral_min_deliveries then
    return 0;
  end if;
  update public.student_profiles set referral_rewarded = true where id = p_student;
  if s.referral_bonus > 0 then
    insert into public.ledger(student_id, amount, kind, note) values (p_student, s.referral_bonus, 'bonus', 'مكافأة دعوة: كمّلت ' || s.referral_min_deliveries || ' توصيلات');
    paid := paid + s.referral_bonus;
  end if;
  seen := array[p_student];
  cur := sp.referred_by;
  while cur is not null and not (cur = any(seen)) and depth <= 100 and (s.referral_max_depth = 0 or depth <= s.referral_max_depth) loop
    amt := case when depth = 1 then s.referral_bonus else s.referral_upline_bonus end;
    if amt > 0 then
      insert into public.ledger(student_id, amount, kind, note)
      values (cur, amt, 'bonus', case when depth = 1 then 'مكافأة دعوة: صاحبك كمّل ' || s.referral_min_deliveries || ' توصيلات'
                                      else 'مكافأة سلسلة الدعوات (المستوى ' || depth || ')' end);
      paid := paid + amt;
    end if;
    seen := seen || cur;
    select referred_by into cur from public.student_profiles where id = cur;
    depth := depth + 1;
  end loop;
  return paid;
end $$;

-- لو الطالب نسي يكتب الكود وهو بيسجّل: يقدر يضيفه قبل أول توصيلة
create or replace function public.set_referrer(p_code text)
returns void language plpgsql security definer set search_path = public as $$
declare sp public.student_profiles; ref uuid; cur uuid; hops int := 0;
begin
  select * into sp from public.student_profiles where id = auth.uid() for update;
  if sp.id is null then raise exception 'NOT_STUDENT'; end if;
  if sp.referred_by is not null then raise exception 'ALREADY_REFERRED'; end if;
  if sp.deliveries_count > 0 then raise exception 'TOO_LATE'; end if;
  select id into ref from public.student_profiles where ref_code = upper(trim(p_code));
  if ref is null then raise exception 'BAD_CODE'; end if;
  if ref = sp.id then raise exception 'SELF_REFERRAL'; end if;
  cur := ref;                                         -- ممنوع الدواير (أ دعا ب، وب يدعي أ)
  while cur is not null and hops < 200 loop
    if cur = sp.id then raise exception 'SELF_REFERRAL'; end if;
    select referred_by into cur from public.student_profiles where id = cur;
    hops := hops + 1;
  end loop;
  update public.student_profiles set referred_by = ref where id = sp.id;
end $$;

create or replace function public.my_referrals()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare sp public.student_profiles; s public.settings; r jsonb;
begin
  select * into sp from public.student_profiles where id = auth.uid();
  if sp.id is null then raise exception 'NOT_STUDENT'; end if;
  select * into s from public.settings where id = 1;
  with recursive tree as (
    select id, 1 as lvl, array[id] as path from public.student_profiles where referred_by = sp.id
    union all
    select c.id, t.lvl + 1, t.path || c.id from public.student_profiles c join tree t on c.referred_by = t.id
     where not c.id = any(t.path) and t.lvl < 100
  )
  select jsonb_build_object(
    'code', sp.ref_code,
    'referred_by', (select split_part(p.full_name, ' ', 1) from public.profiles p where p.id = sp.referred_by),
    'can_set', sp.referred_by is null and sp.deliveries_count = 0,
    'direct', (select count(*) from tree where lvl = 1),
    'direct_done', (select count(*) from tree t join public.student_profiles x on x.id = t.id where t.lvl = 1 and x.referral_rewarded),
    'network', (select count(*) from tree),
    'network_done', (select count(*) from tree t join public.student_profiles x on x.id = t.id where x.referral_rewarded),
    'earned', (select coalesce(sum(amount), 0) from public.ledger where student_id = sp.id and kind = 'bonus'),
    'bonus', s.referral_bonus, 'upline', s.referral_upline_bonus, 'min', s.referral_min_deliveries,
    'max_depth', s.referral_max_depth, 'my_progress', sp.deliveries_count, 'my_rewarded', sp.referral_rewarded
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
--  15) الملخص الأسبوعي والهدف (الأسبوع من السبت للجمعة بتوقيت مصر)
-- ---------------------------------------------------------------------
create or replace function public.my_week()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare sp public.student_profiles; today date; ws date; t0 timestamptz; t1 timestamptz; r jsonb;
begin
  select * into sp from public.student_profiles where id = auth.uid();
  if sp.id is null then raise exception 'NOT_STUDENT'; end if;
  today := (now() at time zone 'Africa/Cairo')::date;
  ws := today - ((extract(dow from today)::int + 1) % 7);            -- السبت
  t0 := ws::timestamp at time zone 'Africa/Cairo';
  t1 := (ws - 7)::timestamp at time zone 'Africa/Cairo';
  select jsonb_build_object(
    'week_start', ws, 'goal', sp.weekly_goal,
    'earned', (select coalesce(sum(amount), 0) from public.ledger where student_id = sp.id and kind in ('earning','bonus') and created_at >= t0),
    'deliveries', (select count(*) from public.orders where student_id = sp.id and status = 'delivered' and delivered_at >= t0),
    'rating', (select round(avg(stars)::numeric, 1) from public.ratings where ratee_id = sp.id and created_at >= t0),
    'last_earned', (select coalesce(sum(amount), 0) from public.ledger where student_id = sp.id and kind in ('earning','bonus') and created_at >= t1 and created_at < t0),
    'last_deliveries', (select count(*) from public.orders where student_id = sp.id and status = 'delivered' and delivered_at >= t1 and delivered_at < t0),
    'last_rating', (select round(avg(stars)::numeric, 1) from public.ratings where ratee_id = sp.id and created_at >= t1 and created_at < t0),
    'total_deliveries', sp.deliveries_count
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
--  16) التسليم: تحصيل لازم يتأكد + مساهمة الصندوق + مكافآت الدعوة
-- ---------------------------------------------------------------------
create or replace function public.complete_delivery(p_order uuid, p_code text)
returns int language plpgsql security definer set search_path = public as $$
declare o public.orders; sec public.order_secrets; s public.settings;
begin
  select * into o from public.orders where id = p_order and student_id = auth.uid() for update;
  if o.id is null or o.status <> 'picked_up' then raise exception 'BAD_STATE'; end if;
  if o.collect_amount > 0 and o.collect_status <> 'confirmed' then raise exception 'COLLECT_PENDING'; end if;
  select * into sec from public.order_secrets where order_id = o.id for update;
  if sec.failed_attempts >= 5 then raise exception 'CODE_LOCKED'; end if;
  if trim(p_code) <> sec.delivery_code then
    update public.order_secrets set failed_attempts = failed_attempts + 1 where order_id = o.id;
    perform public.log_event(o.id, 'code_failed', 'كود غلط');
    return -1;
  end if;
  select * into s from public.settings where id = 1;
  update public.orders set status = 'delivered', delivered_at = now(), closed_at = now() where id = o.id;
  update public.payments set status = 'released' where order_id = o.id;
  insert into public.ledger(student_id, order_id, amount, kind, note)
  values (o.student_id, o.id, o.student_net, 'earning', o.order_no);
  update public.student_profiles set deliveries_count = deliveries_count + 1 where id = o.student_id;
  if s.fund_per_order > 0 and o.commission > 0 then
    insert into public.fund_ledger(order_id, amount, kind, note)
    values (o.id, least(s.fund_per_order, o.commission), 'contribution', o.order_no);
  end if;
  perform public._pay_referrals(o.student_id);
  perform public.log_event(o.id, 'delivered', 'اتسلّم بالكود');
  return o.student_net;
end $$;

-- ---------------------------------------------------------------------
--  17) التوزيع الأذكى
--   الدرجة من 100: قرب الطلب من طريق الطالب 40، التقييم 25، الخبرة 15، الطلبات اللي معاه 10، الالتزام 10
-- ---------------------------------------------------------------------
create or replace function public.dispatch_score(p_order uuid, p_student uuid)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare o public.orders; sp public.student_profiles; f1 double precision; f2 double precision; fit numeric; act int; rel int;
begin
  select * into o from public.orders where id = p_order;
  select * into sp from public.student_profiles where id = p_student;
  if o.id is null or sp.id is null then return 0; end if;
  if sp.route_a_lat is null then fit := 0;
  else
    f1 := public.route_fit_km(sp, o.pickup_lat, o.pickup_lng);
    f2 := public.route_fit_km(sp, o.dropoff_lat, o.dropoff_lng);
    fit := greatest(0, 1 - greatest(f1, f2) / greatest(sp.route_radius_km, 0.3))::numeric;
  end if;
  select count(*) into act from public.orders where student_id = p_student and status in ('accepted','picked_up');
  select count(*) into rel from public.order_events e where e.actor_id = p_student and e.kind = 'released' and e.created_at > now() - interval '30 days';
  return round(40 * fit
             + 25 * (least(sp.rating_avg, 5) / 5)
             + 15 * (least(sp.deliveries_count, 50) / 50.0)
             + 10 * (case when act = 0 then 1 when act = 1 then 0.5 else 0 end)
             + 10 * (1 - least(rel, 3) / 3.0), 1);
end $$;

create or replace function public.accept_order(p_order uuid)
returns text language plpgsql security definer set search_path = public as $$
declare sp public.student_profiles; s public.settings; o public.orders; active int;
begin
  sp := public.assert_approved_student();
  if not sp.is_online then raise exception 'OFFLINE'; end if;
  select * into s from public.settings where id = 1;
  select count(*) into active from public.orders where student_id = sp.id and status in ('accepted','picked_up');
  if active >= s.max_active_per_student then raise exception 'TOO_MANY_ACTIVE'; end if;

  select * into o from public.orders where id = p_order for update;
  if o.id is null or o.status not in ('waiting','requested') or o.pickup_at <= now() then raise exception 'ORDER_TAKEN'; end if;

  if s.dispatch_mode in ('ops','smart') then
    insert into public.order_requests(order_id, student_id) values (o.id, sp.id) on conflict do nothing;
    update public.orders set status = 'requested' where id = o.id and status = 'waiting';
    perform public.log_event(o.id, 'requested',
      case when s.dispatch_mode = 'smart' then 'طالب طلب الطلب، والسيستم هيختار الأنسب' else 'طالب طلب الطلب ومستني توزيع الفريق' end);
    return 'requested';
  end if;

  update public.orders set status = 'accepted', student_id = sp.id, accepted_at = now() where id = o.id;
  perform public.log_event(o.id, 'accepted', 'طالب قبل الطلب');
  return 'accepted';
end $$;

-- في وضع "الأنسب": بعد smart_wait_min دقيقة من أول طلب (أو لو الاستلام خلال 45 دقيقة) السيستم بيختار أعلى درجة
create or replace function public.smart_dispatch_run()
returns int language plpgsql security definer set search_path = public as $$
declare s public.settings; o record; first_req timestamptz; best uuid; sc numeric; n int := 0;
begin
  select * into s from public.settings where id = 1;
  if s.dispatch_mode <> 'smart' then return 0; end if;
  for o in select * from public.orders where status = 'requested' and pickup_at > now() for update skip locked loop
    select min(created_at) into first_req from public.order_requests where order_id = o.id;
    if first_req is null then continue; end if;
    if first_req + make_interval(mins => greatest(s.smart_wait_min, 0)) > now() and o.pickup_at > now() + interval '45 minutes' then
      continue;
    end if;
    select r.student_id, public.dispatch_score(o.id, r.student_id) into best, sc
      from public.order_requests r join public.student_profiles sp on sp.id = r.student_id
     where r.order_id = o.id and sp.verification = 'approved'
       and (select count(*) from public.orders x where x.student_id = r.student_id and x.status in ('accepted','picked_up')) < s.max_active_per_student
     order by 2 desc, r.created_at limit 1;
    if best is null then continue; end if;
    update public.orders set status = 'accepted', student_id = best, accepted_at = now() where id = o.id;
    delete from public.order_requests where order_id = o.id;
    insert into public.order_events(order_id, kind, note) values (o.id, 'assigned', 'السيستم اختار الأنسب (درجة ' || sc || ' من 100)');
    n := n + 1;
  end loop;
  return n;
end $$;

-- شغل دوري خفيف: أي حد داخل التطبيق بيشغّله (أو pg_cron كل دقيقة)
create or replace function public.run_housekeeping()
returns jsonb language plpgsql security definer set search_path = public as $$
declare e int; a int;
begin
  e := public.expire_overdue();
  a := public.smart_dispatch_run();
  return jsonb_build_object('expired', e, 'assigned', a);
end $$;

-- المرشحين لطلب مترتبين بالدرجة (للفريق)
create or replace function public.admin_candidates(p_order uuid)
returns table (student_id uuid, full_name text, score numeric, fit_km numeric, requested boolean, online boolean,
               rating numeric, deliveries int, active int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare o public.orders;
begin
  perform public.assert_perm('orders.view');
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  return query
    select c.* from (
      select sp.id as sid, p.full_name as fname, public.dispatch_score(o.id, sp.id) as sc,
             case when sp.route_a_lat is null then null
                  else round(greatest(public.route_fit_km(sp, o.pickup_lat, o.pickup_lng), public.route_fit_km(sp, o.dropoff_lat, o.dropoff_lng))::numeric, 1) end as fk,
             exists (select 1 from public.order_requests r where r.order_id = o.id and r.student_id = sp.id) as req,
             sp.is_online as onl, sp.rating_avg as rt, sp.deliveries_count as dc,
             (select count(*)::int from public.orders x where x.student_id = sp.id and x.status in ('accepted','picked_up')) as act
        from public.student_profiles sp join public.profiles p on p.id = sp.id
       where sp.verification = 'approved'
    ) c
    order by c.req desc, c.sc desc
    limit 30;
end $$;

-- ---------------------------------------------------------------------
--  18) تنبيه النوة والجو
-- ---------------------------------------------------------------------
create or replace function public.admin_set_weather(p_on boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.has_perm('orders.manage') or public.has_perm('settings')) then raise exception 'NO_PERMISSION'; end if;
  update public.settings set weather_alert = coalesce(p_on, false),
         weather_note = case when p_on then coalesce(nullif(trim(p_note), ''), weather_note) else weather_note end,
         updated_at = now() where id = 1;
end $$;

-- ---------------------------------------------------------------------
--  19) خريطة الطلبات قصاد طرق الطلبة (للفريق)
-- ---------------------------------------------------------------------
create or replace function public.admin_map_data(p_days int default 7)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  perform public.assert_perm('orders.view');
  with st as (
    select sp.id, sp.is_online, sp.route_radius_km, sp.route_a_lat, sp.route_a_lng, sp.route_b_lat, sp.route_b_lng,
           sp.route_a_label, sp.route_b_label, sp.route_path, p.full_name
      from public.student_profiles sp join public.profiles p on p.id = sp.id
     where sp.verification = 'approved' and sp.route_a_lat is not null and sp.route_b_lat is not null
  ),
  ord as (
    select o.* from public.orders o
     where o.created_at > now() - make_interval(days => greatest(p_days, 1))
        or o.status in ('awaiting_payment','waiting','requested','accepted','picked_up')
  )
  select jsonb_build_object(
    'students', coalesce((select jsonb_agg(jsonb_build_object(
        'id', st.id, 'name', st.full_name, 'online', st.is_online, 'radius', st.route_radius_km,
        'a', jsonb_build_array(st.route_a_lat, st.route_a_lng), 'b', jsonb_build_array(st.route_b_lat, st.route_b_lng),
        'a_label', st.route_a_label, 'b_label', st.route_b_label, 'path', st.route_path,
        'active', (select count(*) from public.orders x where x.student_id = st.id and x.status in ('accepted','picked_up'))))
      from st), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'no', o.order_no, 'status', o.status, 'price', o.price, 'created_at', o.created_at, 'pickup_at', o.pickup_at,
        'pickup', jsonb_build_array(o.pickup_lat, o.pickup_lng), 'dropoff', jsonb_build_array(o.dropoff_lat, o.dropoff_lng),
        'pickup_label', o.pickup_label, 'dropoff_label', o.dropoff_label,
        'fit_all', (select count(*) from public.student_profiles x
                     where x.verification = 'approved' and x.route_a_lat is not null and x.route_b_lat is not null
                       and public.route_fit_km(x, o.pickup_lat, o.pickup_lng) <= x.route_radius_km
                       and public.route_fit_km(x, o.dropoff_lat, o.dropoff_lng) <= x.route_radius_km),
        'fit_online', (select count(*) from public.student_profiles x
                     where x.verification = 'approved' and x.is_online and x.route_a_lat is not null and x.route_b_lat is not null
                       and public.route_fit_km(x, o.pickup_lat, o.pickup_lng) <= x.route_radius_km
                       and public.route_fit_km(x, o.dropoff_lat, o.dropoff_lng) <= x.route_radius_km),
        'hero', (select jsonb_build_array(t.lat, t.lng, t.created_at) from public.order_tracks t
                  where t.order_id = o.id and o.status in ('accepted','picked_up') and t.created_at > now() - interval '15 minutes'
                  order by t.created_at desc limit 1)))
      from ord o), '[]'::jsonb)
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
--  20) مؤشرات إضافية (مجمّعة، من غير بيانات شخصية)
-- ---------------------------------------------------------------------
create or replace function public.admin_kpis_extra()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('dashboard') and not public.has_perm('*') then raise exception 'NO_PERMISSION'; end if;
  return jsonb_build_object(
    'fund_balance',     (select coalesce(sum(amount), 0) from public.fund_ledger),
    'fund_claims',      (select coalesce(-sum(amount), 0) from public.fund_ledger where kind = 'claim'),
    'referral_paid',    (select coalesce(sum(amount), 0) from public.ledger where kind = 'bonus'),
    'referred_students',(select count(*) from public.student_profiles where referred_by is not null),
    'referral_done',    (select count(*) from public.student_profiles where referral_rewarded),
    'issues_open',      (select count(*) from public.issues where status in ('open','in_progress')),
    'issues_overdue',   (select count(*) from public.issues where status in ('open','in_progress') and due_at < now()),
    'collect_orders',   (select count(*) from public.orders where collect_amount > 0),
    'collect_pending',  (select count(*) from public.orders where collect_amount > 0 and collect_status in ('pending','claimed') and status in ('accepted','picked_up')),
    'weather_alert',    (select weather_alert from public.settings where id = 1),
    'staff_orders',     (select count(*) from public.orders where created_by_staff is not null)
  );
end $$;

-- ---------------------------------------------------------------------
--  21) حفظ الإعدادات (كل الحقول)
-- ---------------------------------------------------------------------
create or replace function public.admin_update_settings(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_perm('settings');
  update public.settings set
    dispatch_mode    = coalesce(p->>'dispatch_mode', dispatch_mode),
    commission_pct   = coalesce((p->>'commission_pct')::numeric, commission_pct),
    min_price        = coalesce((p->>'min_price')::int, min_price),
    max_price        = coalesce((p->>'max_price')::int, max_price),
    base_fee         = coalesce((p->>'base_fee')::numeric, base_fee),
    per_km           = coalesce((p->>'per_km')::numeric, per_km),
    band1_km         = coalesce((p->>'band1_km')::numeric, band1_km),
    band2_km         = coalesce((p->>'band2_km')::numeric, band2_km),
    per_km2          = coalesce((p->>'per_km2')::numeric, per_km2),
    per_km3          = coalesce((p->>'per_km3')::numeric, per_km3),
    payout_threshold = coalesce((p->>'payout_threshold')::int, payout_threshold),
    instapay_handle  = coalesce(p->>'instapay_handle', instapay_handle),
    require_payment_confirmation = coalesce((p->>'require_payment_confirmation')::boolean, require_payment_confirmation),
    pilot_start      = coalesce((p->>'pilot_start')::date, pilot_start),
    pilot_days       = coalesce((p->>'pilot_days')::int, pilot_days),
    target_merchants = coalesce((p->>'target_merchants')::int, target_merchants),
    target_reorders  = coalesce((p->>'target_reorders')::int, target_reorders),
    target_students  = coalesce((p->>'target_students')::int, target_students),
    target_success   = coalesce((p->>'target_success')::int, target_success),
    max_distance_km  = coalesce((p->>'max_distance_km')::numeric, max_distance_km),
    routing_url      = coalesce(p->>'routing_url', routing_url),
    ops_whatsapp     = case when p ? 'ops_whatsapp' then nullif(regexp_replace(coalesce(p->>'ops_whatsapp', ''), '\D', '', 'g'), '') else ops_whatsapp end,
    smart_wait_min   = coalesce((p->>'smart_wait_min')::int, smart_wait_min),
    alert_max_km     = coalesce((p->>'alert_max_km')::numeric, alert_max_km),
    alert_surcharge  = coalesce((p->>'alert_surcharge')::int, alert_surcharge),
    fund_per_order   = coalesce((p->>'fund_per_order')::int, fund_per_order),
    fund_max_cover   = coalesce((p->>'fund_max_cover')::int, fund_max_cover),
    fund_undeclared_cover   = coalesce((p->>'fund_undeclared_cover')::int, fund_undeclared_cover),
    referral_bonus          = coalesce((p->>'referral_bonus')::int, referral_bonus),
    referral_upline_bonus   = coalesce((p->>'referral_upline_bonus')::int, referral_upline_bonus),
    referral_min_deliveries = coalesce((p->>'referral_min_deliveries')::int, referral_min_deliveries),
    referral_max_depth      = coalesce((p->>'referral_max_depth')::int, referral_max_depth),
    updated_at = now()
  where id = 1;
end $$;

-- ---------------------------------------------------------------------
--  22) التحديث اللحظي + الصلاحيات
-- ---------------------------------------------------------------------
do $$ begin
  alter publication supabase_realtime add table public.order_tracks;
exception when duplicate_object then null; when undefined_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.issues;
exception when duplicate_object then null; when undefined_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.ledger;
exception when duplicate_object then null; when undefined_object then null; end $$;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
-- دوال داخلية: محدش يناديها من التطبيق
revoke execute on function public._new_order(public.profiles, text, double precision, double precision, text, double precision, double precision,
  text, text, public.parcel_size, text, text, timestamptz, text, int, int, boolean, uuid) from authenticated;
revoke execute on function public._pay_referrals(uuid) from authenticated;
revoke execute on function public._open_issue(uuid, text, text, text, uuid) from authenticated;
revoke execute on function public.road_km(double precision, double precision, double precision, double precision) from authenticated;
-- صفحة التتبع العامة (المستلم من غير حساب)
grant execute on function public.get_tracking(text) to anon;
grant execute on function public.rate_by_token(text, int, text) to anon;
grant execute on function public.get_tracking_trail(text) to anon;
grant execute on function public.claim_collect_by_token(text, text) to anon;
grant execute on function public.report_issue_by_token(text, text, text) to anon;
grant execute on function public.in_service_area(double precision, double precision) to anon, authenticated;

-- #####################################################################
-- ##  0011_nearby_and_no_collect.sql
-- #####################################################################

-- =====================================================================
--  0011
--   (1) إلغاء تحصيل ثمن المنتج بالكامل: التطبيق مالوش دعوة بثمن المنتج خالص
--   (2) الطالب يختار بيشوف طلبات فين:
--       "على طريقي"  = حوالين طريقه اليومي (زي الأول)
--       "حواليا دلوقتي" = الطلبات اللي الاستلام بتاعها قريب من مكانه الحالي (GPS)
--       والمسافة بقت مفتوحة (من نص كيلو لـ 5 كم) بدل 3 اختيارات
--  شغّله بعد 0010. آمن لو اتشغّل أكتر من مرة.
-- =====================================================================

-- ---------------------------------------------------------------------
--  (1) إلغاء التحصيل
-- ---------------------------------------------------------------------
drop function if exists public.claim_collect_by_token(text, text);
drop function if exists public.confirm_collect(uuid);
drop function if exists public.create_order(text, double precision, double precision, text, double precision, double precision,
  text, text, public.parcel_size, text, text, timestamptz, text, int, int);
drop function if exists public.admin_create_order(uuid, text, double precision, double precision, text, double precision, double precision,
  text, text, public.parcel_size, text, text, timestamptz, text, int, int, boolean);
drop function if exists public._new_order(public.profiles, text, double precision, double precision, text, double precision, double precision,
  text, text, public.parcel_size, text, text, timestamptz, text, int, int, boolean, uuid);

create or replace function public._new_order(
  me public.profiles,
  p_pickup_label text, p_pickup_lat double precision, p_pickup_lng double precision,
  p_dropoff_label text, p_dropoff_lat double precision, p_dropoff_lng double precision,
  p_recipient_name text, p_recipient_phone text,
  p_size public.parcel_size, p_contents text, p_notes text,
  p_pickup_at timestamptz, p_payment_reference text,
  p_declared_value int, p_paid boolean, p_staff uuid)
returns table (order_id uuid, order_no text, tracking_token text, price int)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare s public.settings; q record; o public.orders; tok text; sender text; paid boolean; decl int;
begin
  if me.id is null or me.role not in ('merchant','customer') then raise exception 'NOT_ALLOWED'; end if;
  if coalesce(trim(p_contents),'') = '' then raise exception 'CONTENTS_REQUIRED'; end if;
  if coalesce(trim(p_recipient_phone),'') !~ '^01[0-9]{9}$' then raise exception 'BAD_PHONE'; end if;
  if p_pickup_at < now() + interval '15 minutes' then raise exception 'PICKUP_TOO_SOON'; end if;
  if p_pickup_at > now() + interval '7 days' then raise exception 'PICKUP_TOO_FAR'; end if;
  select * into s from public.settings where id = 1;
  select * into q from public.quote_price(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  if q.distance_km > s.max_distance_km then raise exception 'TOO_FAR'; end if;
  if s.weather_alert and s.alert_max_km > 0 and q.distance_km > s.alert_max_km then raise exception 'WEATHER_PAUSE'; end if;
  decl := greatest(0, least(coalesce(p_declared_value, 0), 1000000));

  sender := me.full_name;
  if me.role = 'merchant' then
    select coalesce(store_name, me.full_name) into sender from public.merchant_profiles where id = me.id;
  end if;
  paid := coalesce(p_paid, false) or not s.require_payment_confirmation;

  insert into public.orders(creator_id, creator_role, sender_name,
      pickup_label, pickup_lat, pickup_lng, dropoff_label, dropoff_lat, dropoff_lng,
      recipient_name, recipient_phone, size, contents, notes, pickup_at,
      distance_km, price, commission, student_net, status, declared_value, surcharge, created_by_staff)
  values (me.id, me.role, sender,
      p_pickup_label, p_pickup_lat, p_pickup_lng, p_dropoff_label, p_dropoff_lat, p_dropoff_lng,
      trim(p_recipient_name), trim(p_recipient_phone), p_size, trim(p_contents), nullif(trim(p_notes),''), p_pickup_at,
      q.distance_km, q.price, q.commission, q.student_net,
      case when paid then 'waiting'::public.order_status else 'awaiting_payment'::public.order_status end,
      decl, case when s.weather_alert then greatest(s.alert_surcharge, 0) else 0 end, p_staff)
  returning * into o;

  tok := replace(gen_random_uuid()::text, '-', '');
  insert into public.order_secrets(order_id, delivery_code, tracking_token)
  values (o.id, lpad((floor(random() * 10000))::int::text, 4, '0'), tok);

  insert into public.payments(order_id, amount, reference, status, confirmed_by, confirmed_at)
  values (o.id, o.price, nullif(trim(p_payment_reference),''),
          case when paid then 'held'::public.payment_status else 'pending'::public.payment_status end,
          case when coalesce(p_paid, false) then p_staff end, case when coalesce(p_paid, false) then now() end);

  insert into public.order_events(order_id, actor_id, kind, note)
  values (o.id, coalesce(p_staff, me.id), 'created',
          case when p_staff is not null then 'الفريق عمل الطلب بالنيابة عن التاجر (واتساب) بسعر ' else 'اتعمل الطلب بسعر ' end || o.price || ' ج');
  if coalesce(p_paid, false) then
    insert into public.order_events(order_id, actor_id, kind, note) values (o.id, p_staff, 'payment_confirmed', 'الفريق أكد الدفع والفلوس محجوزة');
  end if;

  insert into public.saved_recipients(owner_id, name, phone, label, lat, lng)
  values (me.id, trim(p_recipient_name), trim(p_recipient_phone), p_dropoff_label, p_dropoff_lat, p_dropoff_lng)
  on conflict (owner_id, phone) do update set name = excluded.name, label = excluded.label, lat = excluded.lat, lng = excluded.lng,
     uses = saved_recipients.uses + 1, last_used_at = now();
  if coalesce(trim(p_pickup_label), '') <> '' then
    insert into public.saved_places(owner_id, label, lat, lng) values (me.id, trim(p_pickup_label), p_pickup_lat, p_pickup_lng)
    on conflict (owner_id, label) do update set lat = excluded.lat, lng = excluded.lng, uses = saved_places.uses + 1, last_used_at = now();
  end if;

  return query select o.id, o.order_no, tok, o.price;
end $$;

create or replace function public.create_order(
  p_pickup_label text, p_pickup_lat double precision, p_pickup_lng double precision,
  p_dropoff_label text, p_dropoff_lat double precision, p_dropoff_lng double precision,
  p_recipient_name text, p_recipient_phone text,
  p_size public.parcel_size, p_contents text, p_notes text,
  p_pickup_at timestamptz, p_payment_reference text,
  p_declared_value int default 0)
returns table (order_id uuid, order_no text, tracking_token text, price int)
language plpgsql security definer set search_path = public as $$
declare me public.profiles;
begin
  select * into me from public.profiles where id = auth.uid();
  return query select * from public._new_order(me, p_pickup_label, p_pickup_lat, p_pickup_lng,
    p_dropoff_label, p_dropoff_lat, p_dropoff_lng, p_recipient_name, p_recipient_phone, p_size, p_contents, p_notes,
    p_pickup_at, p_payment_reference, p_declared_value, false, null);
end $$;

create or replace function public.admin_create_order(
  p_merchant uuid,
  p_pickup_label text, p_pickup_lat double precision, p_pickup_lng double precision,
  p_dropoff_label text, p_dropoff_lat double precision, p_dropoff_lng double precision,
  p_recipient_name text, p_recipient_phone text,
  p_size public.parcel_size, p_contents text, p_notes text,
  p_pickup_at timestamptz, p_payment_reference text,
  p_declared_value int default 0, p_paid boolean default false)
returns table (order_id uuid, order_no text, tracking_token text, price int)
language plpgsql security definer set search_path = public as $$
declare me public.profiles;
begin
  perform public.assert_perm('orders.manage');
  if coalesce(p_paid, false) and not (public.has_perm('payments.confirm') or public.has_perm('*')) then
    raise exception 'NO_PERMISSION';
  end if;
  select * into me from public.profiles where id = p_merchant and role = 'merchant';
  if me.id is null then raise exception 'NOT_FOUND'; end if;
  return query select * from public._new_order(me, p_pickup_label, p_pickup_lat, p_pickup_lng,
    p_dropoff_label, p_dropoff_lat, p_dropoff_lng, p_recipient_name, p_recipient_phone, p_size, p_contents, p_notes,
    p_pickup_at, p_payment_reference, p_declared_value, p_paid, auth.uid());
end $$;

create or replace function public.complete_delivery(p_order uuid, p_code text)
returns int language plpgsql security definer set search_path = public as $$
declare o public.orders; sec public.order_secrets; s public.settings;
begin
  select * into o from public.orders where id = p_order and student_id = auth.uid() for update;
  if o.id is null or o.status <> 'picked_up' then raise exception 'BAD_STATE'; end if;
  select * into sec from public.order_secrets where order_id = o.id for update;
  if sec.failed_attempts >= 5 then raise exception 'CODE_LOCKED'; end if;
  if trim(p_code) <> sec.delivery_code then
    update public.order_secrets set failed_attempts = failed_attempts + 1 where order_id = o.id;
    perform public.log_event(o.id, 'code_failed', 'كود غلط');
    return -1;
  end if;
  select * into s from public.settings where id = 1;
  update public.orders set status = 'delivered', delivered_at = now(), closed_at = now() where id = o.id;
  update public.payments set status = 'released' where order_id = o.id;
  insert into public.ledger(student_id, order_id, amount, kind, note)
  values (o.student_id, o.id, o.student_net, 'earning', o.order_no);
  update public.student_profiles set deliveries_count = deliveries_count + 1 where id = o.student_id;
  if s.fund_per_order > 0 and o.commission > 0 then
    insert into public.fund_ledger(order_id, amount, kind, note)
    values (o.id, least(s.fund_per_order, o.commission), 'contribution', o.order_no);
  end if;
  perform public._pay_referrals(o.student_id);
  perform public.log_event(o.id, 'delivered', 'اتسلّم بالكود');
  return o.student_net;
end $$;

drop function if exists public.get_tracking(text);
create or replace function public.get_tracking(p_token text)
returns table (order_no text, status public.order_status, sender_name text,
               pickup_label text, pickup_lat double precision, pickup_lng double precision,
               dropoff_label text, dropoff_lat double precision, dropoff_lng double precision,
               recipient_name text, pickup_at timestamptz, created_at timestamptz, accepted_at timestamptz,
               picked_up_at timestamptz, delivered_at timestamptz, student_first_name text, student_faculty text,
               student_deliveries int, delivery_code text, rated boolean,
               hero_lat double precision, hero_lng double precision, hero_seen_at timestamptz, open_issue boolean)
language sql stable security definer set search_path = public as $$
  select o.order_no, o.status, o.sender_name, o.pickup_label, o.pickup_lat, o.pickup_lng,
         o.dropoff_label, o.dropoff_lat, o.dropoff_lng, o.recipient_name, o.pickup_at, o.created_at,
         o.accepted_at, o.picked_up_at, o.delivered_at,
         split_part(p.full_name, ' ', 1), sp.faculty, sp.deliveries_count,
         case when o.status in ('delivered','cancelled','expired') then null else s.delivery_code end,
         exists (select 1 from public.ratings r where r.order_id = o.id and r.rater_kind = 'recipient'),
         lt.lat, lt.lng, lt.created_at,
         exists (select 1 from public.issues i where i.order_id = o.id and i.opener = 'recipient' and i.status in ('open','in_progress'))
  from public.order_secrets s
  join public.orders o on o.id = s.order_id
  left join public.profiles p on p.id = o.student_id
  left join public.student_profiles sp on sp.id = o.student_id
  left join lateral (select t.lat, t.lng, t.created_at from public.order_tracks t
                      where t.order_id = o.id and o.status = 'picked_up' and t.created_at >= o.picked_up_at
                      order by t.created_at desc limit 1) lt on true
  where s.tracking_token = p_token and length(p_token) >= 24;
$$;

-- الأعمدة نفسها
alter table public.orders drop constraint if exists orders_collect_status_check;
alter table public.orders
  drop column if exists collect_amount, drop column if exists collect_handle, drop column if exists collect_status,
  drop column if exists collect_ref, drop column if exists collect_claimed_at, drop column if exists collect_confirmed_at;
alter table public.merchant_profiles drop column if exists collect_handle;

-- ---------------------------------------------------------------------
--  (2) "على طريقي" أو "حواليا دلوقتي" + مسافة مفتوحة
-- ---------------------------------------------------------------------
alter table public.student_profiles
  add column if not exists match_mode text not null default 'route',
  add column if not exists here_lat   double precision,
  add column if not exists here_lng   double precision,
  add column if not exists here_at    timestamptz;
alter table public.student_profiles drop constraint if exists student_profiles_match_mode_check;
alter table public.student_profiles add constraint student_profiles_match_mode_check check (match_mode in ('route','nearby'));
grant update (match_mode) on public.student_profiles to authenticated;

-- مكان الطالب الحالي (بيتبعت وهو أونلاين في وضع "حواليا")
create or replace function public.set_here(p_lat double precision, p_lng double precision)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_lat is null or p_lng is null or p_lat not between 29.5 and 32.5 or p_lng not between 28.5 and 31.5 then
    raise exception 'BAD_LOCATION';
  end if;
  update public.student_profiles set here_lat = p_lat, here_lng = p_lng, here_at = now() where id = auth.uid();
  if not found then raise exception 'NOT_STUDENT'; end if;
end $$;

-- المسافة اللي بنحكم بيها: على الطريق = أبعد طرف عن الطريق، حواليا = الاستلام من مكانه دلوقتي
create or replace function public.fit_km(sp public.student_profiles, plat double precision, plng double precision,
                                         dlat double precision, dlng double precision)
returns double precision language sql stable as $$
  select case
    when sp.match_mode = 'nearby' then
      case when sp.here_lat is not null and sp.here_at > now() - interval '20 minutes'
           then public.haversine_km(plat, plng, sp.here_lat, sp.here_lng) end
    when sp.route_a_lat is not null and sp.route_b_lat is not null then
      greatest(public.route_fit_km(sp, plat, plng), public.route_fit_km(sp, dlat, dlng))
  end;
$$;

create or replace function public.set_online(p_online boolean)
returns boolean language plpgsql security definer set search_path = public as $$
declare sp public.student_profiles;
begin
  sp := public.assert_approved_student();
  if p_online and sp.match_mode = 'route' and (sp.route_a_lat is null or sp.route_b_lat is null) then raise exception 'ROUTE_REQUIRED'; end if;
  update public.student_profiles set is_online = p_online, updated_at = now() where id = sp.id;
  return p_online;
end $$;

drop function if exists public.available_orders();
create or replace function public.available_orders()
returns table (id uuid, order_no text, sender_name text, pickup_label text, pickup_lat double precision, pickup_lng double precision,
               dropoff_label text, dropoff_lat double precision, dropoff_lng double precision,
               size public.parcel_size, contents text, pickup_at timestamptz, distance_km numeric,
               student_net int, price int, requested boolean, away_km numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare sp public.student_profiles;
begin
  sp := public.assert_approved_student();
  if not sp.is_online then return; end if;
  return query
    select x.id, x.order_no, x.sender_name, x.pickup_label, x.pickup_lat, x.pickup_lng,
           x.dropoff_label, x.dropoff_lat, x.dropoff_lng, x.size, x.contents, x.pickup_at, x.distance_km,
           x.student_net, x.price, x.requested, round(x.f::numeric, 1)
    from (
      select o.*, public.fit_km(sp, o.pickup_lat, o.pickup_lng, o.dropoff_lat, o.dropoff_lng) as f,
             exists (select 1 from public.order_requests r where r.order_id = o.id and r.student_id = sp.id) as requested
        from public.orders o
       where o.status in ('waiting','requested') and o.pickup_at > now()
    ) x
    where x.f is not null and x.f <= sp.route_radius_km
    order by x.pickup_at;
end $$;

create or replace function public.dispatch_score(p_order uuid, p_student uuid)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare o public.orders; sp public.student_profiles; f double precision; fit numeric; act int; rel int;
begin
  select * into o from public.orders where id = p_order;
  select * into sp from public.student_profiles where id = p_student;
  if o.id is null or sp.id is null then return 0; end if;
  f := public.fit_km(sp, o.pickup_lat, o.pickup_lng, o.dropoff_lat, o.dropoff_lng);
  fit := case when f is null then 0 else greatest(0, 1 - f / greatest(sp.route_radius_km, 0.3))::numeric end;
  select count(*) into act from public.orders where student_id = p_student and status in ('accepted','picked_up');
  select count(*) into rel from public.order_events e where e.actor_id = p_student and e.kind = 'released' and e.created_at > now() - interval '30 days';
  return round(40 * fit
             + 25 * (least(sp.rating_avg, 5) / 5)
             + 15 * (least(sp.deliveries_count, 50) / 50.0)
             + 10 * (case when act = 0 then 1 when act = 1 then 0.5 else 0 end)
             + 10 * (1 - least(rel, 3) / 3.0), 1);
end $$;

create or replace function public.admin_candidates(p_order uuid)
returns table (student_id uuid, full_name text, score numeric, fit_km numeric, requested boolean, online boolean,
               rating numeric, deliveries int, active int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare o public.orders;
begin
  perform public.assert_perm('orders.view');
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  return query
    select c.* from (
      select sp.id as sid, p.full_name as fname, public.dispatch_score(o.id, sp.id) as sc,
             round(public.fit_km(sp, o.pickup_lat, o.pickup_lng, o.dropoff_lat, o.dropoff_lng)::numeric, 1) as fk,
             exists (select 1 from public.order_requests r where r.order_id = o.id and r.student_id = sp.id) as req,
             sp.is_online as onl, sp.rating_avg as rt, sp.deliveries_count as dc,
             (select count(*)::int from public.orders x where x.student_id = sp.id and x.status in ('accepted','picked_up')) as act
        from public.student_profiles sp join public.profiles p on p.id = sp.id
       where sp.verification = 'approved'
    ) c
    order by c.req desc, c.sc desc
    limit 30;
end $$;

create or replace function public.admin_map_data(p_days int default 7)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  perform public.assert_perm('orders.view');
  with ord as (
    select o.* from public.orders o
     where o.created_at > now() - make_interval(days => greatest(p_days, 1))
        or o.status in ('awaiting_payment','waiting','requested','accepted','picked_up')
  )
  select jsonb_build_object(
    'students', coalesce((select jsonb_agg(jsonb_build_object(
        'id', sp.id, 'name', p.full_name, 'online', sp.is_online, 'radius', sp.route_radius_km, 'mode', sp.match_mode,
        'a', case when sp.route_a_lat is not null then jsonb_build_array(sp.route_a_lat, sp.route_a_lng) end,
        'b', case when sp.route_b_lat is not null then jsonb_build_array(sp.route_b_lat, sp.route_b_lng) end,
        'a_label', sp.route_a_label, 'b_label', sp.route_b_label, 'path', sp.route_path,
        'here', case when sp.here_lat is not null and sp.here_at > now() - interval '20 minutes'
                     then jsonb_build_array(sp.here_lat, sp.here_lng, sp.here_at) end,
        'active', (select count(*) from public.orders x where x.student_id = sp.id and x.status in ('accepted','picked_up'))))
      from public.student_profiles sp join public.profiles p on p.id = sp.id
      where sp.verification = 'approved'
        and ((sp.match_mode = 'route' and sp.route_a_lat is not null and sp.route_b_lat is not null)
          or (sp.match_mode = 'nearby' and sp.here_lat is not null and sp.here_at > now() - interval '20 minutes'))), '[]'::jsonb),
    'orders', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'no', o.order_no, 'status', o.status, 'price', o.price, 'created_at', o.created_at, 'pickup_at', o.pickup_at,
        'pickup', jsonb_build_array(o.pickup_lat, o.pickup_lng), 'dropoff', jsonb_build_array(o.dropoff_lat, o.dropoff_lng),
        'pickup_label', o.pickup_label, 'dropoff_label', o.dropoff_label,
        'fit_all', (select count(*) from public.student_profiles x where x.verification = 'approved'
                     and public.fit_km(x, o.pickup_lat, o.pickup_lng, o.dropoff_lat, o.dropoff_lng) <= x.route_radius_km),
        'fit_online', (select count(*) from public.student_profiles x where x.verification = 'approved' and x.is_online
                     and public.fit_km(x, o.pickup_lat, o.pickup_lng, o.dropoff_lat, o.dropoff_lng) <= x.route_radius_km),
        'hero', (select jsonb_build_array(t.lat, t.lng, t.created_at) from public.order_tracks t
                  where t.order_id = o.id and o.status in ('accepted','picked_up') and t.created_at > now() - interval '15 minutes'
                  order by t.created_at desc limit 1)))
      from ord o), '[]'::jsonb)
  ) into r;
  return r;
end $$;

create or replace function public.admin_kpis_extra()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_perm('dashboard') and not public.has_perm('*') then raise exception 'NO_PERMISSION'; end if;
  return jsonb_build_object(
    'fund_balance',     (select coalesce(sum(amount), 0) from public.fund_ledger),
    'fund_claims',      (select coalesce(-sum(amount), 0) from public.fund_ledger where kind = 'claim'),
    'referral_paid',    (select coalesce(sum(amount), 0) from public.ledger where kind = 'bonus'),
    'referred_students',(select count(*) from public.student_profiles where referred_by is not null),
    'referral_done',    (select count(*) from public.student_profiles where referral_rewarded),
    'issues_open',      (select count(*) from public.issues where status in ('open','in_progress')),
    'issues_overdue',   (select count(*) from public.issues where status in ('open','in_progress') and due_at < now()),
    'nearby_students',  (select count(*) from public.student_profiles where match_mode = 'nearby' and is_online),
    'weather_alert',    (select weather_alert from public.settings where id = 1),
    'staff_orders',     (select count(*) from public.orders where created_by_staff is not null)
  );
end $$;

-- ---------------------------------------------------------------------
--  الصلاحيات
-- ---------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
revoke execute on function public._new_order(public.profiles, text, double precision, double precision, text, double precision, double precision,
  text, text, public.parcel_size, text, text, timestamptz, text, int, boolean, uuid) from authenticated;
revoke execute on function public._pay_referrals(uuid) from authenticated;
revoke execute on function public._open_issue(uuid, text, text, text, uuid) from authenticated;
revoke execute on function public.road_km(double precision, double precision, double precision, double precision) from authenticated;
grant execute on function public.get_tracking(text) to anon;
grant execute on function public.rate_by_token(text, int, text) to anon;
grant execute on function public.get_tracking_trail(text) to anon;
grant execute on function public.report_issue_by_token(text, text, text) to anon;
grant execute on function public.in_service_area(double precision, double precision) to anon, authenticated;

-- #####################################################################
-- ##  0012_team_data.sql
-- #####################################################################

-- =====================================================================
--  0012 — لوحة الفريق: البيانات والحظر والتصدير والنشاط
--   1) حظر أي حساب (طالب، تاجر، عميل): التطبيق بيقفل عليه، والدخول نفسه بيتمنع
--   2) قياس النشاط: آخر ظهور، الأيام النشطة، والدقايق جوه التطبيق
--   3) استمارة الطالب: المنطقة، الأوقات، طريقة الشغل، المشاكل والاحتياجات + علامة "في عينة التجربة"
--   4) صلاحيات جديدة للفريق: people.view / people.block / people.export
--   5) بيانات كاملة لكل طرف، وتفاصيل الطلب بكل أطرافه وسجله بالأسماء، والبحث، والتصدير
--   6) سجل حركات الفريق (مين عمل إيه لأي حساب)
--  شغّله بعد 0011. آمن لو اتشغّل أكتر من مرة.
-- =====================================================================

-- ---------------------------------------------------------------------
--  1) أعمدة جديدة
-- ---------------------------------------------------------------------
alter table public.profiles
  add column if not exists blocked        boolean not null default false,
  add column if not exists blocked_reason text,
  add column if not exists blocked_at     timestamptz,
  add column if not exists blocked_by     uuid references public.profiles(id) on delete set null,
  add column if not exists last_seen_at   timestamptz;

alter table public.student_profiles
  add column if not exists home_area  text,
  add column if not exists work_pref  text,
  add column if not exists free_times text[],
  add column if not exists pains      text,
  add column if not exists needs      text,
  add column if not exists survey_at  timestamptz,
  add column if not exists pilot      boolean not null default false;
alter table public.student_profiles drop constraint if exists student_profiles_work_pref_check;
alter table public.student_profiles add constraint student_profiles_work_pref_check
  check (work_pref is null or work_pref in ('route','nearby','both'));
grant update (home_area, work_pref, free_times, pains, needs, survey_at) on public.student_profiles to authenticated;

-- ---------------------------------------------------------------------
--  2) سجل حركات الفريق على الحسابات
-- ---------------------------------------------------------------------
create table if not exists public.staff_actions (
  id         bigserial primary key,
  staff_id   uuid references public.profiles(id) on delete set null,
  action     text not null,
  target_id  uuid references public.profiles(id) on delete cascade,
  note       text,
  created_at timestamptz not null default now()
);
create index if not exists staff_actions_target_idx on public.staff_actions(target_id, created_at desc);
alter table public.staff_actions enable row level security;   -- بيتقري من الدوال بس

create or replace function public._staff_log(p_action text, p_target uuid, p_note text default null)
returns void language sql security definer set search_path = public as $$
  insert into public.staff_actions(staff_id, action, target_id, note) values (auth.uid(), p_action, p_target, left(p_note, 500));
$$;

-- ---------------------------------------------------------------------
--  3) الصلاحيات الجديدة لحسابات الفريق (من غير ما نشيل أي صلاحية موجودة)
--     people.view: يشوف بيانات كل الحسابات • people.block: يحظر • people.export: يطلّع ملفات
-- ---------------------------------------------------------------------
update public.staff s set perms = (select array(select distinct unnest(s.perms || x.add)))
  from (values
    ('heba@fitareeq.team',    array['people.view','people.block']),
    ('shorouk@fitareeq.team', array['people.view']),
    ('sara@fitareeq.team',    array['people.view','people.export']),
    ('naglaa@fitareeq.team',  array['people.view','people.export'])
  ) as x(email, add)
  join auth.users u on u.email = x.email
 where s.id = u.id;

-- ---------------------------------------------------------------------
--  4) الحظر
-- ---------------------------------------------------------------------
create or replace function public.admin_set_blocked(p_user uuid, p_blocked boolean, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare p public.profiles;
begin
  perform public.assert_perm('people.block');
  select * into p from public.profiles where id = p_user for update;
  if p.id is null then raise exception 'NOT_FOUND'; end if;
  if p.role = 'admin' then raise exception 'NOT_ALLOWED'; end if;            -- حسابات الفريق مش بتتحظر من هنا
  if coalesce(p_blocked, false) and coalesce(trim(p_reason), '') = '' then raise exception 'REASON_REQUIRED'; end if;
  update public.profiles set blocked = coalesce(p_blocked, false),
         blocked_reason = case when p_blocked then left(trim(p_reason), 300) end,
         blocked_at = case when p_blocked then now() end,
         blocked_by = case when p_blocked then auth.uid() end
   where id = p_user;
  if p_blocked then
    update public.student_profiles set is_online = false where id = p_user;
  end if;
  -- الدخول نفسه: Supabase بيرفض أي دخول أو تجديد جلسة لحساب محظور
  begin
    update auth.users set banned_until = case when p_blocked then 'infinity'::timestamptz else null end where id = p_user;
  exception when others then null;   -- بيئة من غير العمود ده: التطبيق بيقفل برضه من profiles.blocked
  end;
  if p_blocked then                  -- نقفل الجلسات المفتوحة
    begin delete from auth.refresh_tokens where user_id = p_user::text; exception when others then null; end;
    begin delete from auth.sessions where user_id = p_user; exception when others then null; end;
  end if;
  perform public._staff_log(case when p_blocked then 'blocked' else 'unblocked' end, p_user, p_reason);
end $$;

-- المحظور مايقدرش يعمل طلب (حتى لو الفريق بيعمله بالنيابة عنه)
create or replace function public.guard_order_blocked() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.profiles where id = new.creator_id and blocked) then raise exception 'BLOCKED'; end if;
  return new;
end $$;
drop trigger if exists orders_blocked on public.orders;
create trigger orders_blocked before insert on public.orders for each row execute function public.guard_order_blocked();

-- الطالب المحظور مايقدرش يفتح أونلاين ولا يشوف أو يقبل طلبات
create or replace function public.assert_approved_student() returns public.student_profiles
language plpgsql stable security definer set search_path = public as $$
declare sp public.student_profiles;
begin
  select * into sp from public.student_profiles where id = auth.uid();
  if sp.id is null then raise exception 'NOT_STUDENT'; end if;
  if exists (select 1 from public.profiles where id = sp.id and blocked) then raise exception 'BLOCKED'; end if;
  if sp.verification <> 'approved' then raise exception 'NOT_VERIFIED'; end if;
  return sp;
end $$;

-- ---------------------------------------------------------------------
--  5) النشاط: التطبيق بيبعت نبضة كل دقيقة وهو مفتوح قدام المستخدم
-- ---------------------------------------------------------------------
create table if not exists public.user_activity (
  user_id uuid not null references public.profiles(id) on delete cascade,
  day     date not null,
  minutes int  not null default 0,
  opens   int  not null default 0,
  last_at timestamptz,
  primary key (user_id, day)
);
alter table public.user_activity enable row level security;   -- بيتقري من الدوال بس

create or replace function public.touch_activity()
returns void language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'Africa/Cairo')::date; last timestamptz;
begin
  if auth.uid() is null then return; end if;
  update public.profiles set last_seen_at = now() where id = auth.uid();
  if not found then return; end if;
  select last_at into last from public.user_activity where user_id = auth.uid() and day = d;
  if last is null then
    insert into public.user_activity(user_id, day, minutes, opens, last_at) values (auth.uid(), d, 0, 1, now())
      on conflict (user_id, day) do update set opens = user_activity.opens + 1, last_at = now();
  elsif last > now() - interval '40 seconds' then
    return;                                                        -- نبضة مكررة (تابين مفتوحين)
  elsif last > now() - interval '3 minutes' then
    update public.user_activity set minutes = minutes + 1, last_at = now() where user_id = auth.uid() and day = d;
  else
    update public.user_activity set opens = opens + 1, last_at = now() where user_id = auth.uid() and day = d;   -- فتحة جديدة
  end if;
end $$;

-- ---------------------------------------------------------------------
--  6) بيانات الناس كاملة (طلبة، تجار، عملاء) — للعرض أو للتصدير
-- ---------------------------------------------------------------------
create or replace function public.admin_people(p_role text, p_export boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare r jsonb; since date := (now() at time zone 'Africa/Cairo')::date - 29;
begin
  perform public.assert_perm('people.view');
  if p_export then perform public.assert_perm('people.export'); end if;
  if p_role not in ('student','merchant','customer') then raise exception 'BAD_STATE'; end if;
  select coalesce(jsonb_agg(row order by (row->>'created_at') desc), '[]'::jsonb) into r from (
    select jsonb_build_object(
      'id', p.id, 'role', p.role, 'full_name', p.full_name, 'phone', p.phone, 'email', u.email,
      'created_at', p.created_at, 'last_seen_at', p.last_seen_at,
      'blocked', p.blocked, 'blocked_reason', p.blocked_reason, 'blocked_at', p.blocked_at,
      'blocked_by_name', (select full_name from public.profiles b where b.id = p.blocked_by),
      'active_days_30', (select count(*) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'minutes_30', (select coalesce(sum(minutes), 0) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'opens_30', (select coalesce(sum(opens), 0) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'issues', (select count(*) from public.issues i where i.opened_by = p.id)
    )
    || case p.role
      when 'student' then (select jsonb_build_object(
          'university', sp.university, 'faculty', sp.faculty, 'study_year', sp.study_year,
          'verification', sp.verification, 'rejection_reason', sp.rejection_reason, 'is_online', sp.is_online,
          'match_mode', sp.match_mode, 'route_a', sp.route_a_label, 'route_b', sp.route_b_label, 'radius_km', sp.route_radius_km,
          'home_area', sp.home_area, 'work_pref', sp.work_pref, 'free_times', sp.free_times, 'pains', sp.pains, 'needs', sp.needs,
          'survey_at', sp.survey_at, 'pilot', sp.pilot,
          'deliveries', sp.deliveries_count, 'rating', sp.rating_avg, 'payout_handle', sp.payout_handle,
          'balance', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id),
          'earned_total', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id and l.kind in ('earning','bonus')),
          'bonus_total', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id and l.kind = 'bonus'),
          'ref_code', sp.ref_code, 'referred_by', (select full_name from public.profiles x where x.id = sp.referred_by),
          'invited', (select count(*) from public.student_profiles c where c.referred_by = sp.id),
          'releases_30', (select count(*) from public.order_events e where e.actor_id = sp.id and e.kind = 'released' and e.created_at > now() - interval '30 days'),
          'avatar_path', sp.avatar_path, 'id_doc_path', sp.id_doc_path, 'selfie_path', sp.selfie_path, 'card_path', sp.card_path)
        from public.student_profiles sp where sp.id = p.id)
      when 'merchant' then (select jsonb_build_object('store_name', m.store_name, 'store_label', m.store_label,
          'store_lat', m.store_lat, 'store_lng', m.store_lng) from public.merchant_profiles m where m.id = p.id)
      else '{}'::jsonb end
    || case when p.role in ('merchant','customer') then jsonb_build_object(
          'orders_total', (select count(*) from public.orders o where o.creator_id = p.id),
          'orders_delivered', (select count(*) from public.orders o where o.creator_id = p.id and o.status = 'delivered'),
          'orders_cancelled', (select count(*) from public.orders o where o.creator_id = p.id and o.status in ('cancelled','expired')),
          'spend_total', (select coalesce(sum(price), 0) from public.orders o where o.creator_id = p.id and o.status = 'delivered'),
          'last_order_at', (select max(created_at) from public.orders o where o.creator_id = p.id),
          'saved_recipients', (select count(*) from public.saved_recipients s where s.owner_id = p.id))
      else '{}'::jsonb end as row
    from public.profiles p left join auth.users u on u.id = p.id
    where p.role::text = p_role
  ) x;
  if p_export then perform public._staff_log('export_' || p_role, null, jsonb_array_length(r) || ' rows'); end if;
  return r;
end $$;

-- سجل حركات الفريق على حساب معيّن
create or replace function public.admin_person_log(p_user uuid)
returns table (created_at timestamptz, staff_name text, action text, note text)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform public.assert_perm('people.view');
  return query select a.created_at, s.full_name, a.action, a.note from public.staff_actions a
    left join public.profiles s on s.id = a.staff_id where a.target_id = p_user order by a.created_at desc limit 100;
end $$;

-- الطالب يدخل/يخرج من عينة التجربة
create or replace function public.admin_set_pilot(p_student uuid, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.has_perm('verify') or public.has_perm('people.block')) then raise exception 'NO_PERMISSION'; end if;
  update public.student_profiles set pilot = coalesce(p_on, false) where id = p_student;
  if not found then raise exception 'NOT_FOUND'; end if;
  perform public._staff_log(case when p_on then 'pilot_in' else 'pilot_out' end, p_student, null);
end $$;

-- ---------------------------------------------------------------------
--  7) الطلبات: البحث، التفاصيل بكل الأطراف، السجل بالأسماء، والتصدير
-- ---------------------------------------------------------------------
create or replace function public.admin_find_orders(p_q text)
returns setof public.orders language plpgsql stable security definer set search_path = public as $$
declare q text := trim(coalesce(p_q, ''));
begin
  if not (public.has_perm('orders.view') or public.has_perm('payments.confirm')) then raise exception 'NO_PERMISSION'; end if;
  if length(q) < 2 then return; end if;
  return query
    select o.* from public.orders o
      left join public.profiles c on c.id = o.creator_id
      left join public.profiles st on st.id = o.student_id
     where o.order_no ilike '%' || q || '%'
        or o.recipient_phone like '%' || q || '%' or o.recipient_name ilike '%' || q || '%'
        or c.phone like '%' || q || '%' or c.full_name ilike '%' || q || '%' or o.sender_name ilike '%' || q || '%'
        or st.phone like '%' || q || '%' or st.full_name ilike '%' || q || '%'
     order by o.created_at desc limit 60;
end $$;

create or replace function public.admin_order_detail(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.orders; r jsonb;
begin
  if not (public.has_perm('orders.view') or public.has_perm('payments.confirm')) then raise exception 'NO_PERMISSION'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  select jsonb_build_object(
    'order', to_jsonb(o),
    'sender', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone, 'email', u.email, 'role', p.role,
                 'blocked', p.blocked, 'store', m.store_name, 'store_label', m.store_label,
                 'orders_total', (select count(*) from public.orders x where x.creator_id = p.id))
               from public.profiles p left join auth.users u on u.id = p.id left join public.merchant_profiles m on m.id = p.id where p.id = o.creator_id),
    'student', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone, 'email', u.email, 'blocked', p.blocked,
                 'faculty', sp.faculty, 'study_year', sp.study_year, 'rating', sp.rating_avg, 'deliveries', sp.deliveries_count,
                 'avatar_path', sp.avatar_path, 'home_area', sp.home_area)
               from public.profiles p left join auth.users u on u.id = p.id join public.student_profiles sp on sp.id = p.id where p.id = o.student_id),
    'payment', (select jsonb_build_object('amount', y.amount, 'method', y.method, 'reference', y.reference, 'status', y.status,
                 'confirmed_at', y.confirmed_at, 'confirmed_by', (select full_name from public.profiles b where b.id = y.confirmed_by))
               from public.payments y where y.order_id = o.id),
    'staff_created_by', (select full_name from public.profiles b where b.id = o.created_by_staff),
    'tracking_token', case when public.has_perm('orders.view') then (select tracking_token from public.order_secrets s where s.order_id = o.id) end,
    'delivery_code', case when public.has_perm('orders.manage') then (select delivery_code from public.order_secrets s where s.order_id = o.id) end,
    'events', coalesce((select jsonb_agg(jsonb_build_object('at', e.created_at, 'kind', e.kind, 'note', e.note,
                 'actor', coalesce(a.full_name, case when e.actor_id is null then null end),
                 'actor_role', case when st.id is not null then 'staff' when a.id = o.student_id then 'student'
                                    when a.id = o.creator_id then 'sender' when a.id is not null then a.role::text
                when e.kind = 'issue' then 'recipient' else 'system' end,
                 'actor_title', st.title) order by e.created_at)
               from public.order_events e left join public.profiles a on a.id = e.actor_id left join public.staff st on st.id = e.actor_id
               where e.order_id = o.id), '[]'::jsonb),
    'issues', coalesce((select jsonb_agg(to_jsonb(i) order by i.created_at) from public.issues i where i.order_id = o.id), '[]'::jsonb),
    'ratings', coalesce((select jsonb_agg(jsonb_build_object('by', rt.rater_kind, 'stars', rt.stars, 'comment', rt.comment)) from public.ratings rt where rt.order_id = o.id), '[]'::jsonb)
  ) into r;
  return r;
end $$;

-- آخر الأحداث بأسماء اللي عملوها (بحث اختياري برقم الطلب أو نوع الحدث)
create or replace function public.admin_events(p_limit int default 80, p_q text default null)
returns table (id bigint, order_id uuid, order_no text, kind text, note text, created_at timestamptz,
               actor text, actor_role text, actor_title text)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform public.assert_perm('orders.view');
  return query
    select e.id, e.order_id, o.order_no, e.kind, e.note, e.created_at, a.full_name,
           case when st.id is not null then 'staff' when a.id = o.student_id then 'student'
                when a.id = o.creator_id then 'sender' when a.id is not null then a.role::text
                when e.kind = 'issue' then 'recipient' else 'system' end,
           st.title
      from public.order_events e join public.orders o on o.id = e.order_id
      left join public.profiles a on a.id = e.actor_id left join public.staff st on st.id = e.actor_id
     where coalesce(trim(p_q), '') = '' or o.order_no ilike '%' || trim(p_q) || '%' or e.kind = trim(p_q)
        or a.full_name ilike '%' || trim(p_q) || '%'
     order by e.created_at desc limit least(greatest(coalesce(p_limit, 80), 1), 500);
end $$;

-- تصدير الطلبات بكل أطرافها
create or replace function public.admin_orders_export(p_days int default 30)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare r jsonb;
begin
  perform public.assert_perm('people.export');
  perform public.assert_perm('orders.view');
  select coalesce(jsonb_agg(jsonb_build_object(
      'order_no', o.order_no, 'status', o.status, 'created_at', o.created_at, 'pickup_at', o.pickup_at,
      'accepted_at', o.accepted_at, 'picked_up_at', o.picked_up_at, 'delivered_at', o.delivered_at,
      'sender_role', o.creator_role, 'sender', o.sender_name, 'sender_phone', c.phone, 'sender_email', cu.email,
      'via_whatsapp_by', (select full_name from public.profiles b where b.id = o.created_by_staff),
      'pickup', o.pickup_label, 'dropoff', o.dropoff_label, 'recipient', o.recipient_name, 'recipient_phone', o.recipient_phone,
      'contents', o.contents, 'size', o.size, 'declared_value', o.declared_value,
      'distance_km', o.distance_km, 'price', o.price, 'surcharge', o.surcharge, 'commission', o.commission, 'student_net', o.student_net,
      'payment_status', y.status, 'payment_ref', y.reference, 'payment_confirmed_by', (select full_name from public.profiles b where b.id = y.confirmed_by),
      'student', st.full_name, 'student_phone', st.phone, 'student_faculty', sp.faculty,
      'rating_sender', (select stars from public.ratings rt where rt.order_id = o.id and rt.rater_kind = 'sender'),
      'rating_recipient', (select stars from public.ratings rt where rt.order_id = o.id and rt.rater_kind = 'recipient'),
      'issues', (select count(*) from public.issues i where i.order_id = o.id),
      'cancel_reason', o.cancel_reason) order by o.created_at desc), '[]'::jsonb) into r
  from public.orders o
  left join public.profiles c on c.id = o.creator_id left join auth.users cu on cu.id = o.creator_id
  left join public.profiles st on st.id = o.student_id left join public.student_profiles sp on sp.id = o.student_id
  left join public.payments y on y.order_id = o.id
  where o.created_at > now() - make_interval(days => greatest(coalesce(p_days, 30), 1));
  perform public._staff_log('export_orders', null, jsonb_array_length(r) || ' rows');
  return r;
end $$;

-- ---------------------------------------------------------------------
--  8) مؤشرات النشاط (مجمّعة)
-- ---------------------------------------------------------------------
create or replace function public.admin_activity()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare today date := (now() at time zone 'Africa/Cairo')::date; r jsonb;
begin
  if not public.has_perm('dashboard') and not public.has_perm('*') then raise exception 'NO_PERMISSION'; end if;
  select jsonb_build_object(
    'roles', (select coalesce(jsonb_object_agg(role, v), '{}'::jsonb) from (
        select p.role::text as role, jsonb_build_object(
          'total', count(*),
          'blocked', count(*) filter (where p.blocked),
          'today', count(*) filter (where exists (select 1 from public.user_activity a where a.user_id = p.id and a.day = today)),
          'd7', count(*) filter (where exists (select 1 from public.user_activity a where a.user_id = p.id and a.day > today - 7)),
          'd30', count(*) filter (where exists (select 1 from public.user_activity a where a.user_id = p.id and a.day > today - 30)),
          'avg_min', (select round(avg(a.minutes)::numeric, 1) from public.user_activity a join public.profiles q on q.id = a.user_id
                       where q.role = p.role and a.day > today - 30),
          'avg_days', (select round(avg(n)::numeric, 1) from (select count(*) n from public.user_activity a join public.profiles q on q.id = a.user_id
                       where q.role = p.role and a.day > today - 30 group by a.user_id) z)) as v
        from public.profiles p where p.role in ('student','merchant','customer') group by p.role) t),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object('d', d,
        'student', (select count(*) from public.user_activity a join public.profiles q on q.id = a.user_id where a.day = d and q.role = 'student'),
        'merchant', (select count(*) from public.user_activity a join public.profiles q on q.id = a.user_id where a.day = d and q.role = 'merchant'),
        'customer', (select count(*) from public.user_activity a join public.profiles q on q.id = a.user_id where a.day = d and q.role = 'customer'))
        order by d), '[]'::jsonb) from generate_series(today - 13, today, interval '1 day') g(d0), lateral (select g.d0::date as d) dd)
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
--  9) الصلاحيات
-- ---------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
revoke execute on function public._new_order(public.profiles, text, double precision, double precision, text, double precision, double precision,
  text, text, public.parcel_size, text, text, timestamptz, text, int, boolean, uuid) from authenticated;
revoke execute on function public._pay_referrals(uuid) from authenticated;
revoke execute on function public._open_issue(uuid, text, text, text, uuid) from authenticated;
revoke execute on function public._staff_log(text, uuid, text) from authenticated;
revoke execute on function public.road_km(double precision, double precision, double precision, double precision) from authenticated;
grant execute on function public.get_tracking(text) to anon;
grant execute on function public.rate_by_token(text, int, text) to anon;
grant execute on function public.get_tracking_trail(text) to anon;
grant execute on function public.report_issue_by_token(text, text, text) to anon;
grant execute on function public.in_service_area(double precision, double precision) to anon, authenticated;

-- فحص سريع: صلاحيات الفريق بعد الإضافة
select u.email, s.perms from public.staff s join auth.users u on u.id = s.id order by u.email;

-- #####################################################################
-- ##  0013_hardening.sql
-- #####################################################################

-- =====================================================================
--  0013 — تأمين وتصليحات من تقرير الاختبار (1 أكتوبر 2026)
--   C1 التسليم من غير كود • C3 سجل الطلبات المزيّف • C4 تلاعب الدعوات
--   C5 الكود لصلاحية الإدارة بس • C9 الحظر الكامل
--   M1 الحد الأقصى للطلبات • M2 التسوية والتعويض مرتين • M3 حجم طريق الطالب
--   M4 رقم الطالب بعد الطلب • M5 الأونلاين الوهمي • M6 طلب اتقبل ومحدش استلمه • M7 الشغل الدوري
--   + قفل مستندات التوثيق بعد الموافقة وحدود لطول الاسم والموبايل
--  شغّله بعد 0012. آمن لو اتشغّل أكتر من مرة، ومش بيمسح بيانات.
-- =====================================================================

-- ---------------------------------------------------------------------
--  C1) التسليم من غير كود: كود فاضي (null) كان بيعدّي الفحص
-- ---------------------------------------------------------------------

create or replace function public.complete_delivery(p_order uuid, p_code text)
returns int language plpgsql security definer set search_path = public as $$
declare o public.orders; sec public.order_secrets; s public.settings;
begin
  select * into o from public.orders where id = p_order and student_id = auth.uid() for update;
  if o.id is null or o.status <> 'picked_up' then raise exception 'BAD_STATE'; end if;
  select * into sec from public.order_secrets where order_id = o.id for update;
  if sec.failed_attempts >= 5 then raise exception 'CODE_LOCKED'; end if;
  if p_code is null or trim(p_code) is distinct from sec.delivery_code then
    update public.order_secrets set failed_attempts = failed_attempts + 1 where order_id = o.id;
    perform public.log_event(o.id, 'code_failed', 'كود غلط');
    return -1;
  end if;
  select * into s from public.settings where id = 1;
  update public.orders set status = 'delivered', delivered_at = now(), closed_at = now() where id = o.id;
  update public.payments set status = 'released' where order_id = o.id;
  insert into public.ledger(student_id, order_id, amount, kind, note)
  values (o.student_id, o.id, o.student_net, 'earning', o.order_no);
  update public.student_profiles set deliveries_count = deliveries_count + 1 where id = o.student_id;
  if s.fund_per_order > 0 and o.commission > 0 then
    insert into public.fund_ledger(order_id, amount, kind, note)
    values (o.id, least(s.fund_per_order, o.commission), 'contribution', o.order_no);
  end if;
  perform public._pay_referrals(o.student_id);
  perform public.log_event(o.id, 'delivered', 'اتسلّم بالكود');
  return o.student_net;
end $$;

-- ---------------------------------------------------------------------
--  C3) محدش من برا يكتب في سجل الطلبات + درجة التوزيع مش لأي حد
-- ---------------------------------------------------------------------

revoke execute on function public.log_event(uuid, text, text) from authenticated, anon, public;
revoke execute on function public.dispatch_score(uuid, uuid) from authenticated, anon, public;

-- ---------------------------------------------------------------------
--  C4) تلاعب الدعوات: طلب لازم يكون مشوار حقيقي (300 متر على الأقل)، والبونص من توصيلات حقيقية لأكتر من مرسل
-- ---------------------------------------------------------------------

create or replace function public.guard_order_distance() returns trigger
language plpgsql set search_path = public as $$
begin
  -- المسافة المخزنة أقلها 0.5 كم، فبنقيس بين النقطتين نفسهم
  if public.haversine_km(new.pickup_lat, new.pickup_lng, new.dropoff_lat, new.dropoff_lng) < 0.3 then raise exception 'TOO_CLOSE'; end if;
  return new;
end $$;
drop trigger if exists orders_min_distance on public.orders;
create trigger orders_min_distance before insert on public.orders for each row execute function public.guard_order_distance();

create or replace function public._pay_referrals(p_student uuid)
returns int language plpgsql security definer set search_path = public as $$
declare s public.settings; sp public.student_profiles; cur uuid; depth int := 1; amt int; paid int := 0; seen uuid[];
        real_n int; senders int;
begin
  select * into s from public.settings where id = 1;
  select * into sp from public.student_profiles where id = p_student for update;
  if sp.id is null or sp.referral_rewarded or sp.referred_by is null or sp.deliveries_count < s.referral_min_deliveries then
    return 0;
  end if;
  -- بنعد التوصيلات الحقيقية بس: كيلو أو أكتر، ومن أكتر من مرسل (مش نفس الشخص بيبعت لنفسه)
  select count(*), count(distinct creator_id) into real_n, senders
    from public.orders where student_id = p_student and status = 'delivered' and distance_km >= 1;
  if real_n < s.referral_min_deliveries or senders < least(3, s.referral_min_deliveries) then
    return 0;
  end if;
  update public.student_profiles set referral_rewarded = true where id = p_student;
  if s.referral_bonus > 0 then
    insert into public.ledger(student_id, amount, kind, note) values (p_student, s.referral_bonus, 'bonus', 'مكافأة دعوة: كمّلت ' || s.referral_min_deliveries || ' توصيلات');
    paid := paid + s.referral_bonus;
  end if;
  seen := array[p_student];
  cur := sp.referred_by;
  while cur is not null and not (cur = any(seen)) and depth <= 100 and (s.referral_max_depth = 0 or depth <= s.referral_max_depth) loop
    amt := case when depth = 1 then s.referral_bonus else s.referral_upline_bonus end;
    if amt > 0 then
      insert into public.ledger(student_id, amount, kind, note)
      values (cur, amt, 'bonus', case when depth = 1 then 'مكافأة دعوة: صاحبك كمّل ' || s.referral_min_deliveries || ' توصيلات'
                                      else 'مكافأة سلسلة الدعوات (المستوى ' || depth || ')' end);
      paid := paid + amt;
    end if;
    seen := seen || cur;
    select referred_by into cur from public.student_profiles where id = cur;
    depth := depth + 1;
  end loop;
  return paid;
end $$;

-- ---------------------------------------------------------------------
--  C5) لينك التتبع (وفيه الكود) لصلاحية إدارة الطلبات بس
-- ---------------------------------------------------------------------

create or replace function public.admin_order_detail(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.orders; r jsonb;
begin
  if not (public.has_perm('orders.view') or public.has_perm('payments.confirm')) then raise exception 'NO_PERMISSION'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  select jsonb_build_object(
    'order', to_jsonb(o),
    'sender', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone, 'email', u.email, 'role', p.role,
                 'blocked', p.blocked, 'store', m.store_name, 'store_label', m.store_label,
                 'orders_total', (select count(*) from public.orders x where x.creator_id = p.id))
               from public.profiles p left join auth.users u on u.id = p.id left join public.merchant_profiles m on m.id = p.id where p.id = o.creator_id),
    'student', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone, 'email', u.email, 'blocked', p.blocked,
                 'faculty', sp.faculty, 'study_year', sp.study_year, 'rating', sp.rating_avg, 'deliveries', sp.deliveries_count,
                 'avatar_path', sp.avatar_path, 'home_area', sp.home_area)
               from public.profiles p left join auth.users u on u.id = p.id join public.student_profiles sp on sp.id = p.id where p.id = o.student_id),
    'payment', (select jsonb_build_object('amount', y.amount, 'method', y.method, 'reference', y.reference, 'status', y.status,
                 'confirmed_at', y.confirmed_at, 'confirmed_by', (select full_name from public.profiles b where b.id = y.confirmed_by))
               from public.payments y where y.order_id = o.id),
    'staff_created_by', (select full_name from public.profiles b where b.id = o.created_by_staff),
    'tracking_token', case when public.has_perm('orders.manage') then (select tracking_token from public.order_secrets s where s.order_id = o.id) end,
    'delivery_code', case when public.has_perm('orders.manage') then (select delivery_code from public.order_secrets s where s.order_id = o.id) end,
    'events', coalesce((select jsonb_agg(jsonb_build_object('at', e.created_at, 'kind', e.kind, 'note', e.note,
                 'actor', coalesce(a.full_name, case when e.actor_id is null then null end),
                 'actor_role', case when st.id is not null then 'staff' when a.id = o.student_id then 'student'
                                    when a.id = o.creator_id then 'sender' when a.id is not null then a.role::text
                when e.kind = 'issue' then 'recipient' else 'system' end,
                 'actor_title', st.title) order by e.created_at)
               from public.order_events e left join public.profiles a on a.id = e.actor_id left join public.staff st on st.id = e.actor_id
               where e.order_id = o.id), '[]'::jsonb),
    'issues', coalesce((select jsonb_agg(to_jsonb(i) order by i.created_at) from public.issues i where i.order_id = o.id), '[]'::jsonb),
    'ratings', coalesce((select jsonb_agg(jsonb_build_object('by', rt.rater_kind, 'stars', rt.stars, 'comment', rt.comment)) from public.ratings rt where rt.order_id = o.id), '[]'::jsonb)
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
--  C9) الحظر الكامل: الطلبات اللي قبلها ترجع لغيره، ومايتوزعلوش طلبات تاني
-- ---------------------------------------------------------------------

create or replace function public.admin_set_blocked(p_user uuid, p_blocked boolean, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare p public.profiles;
begin
  perform public.assert_perm('people.block');
  select * into p from public.profiles where id = p_user for update;
  if p.id is null then raise exception 'NOT_FOUND'; end if;
  if p.role = 'admin' then raise exception 'NOT_ALLOWED'; end if;            -- حسابات الفريق مش بتتحظر من هنا
  if coalesce(p_blocked, false) and coalesce(trim(p_reason), '') = '' then raise exception 'REASON_REQUIRED'; end if;
  update public.profiles set blocked = coalesce(p_blocked, false),
         blocked_reason = case when p_blocked then left(trim(p_reason), 300) end,
         blocked_at = case when p_blocked then now() end,
         blocked_by = case when p_blocked then auth.uid() end
   where id = p_user;
  if p_blocked then
    update public.student_profiles set is_online = false where id = p_user;
    delete from public.order_requests where student_id = p_user;
    -- اللي قبلها ولسه مااستلمهاش ترجع لطلبة تانيين (اللي معاه فعلاً بيسلّمها عادي عشان الطرد مايضيعش)
    insert into public.order_events(order_id, actor_id, kind, note)
      select id, auth.uid(), 'released', 'الطلب رجع للطلبة بعد إيقاف حساب الطالب' from public.orders
       where student_id = p_user and status = 'accepted';
    update public.orders set status = 'waiting', student_id = null, accepted_at = null
     where student_id = p_user and status = 'accepted';
  end if;
  -- الدخول نفسه: Supabase بيرفض أي دخول أو تجديد جلسة لحساب محظور
  begin
    update auth.users set banned_until = case when p_blocked then 'infinity'::timestamptz else null end where id = p_user;
  exception when others then null;   -- بيئة من غير العمود ده: التطبيق بيقفل برضه من profiles.blocked
  end;
  if p_blocked then                  -- نقفل الجلسات المفتوحة
    begin delete from auth.refresh_tokens where user_id = p_user::text; exception when others then null; end;
    begin delete from auth.sessions where user_id = p_user; exception when others then null; end;
  end if;
  perform public._staff_log(case when p_blocked then 'blocked' else 'unblocked' end, p_user, p_reason);
end $$;
create or replace function public.smart_dispatch_run()
returns int language plpgsql security definer set search_path = public as $$
declare s public.settings; o record; first_req timestamptz; best uuid; sc numeric; n int := 0;
begin
  select * into s from public.settings where id = 1;
  if s.dispatch_mode <> 'smart' then return 0; end if;
  for o in select * from public.orders where status = 'requested' and pickup_at > now() for update skip locked loop
    select min(created_at) into first_req from public.order_requests where order_id = o.id;
    if first_req is null then continue; end if;
    if first_req + make_interval(mins => greatest(s.smart_wait_min, 0)) > now() and o.pickup_at > now() + interval '45 minutes' then
      continue;
    end if;
    select r.student_id, public.dispatch_score(o.id, r.student_id) into best, sc
      from public.order_requests r join public.student_profiles sp on sp.id = r.student_id
      join public.profiles pr on pr.id = r.student_id
     where r.order_id = o.id and sp.verification = 'approved' and not pr.blocked
       and (select count(*) from public.orders x where x.student_id = r.student_id and x.status in ('accepted','picked_up')) < s.max_active_per_student
     order by 2 desc, r.created_at limit 1;
    if best is null then continue; end if;
    update public.orders set status = 'accepted', student_id = best, accepted_at = now() where id = o.id;
    delete from public.order_requests where order_id = o.id;
    insert into public.order_events(order_id, kind, note) values (o.id, 'assigned', 'السيستم اختار الأنسب (درجة ' || sc || ' من 100)');
    n := n + 1;
  end loop;
  return n;
end $$;
create or replace function public.admin_assign(p_order uuid, p_student uuid)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  perform public.assert_perm('orders.manage');
  if not exists (select 1 from public.student_profiles where id = p_student and verification = 'approved') then
    raise exception 'STUDENT_NOT_APPROVED'; end if;
  if exists (select 1 from public.profiles where id = p_student and blocked) then raise exception 'BLOCKED'; end if;
  select * into o from public.orders where id = p_order for update;
  if o.status not in ('waiting','requested') then raise exception 'BAD_STATE'; end if;
  update public.orders set status = 'accepted', student_id = p_student, accepted_at = now() where id = o.id;
  delete from public.order_requests where order_id = o.id;
  perform public.log_event(o.id, 'assigned', 'الفريق وزّع الطلب');
end $$;
create or replace function public.admin_candidates(p_order uuid)
returns table (student_id uuid, full_name text, score numeric, fit_km numeric, requested boolean, online boolean,
               rating numeric, deliveries int, active int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare o public.orders;
begin
  perform public.assert_perm('orders.view');
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  return query
    select c.* from (
      select sp.id as sid, p.full_name as fname, public.dispatch_score(o.id, sp.id) as sc,
             round(public.fit_km(sp, o.pickup_lat, o.pickup_lng, o.dropoff_lat, o.dropoff_lng)::numeric, 1) as fk,
             exists (select 1 from public.order_requests r where r.order_id = o.id and r.student_id = sp.id) as req,
             sp.is_online as onl, sp.rating_avg as rt, sp.deliveries_count as dc,
             (select count(*)::int from public.orders x where x.student_id = sp.id and x.status in ('accepted','picked_up')) as act
        from public.student_profiles sp join public.profiles p on p.id = sp.id
       where sp.verification = 'approved' and not p.blocked
    ) c
    order by c.req desc, c.sc desc
    limit 30;
end $$;

-- ---------------------------------------------------------------------
--  M1) الطالب مايقبلش أكتر من الحد حتى لو داس كذا مرة في نفس اللحظة
-- ---------------------------------------------------------------------

create or replace function public.accept_order(p_order uuid)
returns text language plpgsql security definer set search_path = public as $$
declare sp public.student_profiles; s public.settings; o public.orders; active int;
begin
  sp := public.assert_approved_student();
  if not sp.is_online then raise exception 'OFFLINE'; end if;
  select * into s from public.settings where id = 1;
  perform 1 from public.student_profiles where id = sp.id for update;   -- طابور: طلب ورا طلب لنفس الطالب
  select count(*) into active from public.orders where student_id = sp.id and status in ('accepted','picked_up');
  if active >= s.max_active_per_student then raise exception 'TOO_MANY_ACTIVE'; end if;

  select * into o from public.orders where id = p_order for update;
  if o.id is null or o.status not in ('waiting','requested') or o.pickup_at <= now() then raise exception 'ORDER_TAKEN'; end if;

  if s.dispatch_mode in ('ops','smart') then
    insert into public.order_requests(order_id, student_id) values (o.id, sp.id) on conflict do nothing;
    update public.orders set status = 'requested' where id = o.id and status = 'waiting';
    perform public.log_event(o.id, 'requested',
      case when s.dispatch_mode = 'smart' then 'طالب طلب الطلب، والسيستم هيختار الأنسب' else 'طالب طلب الطلب ومستني توزيع الفريق' end);
    return 'requested';
  end if;

  update public.orders set status = 'accepted', student_id = sp.id, accepted_at = now() where id = o.id;
  perform public.log_event(o.id, 'accepted', 'طالب قبل الطلب');
  return 'accepted';
end $$;

-- ---------------------------------------------------------------------
--  M2) التسوية والتعويض مايسحبوش أكتر من الرصيد لو اتداسوا مرتين
-- ---------------------------------------------------------------------

create or replace function public.admin_record_payout(p_student uuid, p_amount int, p_reference text)
returns void language plpgsql security definer set search_path = public as $$
declare bal int;
begin
  perform public.assert_perm('payouts');
  perform pg_advisory_xact_lock(hashtext('payout:' || p_student::text));
  select coalesce(sum(amount),0) into bal from public.ledger where student_id = p_student;
  if p_amount <= 0 or p_amount > bal then raise exception 'BAD_AMOUNT'; end if;
  insert into public.ledger(student_id, amount, kind, note, created_by)
  values (p_student, -p_amount, 'payout', coalesce(p_reference, 'InstaPay'), auth.uid());
end $$;
create or replace function public.admin_compensate_issue(p_id bigint, p_amount int, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare i public.issues; o public.orders; s public.settings; cap int; bal int;
begin
  if not (public.has_perm('payouts') or public.has_perm('*')) then raise exception 'NO_PERMISSION'; end if;
  perform pg_advisory_xact_lock(hashtext('fund'));
  select * into i from public.issues where id = p_id for update;
  if i.id is null then raise exception 'NOT_FOUND'; end if;
  if i.compensation > 0 then raise exception 'BAD_STATE'; end if;
  select * into o from public.orders where id = i.order_id;
  select * into s from public.settings where id = 1;
  cap := least(s.fund_max_cover, case when o.declared_value > 0 then o.declared_value else s.fund_undeclared_cover end);
  select coalesce(sum(amount), 0) into bal from public.fund_ledger;
  if p_amount is null or p_amount <= 0 or p_amount > cap or p_amount > bal then raise exception 'BAD_AMOUNT'; end if;
  insert into public.fund_ledger(order_id, issue_id, amount, kind, note, created_by)
  values (o.id, i.id, -p_amount, 'claim', coalesce(nullif(trim(p_note), ''), 'تعويض مشكلة #' || i.id), auth.uid());
  update public.issues set compensation = p_amount, status = 'resolved', resolved_at = now(), updated_at = now(),
         resolution = coalesce(nullif(trim(p_note), ''), resolution, 'اتعوّض من صندوق الضمان'), assignee = coalesce(assignee, auth.uid())
   where id = i.id;
  insert into public.order_events(order_id, actor_id, kind, note) values (o.id, auth.uid(), 'compensated', p_amount || ' ج');
end $$;

-- ---------------------------------------------------------------------
--  M3) طريق الطالب: 500 نقطة بالكتير وجوه إسكندرية وما حواليها
-- ---------------------------------------------------------------------

create or replace function public.guard_route_path() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.route_path is null or new.route_path is not distinct from old.route_path then return new; end if;
  if jsonb_typeof(new.route_path) <> 'array' or jsonb_array_length(new.route_path) > 500 then raise exception 'BAD_LOCATION'; end if;
  if exists (select 1 from jsonb_array_elements(new.route_path) e
              where jsonb_typeof(e) <> 'array' or jsonb_array_length(e) <> 2
                 or (e->>0)::double precision not between 30.6 and 31.7
                 or (e->>1)::double precision not between 29.3 and 30.4) then
    raise exception 'BAD_LOCATION';
  end if;
  return new;
end $$;
drop trigger if exists student_route_path on public.student_profiles;
create trigger student_route_path before update of route_path on public.student_profiles
  for each row execute function public.guard_route_path();

-- ---------------------------------------------------------------------
--  M4) التاجر/العميل مايشوفش بيانات الطالب بعد الطلب (رقمه بيظهر طول ما الطلب شغال بس، من order_hero)
-- ---------------------------------------------------------------------

drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid()
         or public.has_perm('orders.view') or public.has_perm('verify') or public.has_perm('payouts')
         or public.has_perm('payments.confirm') or public.has_perm('people.view'));

-- ---------------------------------------------------------------------
--  M5 + M6 + M7) الشغل الدوري: أونلاين وهمي، وطلب اتقبل ومحدش استلمه، والطلبات اللي ميعادها فات
-- ---------------------------------------------------------------------

create or replace function public.run_housekeeping()
returns jsonb language plpgsql security definer set search_path = public as $$
declare e int; a int; r int; off int;
begin
  -- طالب مقفّل التطبيق من 20 دقيقة ومعهوش طلب: مش أونلاين
  with x as (
    update public.student_profiles sp set is_online = false
      from public.profiles p
     where p.id = sp.id and sp.is_online
       and coalesce(p.last_seen_at, '-infinity'::timestamptz) < now() - interval '20 minutes'
       and not exists (select 1 from public.orders o where o.student_id = sp.id and o.status in ('accepted','picked_up'))
    returning sp.id)
  select count(*) into off from x;
  -- طلب اتقبل ومااستلمش بعد ميعاده بنص ساعة: يرجع (ولو الميعاد فات، بيخلص وفلوسه ترجع تحت)
  with y as (
    select id from public.orders where status = 'accepted' and pickup_at < now() - interval '30 minutes' for update skip locked),
  ev as (
    insert into public.order_events(order_id, kind, note)
      select id, 'released', 'اتسحب تلقائي: الطالب مااستلمش الطرد في ميعاده' from y returning order_id)
  update public.orders o set status = 'waiting', student_id = null, accepted_at = null
    from y where o.id = y.id;
  get diagnostics r = row_count;
  e := public.expire_overdue();
  a := public.smart_dispatch_run();
  return jsonb_build_object('expired', e, 'assigned', a, 'released', r, 'offline', off);
end $$;

-- ---------------------------------------------------------------------
--  S) مستندات التوثيق مش بتتغير بعد ما الطالب يتوثّق + حد معقول لطول الاسم
-- ---------------------------------------------------------------------

create or replace function public.guard_verified_docs() returns trigger
language plpgsql set search_path = public as $$
begin
  if old.verification = 'approved' and auth.uid() = old.id
     and (new.id_doc_path is distinct from old.id_doc_path or new.selfie_path is distinct from old.selfie_path
          or new.card_path is distinct from old.card_path) then
    raise exception 'NOT_ALLOWED';
  end if;
  return new;
end $$;
drop trigger if exists student_docs_locked on public.student_profiles;
create trigger student_docs_locked before update of id_doc_path, selfie_path, card_path on public.student_profiles
  for each row execute function public.guard_verified_docs();

alter table public.profiles drop constraint if exists profiles_name_len;
alter table public.profiles add constraint profiles_name_len check (char_length(full_name) <= 120) not valid;
alter table public.profiles drop constraint if exists profiles_phone_len;
alter table public.profiles add constraint profiles_phone_len check (phone is null or char_length(phone) <= 20) not valid;

-- ---------------------------------------------------------------------
--  تاب الحسابات مايقعش لو حساب ناقصه صف بياناته
-- ---------------------------------------------------------------------
create or replace function public.admin_people(p_role text, p_export boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare r jsonb; since date := (now() at time zone 'Africa/Cairo')::date - 29;
begin
  perform public.assert_perm('people.view');
  if p_export then perform public.assert_perm('people.export'); end if;
  if p_role not in ('student','merchant','customer') then raise exception 'BAD_STATE'; end if;
  select coalesce(jsonb_agg(row order by (row->>'created_at') desc), '[]'::jsonb) into r from (
    select jsonb_build_object(
      'id', p.id, 'role', p.role, 'full_name', p.full_name, 'phone', p.phone, 'email', u.email,
      'created_at', p.created_at, 'last_seen_at', p.last_seen_at,
      'blocked', p.blocked, 'blocked_reason', p.blocked_reason, 'blocked_at', p.blocked_at,
      'blocked_by_name', (select full_name from public.profiles b where b.id = p.blocked_by),
      'active_days_30', (select count(*) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'minutes_30', (select coalesce(sum(minutes), 0) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'opens_30', (select coalesce(sum(opens), 0) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'issues', (select count(*) from public.issues i where i.opened_by = p.id)
    )
    || coalesce(case p.role
      when 'student' then (select jsonb_build_object(
          'university', sp.university, 'faculty', sp.faculty, 'study_year', sp.study_year,
          'verification', sp.verification, 'rejection_reason', sp.rejection_reason, 'is_online', sp.is_online,
          'match_mode', sp.match_mode, 'route_a', sp.route_a_label, 'route_b', sp.route_b_label, 'radius_km', sp.route_radius_km,
          'home_area', sp.home_area, 'work_pref', sp.work_pref, 'free_times', sp.free_times, 'pains', sp.pains, 'needs', sp.needs,
          'survey_at', sp.survey_at, 'pilot', sp.pilot,
          'deliveries', sp.deliveries_count, 'rating', sp.rating_avg, 'payout_handle', sp.payout_handle,
          'balance', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id),
          'earned_total', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id and l.kind in ('earning','bonus')),
          'bonus_total', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id and l.kind = 'bonus'),
          'ref_code', sp.ref_code, 'referred_by', (select full_name from public.profiles x where x.id = sp.referred_by),
          'invited', (select count(*) from public.student_profiles c where c.referred_by = sp.id),
          'releases_30', (select count(*) from public.order_events e where e.actor_id = sp.id and e.kind = 'released' and e.created_at > now() - interval '30 days'),
          'avatar_path', sp.avatar_path, 'id_doc_path', sp.id_doc_path, 'selfie_path', sp.selfie_path, 'card_path', sp.card_path)
        from public.student_profiles sp where sp.id = p.id)
      when 'merchant' then (select jsonb_build_object('store_name', m.store_name, 'store_label', m.store_label,
          'store_lat', m.store_lat, 'store_lng', m.store_lng) from public.merchant_profiles m where m.id = p.id)
      else '{}'::jsonb end, '{}'::jsonb)   -- بيانات ناقصة: صف كامل برضه مش null
    || case when p.role in ('merchant','customer') then jsonb_build_object(
          'orders_total', (select count(*) from public.orders o where o.creator_id = p.id),
          'orders_delivered', (select count(*) from public.orders o where o.creator_id = p.id and o.status = 'delivered'),
          'orders_cancelled', (select count(*) from public.orders o where o.creator_id = p.id and o.status in ('cancelled','expired')),
          'spend_total', (select coalesce(sum(price), 0) from public.orders o where o.creator_id = p.id and o.status = 'delivered'),
          'last_order_at', (select max(created_at) from public.orders o where o.creator_id = p.id),
          'saved_recipients', (select count(*) from public.saved_recipients s where s.owner_id = p.id))
      else '{}'::jsonb end as row
    from public.profiles p left join auth.users u on u.id = p.id
    where p.role::text = p_role
  ) x;
  if p_export then perform public._staff_log('export_' || p_role, null, jsonb_array_length(r) || ' rows'); end if;
  return r;
end $$;

-- ---------------------------------------------------------------------
--  الصلاحيات (نفس آخر 0012 + اللي اتقفل هنا)
-- ---------------------------------------------------------------------

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
revoke execute on function public._new_order(public.profiles, text, double precision, double precision, text, double precision, double precision,
  text, text, public.parcel_size, text, text, timestamptz, text, int, boolean, uuid) from authenticated;
revoke execute on function public._pay_referrals(uuid) from authenticated;
revoke execute on function public._open_issue(uuid, text, text, text, uuid) from authenticated;
revoke execute on function public._staff_log(text, uuid, text) from authenticated;
revoke execute on function public.road_km(double precision, double precision, double precision, double precision) from authenticated;
revoke execute on function public.log_event(uuid, text, text) from authenticated;
revoke execute on function public.dispatch_score(uuid, uuid) from authenticated;
revoke execute on function public.guard_order_distance() from authenticated;
revoke execute on function public.guard_route_path() from authenticated;
revoke execute on function public.guard_verified_docs() from authenticated;
grant execute on function public.get_tracking(text) to anon;
grant execute on function public.rate_by_token(text, int, text) to anon;
grant execute on function public.get_tracking_trail(text) to anon;
grant execute on function public.report_issue_by_token(text, text, text) to anon;
grant execute on function public.in_service_area(double precision, double precision) to anon, authenticated;

-- #####################################################################
-- ##  0014_accounts_payments_ratings.sql
-- #####################################################################

-- =====================================================================
--  0014 — طلبات عمرو (2 أكتوبر 2026)
--   1) الدفع: المرسل يختار InstaPay أو محفظة، والطالب يختار هيقبض على إيه
--   2) التقييم: يتعدّل 24 ساعة، اختيارات سريعة + تعليق، الطالب يشوف الآراء من غير أسماء،
--      والمرسل/المستلم يشوفوا آراء الناس في الطالب اللي جايلهم، والفريق يخفي التقييم الظالم
--   3) الحسابات من لوحة الفريق: إضافة حساب، كلمة سر مؤقتة لما حد ينسى، أرشفة/مسح
--   4) المؤشرات بتوقيت القاهرة
--  شغّله بعد 0013. آمن لو اتشغّل أكتر من مرة، ومش بيمسح بيانات.
-- =====================================================================

-- ---------------------------------------------------------------------
--  1) طريقة الدفع: InstaPay أو محفظة (للمرسل وهو بيدفع، وللطالب وهو بيقبض)
-- ---------------------------------------------------------------------

alter table public.settings add column if not exists wallet_number text;
alter table public.student_profiles add column if not exists payout_method text not null default 'instapay';
alter table public.student_profiles drop constraint if exists student_profiles_payout_method_check;
alter table public.student_profiles add constraint student_profiles_payout_method_check check (payout_method in ('instapay','wallet'));
grant update (payout_method) on public.student_profiles to authenticated;
alter table public.payments drop constraint if exists payments_method_check;
alter table public.payments add constraint payments_method_check check (method in ('instapay','wallet')) not valid;

create or replace function public.admin_update_settings(p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.assert_perm('settings');
  update public.settings set
    dispatch_mode    = coalesce(p->>'dispatch_mode', dispatch_mode),
    commission_pct   = coalesce((p->>'commission_pct')::numeric, commission_pct),
    min_price        = coalesce((p->>'min_price')::int, min_price),
    max_price        = coalesce((p->>'max_price')::int, max_price),
    base_fee         = coalesce((p->>'base_fee')::numeric, base_fee),
    per_km           = coalesce((p->>'per_km')::numeric, per_km),
    band1_km         = coalesce((p->>'band1_km')::numeric, band1_km),
    band2_km         = coalesce((p->>'band2_km')::numeric, band2_km),
    per_km2          = coalesce((p->>'per_km2')::numeric, per_km2),
    per_km3          = coalesce((p->>'per_km3')::numeric, per_km3),
    payout_threshold = coalesce((p->>'payout_threshold')::int, payout_threshold),
    instapay_handle  = coalesce(p->>'instapay_handle', instapay_handle),
    wallet_number    = case when p ? 'wallet_number' then nullif(regexp_replace(coalesce(p->>'wallet_number', ''), '\D', '', 'g'), '') else wallet_number end,
    require_payment_confirmation = coalesce((p->>'require_payment_confirmation')::boolean, require_payment_confirmation),
    pilot_start      = coalesce((nullif(p->>'pilot_start', ''))::date, pilot_start),
    pilot_days       = coalesce((p->>'pilot_days')::int, pilot_days),
    target_merchants = coalesce((p->>'target_merchants')::int, target_merchants),
    target_reorders  = coalesce((p->>'target_reorders')::int, target_reorders),
    target_students  = coalesce((p->>'target_students')::int, target_students),
    target_success   = coalesce((p->>'target_success')::int, target_success),
    max_distance_km  = coalesce((p->>'max_distance_km')::numeric, max_distance_km),
    routing_url      = coalesce(p->>'routing_url', routing_url),
    ops_whatsapp     = case when p ? 'ops_whatsapp' then nullif(regexp_replace(coalesce(p->>'ops_whatsapp', ''), '\D', '', 'g'), '') else ops_whatsapp end,
    smart_wait_min   = coalesce((p->>'smart_wait_min')::int, smart_wait_min),
    alert_max_km     = coalesce((p->>'alert_max_km')::numeric, alert_max_km),
    alert_surcharge  = coalesce((p->>'alert_surcharge')::int, alert_surcharge),
    fund_per_order   = coalesce((p->>'fund_per_order')::int, fund_per_order),
    fund_max_cover   = coalesce((p->>'fund_max_cover')::int, fund_max_cover),
    fund_undeclared_cover   = coalesce((p->>'fund_undeclared_cover')::int, fund_undeclared_cover),
    referral_bonus          = coalesce((p->>'referral_bonus')::int, referral_bonus),
    referral_upline_bonus   = coalesce((p->>'referral_upline_bonus')::int, referral_upline_bonus),
    referral_min_deliveries = coalesce((p->>'referral_min_deliveries')::int, referral_min_deliveries),
    referral_max_depth      = coalesce((p->>'referral_max_depth')::int, referral_max_depth),
    updated_at = now()
  where id = 1;
end $$;
drop function if exists public.create_order(text, double precision, double precision, text, double precision, double precision,
  text, text, public.parcel_size, text, text, timestamptz, text, int);
create or replace function public.create_order(
  p_pickup_label text, p_pickup_lat double precision, p_pickup_lng double precision,
  p_dropoff_label text, p_dropoff_lat double precision, p_dropoff_lng double precision,
  p_recipient_name text, p_recipient_phone text,
  p_size public.parcel_size, p_contents text, p_notes text,
  p_pickup_at timestamptz, p_payment_reference text,
  p_declared_value int default 0, p_payment_method text default 'instapay')
returns table (order_id uuid, order_no text, tracking_token text, price int)
language plpgsql security definer set search_path = public as $$
declare me public.profiles; r record;
begin
  if coalesce(p_payment_method, 'instapay') not in ('instapay','wallet') then raise exception 'BAD_STATE'; end if;
  select * into me from public.profiles where id = auth.uid();
  for r in select * from public._new_order(me, p_pickup_label, p_pickup_lat, p_pickup_lng,
    p_dropoff_label, p_dropoff_lat, p_dropoff_lng, p_recipient_name, p_recipient_phone, p_size, p_contents, p_notes,
    p_pickup_at, p_payment_reference, p_declared_value, false, null) loop
    update public.payments set method = coalesce(p_payment_method, 'instapay') where payments.order_id = r.order_id;
    order_id := r.order_id; order_no := r.order_no; tracking_token := r.tracking_token; price := r.price;
    return next;
  end loop;
end $$;
drop function if exists public.admin_balances();   -- 0014 adds payout_method: re-running must not fail
create or replace function public.admin_balances()
returns table (student_id uuid, full_name text, phone text, payout_handle text, payout_method text, balance int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform public.assert_perm('payouts');
  return query
    select p.id, p.full_name, p.phone, sp.payout_handle, sp.payout_method, coalesce(sum(l.amount),0)::int
    from public.student_profiles sp join public.profiles p on p.id = sp.id
    left join public.ledger l on l.student_id = sp.id
    group by p.id, p.full_name, p.phone, sp.payout_handle, sp.payout_method
    having coalesce(sum(l.amount),0) > 0
    order by 6 desc;
end $$;

-- ---------------------------------------------------------------------
--  2) التقييم: يتعدّل 24 ساعة، اختيارات سريعة + تعليق، والفريق يقدر يخفي تقييم ظالم
-- ---------------------------------------------------------------------

alter table public.ratings
  add column if not exists tags       text[],
  add column if not exists hidden     boolean not null default false,
  add column if not exists hidden_by  uuid references public.profiles(id) on delete set null,
  add column if not exists hidden_at  timestamptz,
  add column if not exists updated_at timestamptz;

-- المتوسط من التقييمات الظاهرة بس
create or replace function public.refresh_student_rating(p_student uuid)
returns void language sql security definer set search_path = public as $$
  update public.student_profiles
     set rating_avg = coalesce((select round(avg(stars)::numeric, 2) from public.ratings where ratee_id = p_student and not hidden), 5)
   where id = p_student;
$$;

create or replace function public._clean_tags(p text[]) returns text[]
language sql immutable as $$
  select coalesce(array_agg(distinct t), '{}') from unnest(coalesce(p, '{}')) t
   where t in ('on_time','polite','careful','quick_reply','late','rude','damaged','no_reply');
$$;

-- تقييم واحد لكل طرف، يتعدّل لحد 24 ساعة بعد التسليم
create or replace function public._save_rating(o public.orders, p_kind text, p_stars int, p_comment text, p_tags text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if o.status <> 'delivered' or o.student_id is null then raise exception 'NOT_ALLOWED'; end if;
  if p_stars is null or p_stars not between 1 and 5 then raise exception 'BAD_STATE'; end if;
  if exists (select 1 from public.ratings where order_id = o.id and rater_kind = p_kind)
     and coalesce(o.delivered_at, now()) < now() - interval '24 hours' then
    raise exception 'TOO_LATE';
  end if;
  insert into public.ratings(order_id, rater_kind, ratee_id, stars, comment, tags)
  values (o.id, p_kind, o.student_id, p_stars, nullif(left(trim(coalesce(p_comment, '')), 300), ''), public._clean_tags(p_tags))
  on conflict (order_id, rater_kind) do update
     set stars = excluded.stars, comment = excluded.comment, tags = excluded.tags, updated_at = now();
  perform public.refresh_student_rating(o.student_id);
end $$;

drop function if exists public.rate_order_as_sender(uuid, int, text);
create or replace function public.rate_order_as_sender(p_order uuid, p_stars int, p_comment text default null, p_tags text[] default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order and creator_id = auth.uid();
  if o.id is null then raise exception 'NOT_ALLOWED'; end if;
  perform public._save_rating(o, 'sender', p_stars, p_comment, p_tags);
end $$;

-- لينك المستلم: لو اللي فاتحه هو صاحب الطلب نفسه، بيتسجل كتقييم المرسل (مايقيّمش مرتين)
drop function if exists public.rate_by_token(text, int, text);
create or replace function public.rate_by_token(p_token text, p_stars int, p_comment text default null, p_tags text[] default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select o2.* into o from public.orders o2 join public.order_secrets s on s.order_id = o2.id
   where s.tracking_token = p_token and length(p_token) >= 24;
  if o.id is null then raise exception 'NOT_ALLOWED'; end if;
  perform public._save_rating(o, case when auth.uid() is not null and auth.uid() = o.creator_id then 'sender' else 'recipient' end,
                              p_stars, p_comment, p_tags);
end $$;

-- التقييم اللي عملته (عشان النجوم ماترجعش صفر، وأقدر أعدّله)
create or replace function public.my_order_rating(p_order uuid)
returns table (stars int, comment text, tags text[], editable boolean)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare o public.orders;
begin
  select * into o from public.orders where id = p_order and creator_id = auth.uid();
  if o.id is null then return; end if;
  return query select r.stars, r.comment, r.tags, coalesce(o.delivered_at, now()) > now() - interval '24 hours'
    from public.ratings r where r.order_id = o.id and r.rater_kind = 'sender';
end $$;

create or replace function public.rating_by_token(p_token text)
returns table (stars int, comment text, tags text[], editable boolean)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare o public.orders; k text;
begin
  select o2.* into o from public.orders o2 join public.order_secrets s on s.order_id = o2.id
   where s.tracking_token = p_token and length(p_token) >= 24;
  if o.id is null then return; end if;
  k := case when auth.uid() is not null and auth.uid() = o.creator_id then 'sender' else 'recipient' end;
  return query select r.stars, r.comment, r.tags, coalesce(o.delivered_at, now()) > now() - interval '24 hours'
    from public.ratings r where r.order_id = o.id and r.rater_kind = k;
end $$;

-- آراء الناس في الطالب (من غير أسماء): للطالب نفسه، ولصاحب الطلب والمستلم اللي هو بيوصّلهم
create or replace function public._hero_reviews(p_student uuid, p_limit int)
returns table (stars int, tags text[], comment text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select r.stars, r.tags, r.comment, coalesce(r.updated_at, r.created_at)
    from public.ratings r
   where r.ratee_id = p_student and not r.hidden and (r.comment is not null or coalesce(array_length(r.tags, 1), 0) > 0)
   order by coalesce(r.updated_at, r.created_at) desc
   limit least(greatest(coalesce(p_limit, 5), 1), 50);
$$;
create or replace function public.my_reviews()
returns table (stars int, tags text[], comment text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select * from public._hero_reviews(auth.uid(), 30);
$$;
create or replace function public.hero_reviews(p_order uuid)
returns table (stars int, tags text[], comment text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null or o.student_id is null or not (o.creator_id = auth.uid() or public.has_perm('orders.view')) then return; end if;
  return query select * from public._hero_reviews(o.student_id, 5);
end $$;
create or replace function public.hero_reviews_by_token(p_token text)
returns table (stars int, tags text[], comment text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare o public.orders;
begin
  select o2.* into o from public.orders o2 join public.order_secrets s on s.order_id = o2.id
   where s.tracking_token = p_token and length(p_token) >= 24;
  if o.id is null or o.student_id is null or o.status not in ('accepted','picked_up','delivered') then return; end if;
  return query select * from public._hero_reviews(o.student_id, 5);
end $$;

-- الفريق: كل التقييمات بكل بياناتها + إخفاء/إظهار
create or replace function public.admin_reviews(p_student uuid default null, p_max_stars int default 5, p_limit int default 100)
returns table (id bigint, order_id uuid, order_no text, rater_kind text, rater_name text, rater_phone text,
               student_id uuid, student_name text, stars int, tags text[], comment text, hidden boolean,
               hidden_by text, created_at timestamptz, updated_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not (public.has_perm('orders.view') or public.has_perm('people.view')) then raise exception 'NO_PERMISSION'; end if;
  return query
    select r.id, o.id, o.order_no, r.rater_kind,
           case when r.rater_kind = 'sender' then o.sender_name else o.recipient_name end,
           case when r.rater_kind = 'sender' then c.phone else o.recipient_phone end,
           r.ratee_id, st.full_name, r.stars, r.tags, r.comment, r.hidden,
           (select full_name from public.profiles h where h.id = r.hidden_by), r.created_at, r.updated_at
      from public.ratings r join public.orders o on o.id = r.order_id
      left join public.profiles c on c.id = o.creator_id
      left join public.profiles st on st.id = r.ratee_id
     where (p_student is null or r.ratee_id = p_student) and r.stars <= coalesce(p_max_stars, 5)
     order by coalesce(r.updated_at, r.created_at) desc
     limit least(greatest(coalesce(p_limit, 100), 1), 500);
end $$;
create or replace function public.admin_hide_review(p_id bigint, p_hidden boolean)
returns void language plpgsql security definer set search_path = public as $$
declare r public.ratings;
begin
  if not (public.has_perm('orders.manage') or public.has_perm('people.block')) then raise exception 'NO_PERMISSION'; end if;
  update public.ratings set hidden = coalesce(p_hidden, false),
         hidden_by = case when p_hidden then auth.uid() end, hidden_at = case when p_hidden then now() end
   where id = p_id returning * into r;
  if r.id is null then raise exception 'NOT_FOUND'; end if;
  perform public.refresh_student_rating(r.ratee_id);
  perform public._staff_log(case when p_hidden then 'review_hidden' else 'review_shown' end, r.ratee_id, r.stars || '★ ' || coalesce(r.comment, ''));
end $$;
create or replace function public.admin_order_detail(p_order uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o public.orders; r jsonb;
begin
  if not (public.has_perm('orders.view') or public.has_perm('payments.confirm')) then raise exception 'NO_PERMISSION'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'NOT_FOUND'; end if;
  select jsonb_build_object(
    'order', to_jsonb(o),
    'sender', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone, 'email', u.email, 'role', p.role,
                 'blocked', p.blocked, 'store', m.store_name, 'store_label', m.store_label,
                 'orders_total', (select count(*) from public.orders x where x.creator_id = p.id))
               from public.profiles p left join auth.users u on u.id = p.id left join public.merchant_profiles m on m.id = p.id where p.id = o.creator_id),
    'student', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone, 'email', u.email, 'blocked', p.blocked,
                 'faculty', sp.faculty, 'study_year', sp.study_year, 'rating', sp.rating_avg, 'deliveries', sp.deliveries_count,
                 'avatar_path', sp.avatar_path, 'home_area', sp.home_area)
               from public.profiles p left join auth.users u on u.id = p.id join public.student_profiles sp on sp.id = p.id where p.id = o.student_id),
    'payment', (select jsonb_build_object('amount', y.amount, 'method', y.method, 'reference', y.reference, 'status', y.status,
                 'confirmed_at', y.confirmed_at, 'confirmed_by', (select full_name from public.profiles b where b.id = y.confirmed_by))
               from public.payments y where y.order_id = o.id),
    'staff_created_by', (select full_name from public.profiles b where b.id = o.created_by_staff),
    'tracking_token', case when public.has_perm('orders.manage') then (select tracking_token from public.order_secrets s where s.order_id = o.id) end,
    'delivery_code', case when public.has_perm('orders.manage') then (select delivery_code from public.order_secrets s where s.order_id = o.id) end,
    'events', coalesce((select jsonb_agg(jsonb_build_object('at', e.created_at, 'kind', e.kind, 'note', e.note,
                 'actor', coalesce(a.full_name, case when e.actor_id is null then null end),
                 'actor_role', case when st.id is not null then 'staff' when a.id = o.student_id then 'student'
                                    when a.id = o.creator_id then 'sender' when a.id is not null then a.role::text
                when e.kind = 'issue' then 'recipient' else 'system' end,
                 'actor_title', st.title) order by e.created_at)
               from public.order_events e left join public.profiles a on a.id = e.actor_id left join public.staff st on st.id = e.actor_id
               where e.order_id = o.id), '[]'::jsonb),
    'issues', coalesce((select jsonb_agg(to_jsonb(i) order by i.created_at) from public.issues i where i.order_id = o.id), '[]'::jsonb),
    'ratings', coalesce((select jsonb_agg(jsonb_build_object('id', rt.id, 'by', rt.rater_kind, 'stars', rt.stars, 'comment', rt.comment, 'tags', rt.tags, 'hidden', rt.hidden)) from public.ratings rt where rt.order_id = o.id), '[]'::jsonb)
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
--  3) الحسابات من لوحة الفريق: إضافة، كلمة سر مؤقتة، أرشفة/مسح
-- ---------------------------------------------------------------------

alter table public.profiles
  add column if not exists must_change_password boolean not null default false,
  add column if not exists archived boolean not null default false;

-- كلمة سر مؤقتة سهلة تتقري على واتساب (من غير حروف بتتلخبط زي O و0)
create or replace function public._temp_password() returns text
language sql volatile as $$
  select 'Ft-' || string_agg(substr('abcdefghjkmnpqrstuvwxyz23456789', 1 + floor(random() * 31)::int, 1), '')
    from generate_series(1, 7);
$$;

create or replace function public.admin_create_user(p_role text, p_full_name text, p_phone text, p_email text, p_store_name text default null)
returns table (user_id uuid, temp_password text)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare uid uuid := gen_random_uuid(); pw text := public._temp_password(); em text := lower(trim(coalesce(p_email, '')));
begin
  perform public.assert_perm('people.manage');
  if p_role not in ('student','merchant','customer') then raise exception 'BAD_STATE'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'BAD_EMAIL'; end if;
  if coalesce(trim(p_full_name), '') = '' then raise exception 'BAD_STATE'; end if;
  if p_phone is not null and regexp_replace(p_phone, '\D', '', 'g') !~ '^01[0-9]{9}$' then raise exception 'BAD_PHONE'; end if;
  if exists (select 1 from auth.users where lower(email) = em) then raise exception 'EMAIL_EXISTS'; end if;
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', em,
          extensions.crypt(pw, extensions.gen_salt('bf')), now(),
          '{"provider":"email","providers":["email"]}'::jsonb,
          jsonb_build_object('full_name', trim(p_full_name), 'role', p_role,
                             'phone', nullif(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'), ''),
                             'store_name', nullif(trim(coalesce(p_store_name, '')), '')),
          now(), now(), '', '', '', '');
  begin
    insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    values (gen_random_uuid(), uid, uid::text, jsonb_build_object('sub', uid::text, 'email', em, 'email_verified', true),
            'email', now(), now(), now());
  exception when others then null;
  end;
  update public.profiles set must_change_password = true where id = uid;
  perform public._staff_log('created', uid, p_role);
  return query select uid, pw;
end $$;

-- نسي كلمة السر: الفريق يعمل كلمة سر مؤقتة ويبعتها على واتساب، وأول دخول يطلب كلمة سر جديدة
create or replace function public.admin_reset_password(p_user uuid)
returns text language plpgsql security definer set search_path = public as $$
declare p public.profiles; pw text := public._temp_password();
begin
  select * into p from public.profiles where id = p_user;
  if p.id is null or p.archived then raise exception 'NOT_FOUND'; end if;
  if p_user = auth.uid() then raise exception 'NOT_ALLOWED'; end if;            -- كلمة سرك بتغيّرها من زرار "كلمة السر"
  if p.role = 'admin' then perform public.assert_perm('*');                       -- حسابات الفريق: عمرو وشعلان بس
  elsif not (public.has_perm('people.block') or public.has_perm('people.manage')) then raise exception 'NO_PERMISSION';
  end if;
  update auth.users set encrypted_password = extensions.crypt(pw, extensions.gen_salt('bf')), updated_at = now() where id = p_user;
  update public.profiles set must_change_password = true where id = p_user;
  perform public._staff_log('password_reset', p_user, null);
  return pw;
end $$;

create or replace function public.password_changed()
returns void language sql security definer set search_path = public as $$
  update public.profiles set must_change_password = false where id = auth.uid();
$$;

-- مسح حساب: لو ملوش أي حركة يتمسح نهائي، ولو ليه طلبات/فلوس يتأرشف (الدخول يتقفل وبياناته الشخصية تتمسح، والطلبات تفضل)
create or replace function public.admin_remove_user(p_user uuid, p_reason text default null)
returns text language plpgsql security definer set search_path = public as $$
declare p public.profiles; used boolean;
begin
  perform public.assert_perm('people.manage');
  select * into p from public.profiles where id = p_user for update;
  if p.id is null then raise exception 'NOT_FOUND'; end if;
  if p.role = 'admin' or p_user = auth.uid() then raise exception 'NOT_ALLOWED'; end if;
  used := exists (select 1 from public.orders where creator_id = p_user or student_id = p_user)
       or exists (select 1 from public.ledger where student_id = p_user)
       or exists (select 1 from public.order_events where actor_id = p_user)
       or exists (select 1 from public.ratings where ratee_id = p_user)
       or exists (select 1 from public.issues where opened_by = p_user)
       or exists (select 1 from public.student_profiles where referred_by = p_user);
  perform public._staff_log('removed', null, coalesce(p.full_name, '') || ' • ' || coalesce(p.phone, '') || ' • ' || p.role || coalesce(' • ' || nullif(trim(p_reason), ''), ''));
  if not used then
    begin
      delete from auth.users where id = p_user;
      delete from public.profiles where id = p_user;
      return 'deleted';
    exception when foreign_key_violation then null;   -- مربوط بحاجة تانية: نأرشفه بدل المسح
    end;
  end if;
  -- أرشفة
  delete from public.order_requests where student_id = p_user;
  insert into public.order_events(order_id, actor_id, kind, note)
    select id, auth.uid(), 'released', 'الطلب رجع للطلبة بعد أرشفة حساب الطالب' from public.orders where student_id = p_user and status = 'accepted';
  update public.orders set status = 'waiting', student_id = null, accepted_at = null where student_id = p_user and status = 'accepted';
  delete from public.saved_recipients where owner_id = p_user;
  delete from public.saved_places where owner_id = p_user;
  update public.student_profiles set is_online = false, id_doc_path = null, selfie_path = null, card_path = null, avatar_path = null,
         payout_handle = null, here_lat = null, here_lng = null, route_path = null, pains = null, needs = null
   where id = p_user;
  update public.merchant_profiles set store_lat = null, store_lng = null where id = p_user;
  update public.profiles set archived = true, blocked = true, blocked_reason = coalesce(nullif(trim(p_reason), ''), 'حساب مؤرشف'),
         blocked_at = now(), blocked_by = auth.uid(), full_name = 'حساب مؤرشف', phone = null
   where id = p_user;
  begin
    update auth.users set email = 'archived+' || p_user::text || '@deleted.local', banned_until = 'infinity'::timestamptz,
                          raw_user_meta_data = '{}'::jsonb where id = p_user;
  exception when others then
    update auth.users set email = 'archived+' || p_user::text || '@deleted.local', raw_user_meta_data = '{}'::jsonb where id = p_user;
  end;
  begin delete from auth.refresh_tokens where user_id = p_user::text; exception when others then null; end;
  begin delete from auth.sessions where user_id = p_user; exception when others then null; end;
  return 'archived';
end $$;

-- عمرو وشعلان عندهم "*" فبيقدروا. الصلاحية دي ممكن تتدّي لحد تاني من جدول staff

create or replace function public.admin_people(p_role text, p_export boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare r jsonb; since date := (now() at time zone 'Africa/Cairo')::date - 29;
begin
  perform public.assert_perm('people.view');
  if p_export then perform public.assert_perm('people.export'); end if;
  if p_role not in ('student','merchant','customer') then raise exception 'BAD_STATE'; end if;
  select coalesce(jsonb_agg(row order by (row->>'created_at') desc), '[]'::jsonb) into r from (
    select jsonb_build_object(
      'id', p.id, 'role', p.role, 'full_name', p.full_name, 'phone', p.phone, 'email', u.email,
      'created_at', p.created_at, 'last_seen_at', p.last_seen_at,
      'blocked', p.blocked, 'blocked_reason', p.blocked_reason, 'blocked_at', p.blocked_at, 'archived', p.archived,
      'blocked_by_name', (select full_name from public.profiles b where b.id = p.blocked_by),
      'active_days_30', (select count(*) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'minutes_30', (select coalesce(sum(minutes), 0) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'opens_30', (select coalesce(sum(opens), 0) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'issues', (select count(*) from public.issues i where i.opened_by = p.id)
    )
    || coalesce(case p.role
      when 'student' then (select jsonb_build_object(
          'university', sp.university, 'faculty', sp.faculty, 'study_year', sp.study_year,
          'verification', sp.verification, 'rejection_reason', sp.rejection_reason, 'is_online', sp.is_online,
          'match_mode', sp.match_mode, 'route_a', sp.route_a_label, 'route_b', sp.route_b_label, 'radius_km', sp.route_radius_km,
          'home_area', sp.home_area, 'work_pref', sp.work_pref, 'free_times', sp.free_times, 'pains', sp.pains, 'needs', sp.needs,
          'survey_at', sp.survey_at, 'pilot', sp.pilot,
          'deliveries', sp.deliveries_count, 'rating', sp.rating_avg, 'payout_handle', sp.payout_handle, 'payout_method', sp.payout_method,
          'balance', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id),
          'earned_total', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id and l.kind in ('earning','bonus')),
          'bonus_total', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id and l.kind = 'bonus'),
          'ref_code', sp.ref_code, 'referred_by', (select full_name from public.profiles x where x.id = sp.referred_by),
          'invited', (select count(*) from public.student_profiles c where c.referred_by = sp.id),
          'releases_30', (select count(*) from public.order_events e where e.actor_id = sp.id and e.kind = 'released' and e.created_at > now() - interval '30 days'),
          'avatar_path', sp.avatar_path, 'id_doc_path', sp.id_doc_path, 'selfie_path', sp.selfie_path, 'card_path', sp.card_path)
        from public.student_profiles sp where sp.id = p.id)
      when 'merchant' then (select jsonb_build_object('store_name', m.store_name, 'store_label', m.store_label,
          'store_lat', m.store_lat, 'store_lng', m.store_lng) from public.merchant_profiles m where m.id = p.id)
      else '{}'::jsonb end, '{}'::jsonb)   -- بيانات ناقصة: صف كامل برضه مش null
    || case when p.role in ('merchant','customer') then jsonb_build_object(
          'orders_total', (select count(*) from public.orders o where o.creator_id = p.id),
          'orders_delivered', (select count(*) from public.orders o where o.creator_id = p.id and o.status = 'delivered'),
          'orders_cancelled', (select count(*) from public.orders o where o.creator_id = p.id and o.status in ('cancelled','expired')),
          'spend_total', (select coalesce(sum(price), 0) from public.orders o where o.creator_id = p.id and o.status = 'delivered'),
          'last_order_at', (select max(created_at) from public.orders o where o.creator_id = p.id),
          'saved_recipients', (select count(*) from public.saved_recipients s where s.owner_id = p.id))
      else '{}'::jsonb end as row
    from public.profiles p left join auth.users u on u.id = p.id
    where p.role::text = p_role
  ) x;
  if p_export then perform public._staff_log('export_' || p_role, null, jsonb_array_length(r) || ' rows'); end if;
  return r;
end $$;

-- ---------------------------------------------------------------------
--  4) المؤشرات بتوقيت القاهرة (مش جرينتش)
-- ---------------------------------------------------------------------

create or replace function public.admin_kpis()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.settings; r jsonb;
begin
  if not public.has_perm('dashboard') and not public.has_perm('*') then raise exception 'NO_PERMISSION'; end if;
  select * into s from public.settings where id = 1;
  with
  o as (select o.*, p.confirmed_at from public.orders o left join public.payments p on p.order_id = o.id),
  merch as (select m.id, (select count(*) from public.orders x where x.creator_id = m.id and x.status <> 'cancelled') n
              from public.profiles m where m.role = 'merchant'),
  cust  as (select c.id, (select count(*) from public.orders x where x.creator_id = c.id and x.status <> 'cancelled') n
              from public.profiles c where c.role = 'customer'),
  ev as (select kind, count(*) n from public.order_events group by kind),
  days as (select generate_series(greatest(s.pilot_start, (now() at time zone 'Africa/Cairo')::date - 13), (now() at time zone 'Africa/Cairo')::date, interval '1 day')::date d)
  select jsonb_build_object(
    'pilot', jsonb_build_object('start', s.pilot_start, 'days', s.pilot_days,
             'day', greatest(1, least(s.pilot_days, ((now() at time zone 'Africa/Cairo')::date - s.pilot_start) + 1)),
             'target_merchants', s.target_merchants, 'target_reorders', s.target_reorders,
             'target_students', s.target_students, 'target_success', s.target_success),
    'merchants_total',     (select count(*) from merch),
    'merchants_active',    (select count(*) from merch where n >= 1),
    'merchants_reordered', (select count(*) from merch where n >= 2),
    'customers_total',     (select count(*) from cust),
    'customers_repeat',    (select count(*) from cust where n >= 2),
    'students_registered', (select count(*) from public.student_profiles),
    'students_approved',   (select count(*) from public.student_profiles where verification = 'approved'),
    'students_pending',    (select count(*) from public.student_profiles where verification = 'pending'),
    'students_online',     (select count(*) from public.student_profiles where is_online),
    'students_active',     (select count(distinct student_id) from o where status = 'delivered'),
    'orders_total',        (select count(*) from o),
    'orders_merchant',     (select count(*) from o where creator_role = 'merchant'),
    'orders_customer',     (select count(*) from o where creator_role = 'customer'),
    'awaiting_payment',    (select count(*) from o where status = 'awaiting_payment'),
    'waiting',             (select count(*) from o where status in ('waiting','requested')),
    'in_progress',         (select count(*) from o where status in ('accepted','picked_up')),
    'delivered',           (select count(*) from o where status = 'delivered'),
    'expired',             (select count(*) from o where status = 'expired'),
    'cancelled',           (select count(*) from o where status = 'cancelled'),
    'failed_after_accept', (select count(*) from o where status = 'cancelled' and accepted_at is not null),
    'accepted_ever',       (select count(*) from o where accepted_at is not null),
    'median_accept_min',   (select round((percentile_cont(0.5) within group (order by extract(epoch from accepted_at - coalesce(confirmed_at, created_at)) / 60))::numeric, 0)
                              from o where accepted_at is not null),
    'on_time_pickups',     (select count(*) from o where picked_up_at is not null and picked_up_at <= pickup_at + interval '15 minutes'),
    'pickups',             (select count(*) from o where picked_up_at is not null),
    'avg_delivery_min',    (select round(avg(extract(epoch from delivered_at - picked_up_at) / 60)::numeric, 0) from o where delivered_at is not null),
    'gmv',                 (select coalesce(sum(price), 0) from o where status = 'delivered'),
    'revenue',             (select coalesce(sum(commission), 0) from o where status = 'delivered'),
    'student_earnings',    (select coalesce(sum(student_net), 0) from o where status = 'delivered'),
    'avg_net',             (select round(avg(student_net)::numeric, 0) from o where status = 'delivered'),
    'avg_price',           (select round(avg(price)::numeric, 0) from o),
    'avg_rating',          (select round(avg(stars)::numeric, 2) from public.ratings),
    'ratings_count',       (select count(*) from public.ratings),
    'code_failures',       coalesce((select n from ev where kind = 'code_failed'), 0),
    'released',            coalesce((select n from ev where kind = 'released'), 0),
    'issues',              coalesce((select n from ev where kind = 'issue'), 0),
    'lecture_late',        coalesce((select n from ev where kind = 'lecture_late'), 0),
    'daily', (select coalesce(jsonb_agg(jsonb_build_object('d', d,
                'created',   (select count(*) from o where (created_at at time zone 'Africa/Cairo')::date = d),
                'delivered', (select count(*) from o where (delivered_at at time zone 'Africa/Cairo')::date = d)) order by d), '[]'::jsonb) from days)
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------
--  الصلاحيات
-- ---------------------------------------------------------------------

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
revoke execute on function public._new_order(public.profiles, text, double precision, double precision, text, double precision, double precision,
  text, text, public.parcel_size, text, text, timestamptz, text, int, boolean, uuid) from authenticated;
revoke execute on function public._pay_referrals(uuid) from authenticated;
revoke execute on function public._open_issue(uuid, text, text, text, uuid) from authenticated;
revoke execute on function public._staff_log(text, uuid, text) from authenticated;
revoke execute on function public._save_rating(public.orders, text, int, text, text[]) from authenticated;
revoke execute on function public._hero_reviews(uuid, int) from authenticated;
revoke execute on function public._temp_password() from authenticated;
revoke execute on function public.road_km(double precision, double precision, double precision, double precision) from authenticated;
revoke execute on function public.log_event(uuid, text, text) from authenticated;
revoke execute on function public.dispatch_score(uuid, uuid) from authenticated;
revoke execute on function public.guard_order_distance() from authenticated;
revoke execute on function public.guard_route_path() from authenticated;
revoke execute on function public.guard_verified_docs() from authenticated;
grant execute on function public.get_tracking(text) to anon;
grant execute on function public.rate_by_token(text, int, text, text[]) to anon;
grant execute on function public.rating_by_token(text) to anon;
grant execute on function public.hero_reviews_by_token(text) to anon;
grant execute on function public.get_tracking_trail(text) to anon;
grant execute on function public.report_issue_by_token(text, text, text) to anon;
grant execute on function public.in_service_area(double precision, double precision) to anon, authenticated;
alter function public._clean_tags(text[]) set search_path = public;
alter function public._temp_password() set search_path = public;
revoke execute on function public._clean_tags(text[]) from authenticated;


-- #####################################################################
-- ##  0015_payout_both.sql
-- #####################################################################
-- =====================================================================
--  0015: الطالب يقدر يكتب حساب InstaPay ورقم محفظة الاتنين، ويختار نحوّله على أنهي واحد
--  آمن لو اتشغّل أكتر من مرة.
-- =====================================================================

-- payout_handle = حساب InstaPay ، payout_wallet = رقم المحفظة ، payout_method = نحوّله على أنهي واحد
do $x$ begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'student_profiles' and column_name = 'payout_wallet') then
    alter table public.student_profiles add column payout_wallet text;
    -- قبل 0015 كان فيه خانة واحدة: لو الطالب كان مختار محفظة، الرقم ينتقل لخانة المحفظة
    update public.student_profiles
       set payout_wallet = regexp_replace(payout_handle, '\D', '', 'g'), payout_handle = null
     where payout_method = 'wallet' and regexp_replace(coalesce(payout_handle, ''), '\D', '', 'g') ~ '^01[0-9]{9}$';
  end if;
  if not exists (select 1 from pg_constraint where conname = 'student_profiles_payout_wallet_check') then
    alter table public.student_profiles add constraint student_profiles_payout_wallet_check
      check (payout_wallet is null or payout_wallet ~ '^01[0-9]{9}$') not valid;
  end if;
end $x$;
grant update (payout_wallet) on public.student_profiles to authenticated;

-- التسويات: الحساب اللي هنحوّل عليه فعلاً (اللي الطالب اختاره، ولو فاضي التاني)
create or replace function public.admin_balances()
returns table (student_id uuid, full_name text, phone text, payout_handle text, payout_method text, balance int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform public.assert_perm('payouts');
  return query
    select p.id, p.full_name, p.phone,
           case when x.m = 'wallet' then sp.payout_wallet else sp.payout_handle end,
           x.m, coalesce(sum(l.amount),0)::int
    from public.student_profiles sp join public.profiles p on p.id = sp.id
    cross join lateral (select case
             when sp.payout_method = 'wallet' and sp.payout_wallet is not null then 'wallet'
             when sp.payout_handle is not null then 'instapay'
             when sp.payout_wallet is not null then 'wallet'
             else sp.payout_method end as m) x
    left join public.ledger l on l.student_id = sp.id
    group by p.id, p.full_name, p.phone, sp.payout_handle, sp.payout_wallet, x.m
    having coalesce(sum(l.amount),0) > 0
    order by 6 desc;
end $$;

create or replace function public.admin_people(p_role text, p_export boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare r jsonb; since date := (now() at time zone 'Africa/Cairo')::date - 29;
begin
  perform public.assert_perm('people.view');
  if p_export then perform public.assert_perm('people.export'); end if;
  if p_role not in ('student','merchant','customer') then raise exception 'BAD_STATE'; end if;
  select coalesce(jsonb_agg(row order by (row->>'created_at') desc), '[]'::jsonb) into r from (
    select jsonb_build_object(
      'id', p.id, 'role', p.role, 'full_name', p.full_name, 'phone', p.phone, 'email', u.email,
      'created_at', p.created_at, 'last_seen_at', p.last_seen_at,
      'blocked', p.blocked, 'blocked_reason', p.blocked_reason, 'blocked_at', p.blocked_at, 'archived', p.archived,
      'blocked_by_name', (select full_name from public.profiles b where b.id = p.blocked_by),
      'active_days_30', (select count(*) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'minutes_30', (select coalesce(sum(minutes), 0) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'opens_30', (select coalesce(sum(opens), 0) from public.user_activity a where a.user_id = p.id and a.day >= since),
      'issues', (select count(*) from public.issues i where i.opened_by = p.id)
    )
    || coalesce(case p.role
      when 'student' then (select jsonb_build_object(
          'university', sp.university, 'faculty', sp.faculty, 'study_year', sp.study_year,
          'verification', sp.verification, 'rejection_reason', sp.rejection_reason, 'is_online', sp.is_online,
          'match_mode', sp.match_mode, 'route_a', sp.route_a_label, 'route_b', sp.route_b_label, 'radius_km', sp.route_radius_km,
          'home_area', sp.home_area, 'work_pref', sp.work_pref, 'free_times', sp.free_times, 'pains', sp.pains, 'needs', sp.needs,
          'survey_at', sp.survey_at, 'pilot', sp.pilot,
          'deliveries', sp.deliveries_count, 'rating', sp.rating_avg, 'payout_handle', sp.payout_handle, 'payout_method', sp.payout_method, 'payout_wallet', sp.payout_wallet,
          'balance', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id),
          'earned_total', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id and l.kind in ('earning','bonus')),
          'bonus_total', (select coalesce(sum(amount), 0) from public.ledger l where l.student_id = sp.id and l.kind = 'bonus'),
          'ref_code', sp.ref_code, 'referred_by', (select full_name from public.profiles x where x.id = sp.referred_by),
          'invited', (select count(*) from public.student_profiles c where c.referred_by = sp.id),
          'releases_30', (select count(*) from public.order_events e where e.actor_id = sp.id and e.kind = 'released' and e.created_at > now() - interval '30 days'),
          'avatar_path', sp.avatar_path, 'id_doc_path', sp.id_doc_path, 'selfie_path', sp.selfie_path, 'card_path', sp.card_path)
        from public.student_profiles sp where sp.id = p.id)
      when 'merchant' then (select jsonb_build_object('store_name', m.store_name, 'store_label', m.store_label,
          'store_lat', m.store_lat, 'store_lng', m.store_lng) from public.merchant_profiles m where m.id = p.id)
      else '{}'::jsonb end, '{}'::jsonb)   -- بيانات ناقصة: صف كامل برضه مش null
    || case when p.role in ('merchant','customer') then jsonb_build_object(
          'orders_total', (select count(*) from public.orders o where o.creator_id = p.id),
          'orders_delivered', (select count(*) from public.orders o where o.creator_id = p.id and o.status = 'delivered'),
          'orders_cancelled', (select count(*) from public.orders o where o.creator_id = p.id and o.status in ('cancelled','expired')),
          'spend_total', (select coalesce(sum(price), 0) from public.orders o where o.creator_id = p.id and o.status = 'delivered'),
          'last_order_at', (select max(created_at) from public.orders o where o.creator_id = p.id),
          'saved_recipients', (select count(*) from public.saved_recipients s where s.owner_id = p.id))
      else '{}'::jsonb end as row
    from public.profiles p left join auth.users u on u.id = p.id
    where p.role::text = p_role
  ) x;
  if p_export then perform public._staff_log('export_' || p_role, null, jsonb_array_length(r) || ' rows'); end if;
  return r;
end $$;

-- الأرشفة بتمسح رقم المحفظة كمان
create or replace function public.admin_remove_user(p_user uuid, p_reason text default null)
returns text language plpgsql security definer set search_path = public as $$
declare p public.profiles; used boolean;
begin
  perform public.assert_perm('people.manage');
  select * into p from public.profiles where id = p_user for update;
  if p.id is null then raise exception 'NOT_FOUND'; end if;
  if p.role = 'admin' or p_user = auth.uid() then raise exception 'NOT_ALLOWED'; end if;
  used := exists (select 1 from public.orders where creator_id = p_user or student_id = p_user)
       or exists (select 1 from public.ledger where student_id = p_user)
       or exists (select 1 from public.order_events where actor_id = p_user)
       or exists (select 1 from public.ratings where ratee_id = p_user)
       or exists (select 1 from public.issues where opened_by = p_user)
       or exists (select 1 from public.student_profiles where referred_by = p_user);
  perform public._staff_log('removed', null, coalesce(p.full_name, '') || ' • ' || coalesce(p.phone, '') || ' • ' || p.role || coalesce(' • ' || nullif(trim(p_reason), ''), ''));
  if not used then
    begin
      delete from auth.users where id = p_user;
      delete from public.profiles where id = p_user;
      return 'deleted';
    exception when foreign_key_violation then null;   -- مربوط بحاجة تانية: نأرشفه بدل المسح
    end;
  end if;
  -- أرشفة
  delete from public.order_requests where student_id = p_user;
  insert into public.order_events(order_id, actor_id, kind, note)
    select id, auth.uid(), 'released', 'الطلب رجع للطلبة بعد أرشفة حساب الطالب' from public.orders where student_id = p_user and status = 'accepted';
  update public.orders set status = 'waiting', student_id = null, accepted_at = null where student_id = p_user and status = 'accepted';
  delete from public.saved_recipients where owner_id = p_user;
  delete from public.saved_places where owner_id = p_user;
  update public.student_profiles set is_online = false, id_doc_path = null, selfie_path = null, card_path = null, avatar_path = null,
         payout_handle = null, payout_wallet = null, here_lat = null, here_lng = null, route_path = null, pains = null, needs = null
   where id = p_user;
  update public.merchant_profiles set store_lat = null, store_lng = null where id = p_user;
  update public.profiles set archived = true, blocked = true, blocked_reason = coalesce(nullif(trim(p_reason), ''), 'حساب مؤرشف'),
         blocked_at = now(), blocked_by = auth.uid(), full_name = 'حساب مؤرشف', phone = null
   where id = p_user;
  begin
    update auth.users set email = 'archived+' || p_user::text || '@deleted.local', banned_until = 'infinity'::timestamptz,
                          raw_user_meta_data = '{}'::jsonb where id = p_user;
  exception when others then
    update auth.users set email = 'archived+' || p_user::text || '@deleted.local', raw_user_meta_data = '{}'::jsonb where id = p_user;
  end;
  begin delete from auth.refresh_tokens where user_id = p_user::text; exception when others then null; end;
  begin delete from auth.sessions where user_id = p_user; exception when others then null; end;
  return 'archived';
end $$;

revoke execute on function public.admin_remove_user(uuid, text) from public, anon;
grant execute on function public.admin_remove_user(uuid, text) to authenticated;


-- ============ 0016_commission_20.sql ============
-- 0016: عمولة المنصة 20% من سعر التوصيل (قرار 12 نوفمبر 2026، بدل 15%)
-- آمن لو اتشغّل أكتر من مرة. الطلبات القديمة بتفضل بعمولتها وقت ما اتعملت.
alter table public.settings alter column commission_pct set default 20;
update public.settings set commission_pct = 20, updated_at = now() where id = 1;

-- #####################################################################
-- ##  الفحص النهائي: لازم كل الصفوف (12) يبقى عمود ok فيها true
-- #####################################################################
select * from (
  select 1 as n, 'الجداول الأساسية (11)' as check_name,
         (select count(*) from information_schema.tables where table_schema = 'public'
            and table_name in ('settings','profiles','student_profiles','merchant_profiles','orders','order_secrets',
                               'order_events','order_requests','payments','ledger','ratings'))::text as value,
         (select count(*) from information_schema.tables where table_schema = 'public'
            and table_name in ('settings','profiles','student_profiles','merchant_profiles','orders','order_secrets',
                               'order_events','order_requests','payments','ledger','ratings')) = 11 as ok
  union all
  select 2, 'صف الإعدادات', (select count(*) from public.settings)::text, (select count(*) from public.settings) = 1
  union all
  select 3, 'حسابات الفريق (6)', (select count(*) from public.staff)::text, (select count(*) from public.staff) = 6
  union all
  select 4, 'مخازن الصور (2)', (select count(*) from storage.buckets where id in ('verification','parcels'))::text,
         (select count(*) from storage.buckets where id in ('verification','parcels')) = 2
  union all
  select 5, 'الشاطبي جوه إسكندرية', public.in_service_area(31.21, 29.91)::text, public.in_service_area(31.21, 29.91)
  union all
  select 7, 'حسابات ناقصة بيانات (لازم 0)',
         ((select count(*) from auth.users u where not exists (select 1 from public.profiles p where p.id = u.id))
          + (select count(*) from public.profiles p where p.role = 'student' and not exists (select 1 from public.student_profiles s where s.id = p.id))
          + (select count(*) from public.profiles p where p.role = 'merchant' and not exists (select 1 from public.merchant_profiles m where m.id = p.id)))::text,
         ((select count(*) from auth.users u where not exists (select 1 from public.profiles p where p.id = u.id))
          + (select count(*) from public.profiles p where p.role = 'student' and not exists (select 1 from public.student_profiles s where s.id = p.id))
          + (select count(*) from public.profiles p where p.role = 'merchant' and not exists (select 1 from public.merchant_profiles m where m.id = p.id))) = 0
  union all
  select 8, 'حسابات مستنية تأكيد إيميل (لازم 0)',
         (select count(*) from auth.users where email_confirmed_at is null)::text,
         (select count(*) from auth.users where email_confirmed_at is null) = 0
  union all
  select 9, 'سعر الهانوفيل ← الشاطبي (حوالي 55)',
         (select q.price || ' ج / ' || q.distance_km || ' كم' from public.quote_price(31.0975, 29.7690, 31.2085, 29.9120) q),
         (select q.price from public.quote_price(31.0975, 29.7690, 31.2085, 29.9120) q) between 50 and 65
  union all
  select 10, 'جداول المميزات الجديدة (5)',
         (select count(*) from information_schema.tables where table_schema = 'public'
            and table_name in ('order_tracks','saved_recipients','saved_places','fund_ledger','issues'))::text,
         (select count(*) from information_schema.tables where table_schema = 'public'
            and table_name in ('order_tracks','saved_recipients','saved_places','fund_ledger','issues')) = 5
  union all
  select 11, 'مسافة الشوارع الحقيقية (true = شغالة، false = بيستخدم التقدير)',
         (exists (select 1 from pg_extension where extname = 'http'))::text, true
  union all
  select 12, 'لوحة الفريق: الحظر والنشاط وسجل الفريق',
         ((select count(*) from information_schema.tables where table_schema = 'public' and table_name in ('staff_actions','user_activity'))
          + (select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'profiles' and column_name = 'blocked'))::text || ' / 3',
         ((select count(*) from information_schema.tables where table_schema = 'public' and table_name in ('staff_actions','user_activity'))
          + (select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'profiles' and column_name = 'blocked')) = 3
  union all
  select 6, 'كفر الدوار برا إسكندرية', public.in_service_area(31.134, 30.13)::text, not public.in_service_area(31.134, 30.13)
) x order by n;
