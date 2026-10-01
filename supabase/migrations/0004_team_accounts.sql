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
      ('heba@fitareeq.team',    'Tareeq@Heba26',    'هبة زكريا',  'المراجعة والمخاطر (Audit & Risk)',         array['dashboard','orders.view','payments.confirm','verify','people.view','people.block']),
      ('shorouk@fitareeq.team', 'Tareeq@Shorouk26', 'شروق محمد',  'اللوجستيات والعمليات (Logistics & Ops)',   array['dashboard','orders.view','orders.manage','people.view']),
      ('sara@fitareeq.team',    'Tareeq@Sara26',    'سارة دراز',  'الأعمال (Business)',                       array['dashboard','orders.view','payouts','settings','people.view','people.export']),
      ('naglaa@fitareeq.team',  'Tareeq@Naglaa26',  'نجلاء',      'التسويق (Marketing)',                      array['dashboard','people.view','people.export'])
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

select u.email, p.full_name, s.title, s.perms
  from public.staff s join public.profiles p on p.id = s.id join auth.users u on u.id = s.id
 order by s.created_at;
