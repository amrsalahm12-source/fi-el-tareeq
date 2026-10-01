-- =====================================================================
--  0014 — آخر مشكلتين من تقرير الاختبار
--   1) التقييم: المرسل يقيّم الطلب مرة واحدة بس، والصفحة تعرض تقييمه وتقفل النجوم
--      (تقييم المستلم من اللينك زي ما هو)
--   2) التوقيت: الأيام والرسمة اليومية في admin_kpis بتوقيت القاهرة مش جرينتش
--  شغّله بعد 0013. آمن لو اتشغّل أكتر من مرة، ومش بيمسح بيانات.
-- =====================================================================

-- ---------------------------------------------------------------------
--  1) تقييم المرسل: مرة واحدة. التاني بيترفض بكود ALREADY_RATED (كان بيتتجاهل من غير ما حد يعرف)
-- ---------------------------------------------------------------------
create or replace function public.rate_order_as_sender(p_order uuid, p_stars int, p_comment text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order and creator_id = auth.uid();
  if o.id is null or o.status <> 'delivered' then raise exception 'NOT_ALLOWED'; end if;
  insert into public.ratings(order_id, rater_kind, ratee_id, stars, comment)
  values (o.id, 'sender', o.student_id, p_stars, p_comment) on conflict (order_id, rater_kind) do nothing;
  if not found then raise exception 'ALREADY_RATED'; end if;
  perform public.refresh_student_rating(o.student_id);
end $$;

-- تقييم المرسل لطلب: صاحب الطلب بس يشوفه (فاضي لو لسه ماقيّمش). الصفحة بتستخدمه عشان تعرض النجوم وتقفلها.
create or replace function public.sender_rating(p_order uuid)
returns int language sql stable security definer set search_path = public as $$
  select r.stars from public.ratings r join public.orders o on o.id = r.order_id
   where r.order_id = p_order and r.rater_kind = 'sender' and o.creator_id = auth.uid();
$$;

-- ---------------------------------------------------------------------
--  2) admin_kpis: "النهارده" وأيام الرسمة بتوقيت القاهرة (current_date و created_at::date كانوا بتوقيت جرينتش)
-- ---------------------------------------------------------------------
create or replace function public.admin_kpis()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.settings; r jsonb; today date := (now() at time zone 'Africa/Cairo')::date;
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
  days as (select generate_series(greatest(s.pilot_start, today - 13), today, interval '1 day')::date d)
  select jsonb_build_object(
    'pilot', jsonb_build_object('start', s.pilot_start, 'days', s.pilot_days,
             'day', greatest(1, least(s.pilot_days, (today - s.pilot_start) + 1)),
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
--  الصلاحيات (نفس آخر 0013)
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
