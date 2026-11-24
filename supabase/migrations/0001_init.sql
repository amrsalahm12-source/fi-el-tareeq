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
