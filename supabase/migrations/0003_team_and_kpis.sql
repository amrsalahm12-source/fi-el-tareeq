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
