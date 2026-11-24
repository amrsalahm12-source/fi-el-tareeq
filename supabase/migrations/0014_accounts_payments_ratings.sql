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
drop function if exists public.admin_balances();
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
