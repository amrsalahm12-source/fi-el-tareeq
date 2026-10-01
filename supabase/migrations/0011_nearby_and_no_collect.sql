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
