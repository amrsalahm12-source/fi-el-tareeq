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

-- فحص سريع: لازم يطلع 55 (الهانوفيل ← الشاطبي) أو قريب منه لو مسافة الشوارع شغالة
select (select q.price from public.quote_price(31.0975, 29.7690, 31.2085, 29.9120) q) as hanoville_to_shatby_price,
       (select q.distance_km from public.quote_price(31.0975, 29.7690, 31.2085, 29.9120) q) as km,
       exists (select 1 from pg_extension where extname = 'http') as road_distance_available;
