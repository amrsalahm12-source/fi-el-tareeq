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
