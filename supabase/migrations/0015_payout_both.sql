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
