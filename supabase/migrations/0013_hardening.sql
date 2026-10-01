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
