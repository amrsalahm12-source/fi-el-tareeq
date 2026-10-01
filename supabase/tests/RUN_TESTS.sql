-- =====================================================================
--  في الطريق — اختبار شامل للسيرفر (رحلة الطلب كاملة + الأمان)
--  آمن 100%: بيعمل حسابات وطلبات تجريبية، يختبر، وبعدين يمسح كل اللي عمله
--  تلقائياً (rollback). مش بيلمس أي بيانات حقيقية.
--  الاستخدام: Supabase → SQL Editor → New query → الصق الملف كله → Run
--  النتيجة: جدول، كل صف فيه اختبار. لازم عمود result يبقى PASS في كل الصفوف.
--  شغّله بعد أي تعديل في قاعدة البيانات (أو خلّي Claude Code يشغّله).
-- =====================================================================
create or replace function pg_temp.fi_tests()
returns table (n int, test text, result text, detail text)
language plpgsql as $fn$
declare
  names text[] := '{}'; oks boolean[] := '{}'; dets text[] := '{}';
  adm uuid := gen_random_uuid(); m uuid := gen_random_uuid(); c uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  o1 uuid; o2 uuid; tok text; code text; v text; i int; err text; bal int;
begin
  begin  -- كل اللي جوه البلوك ده بيتلغي في الآخر
    -- ---------- تجهيز: 5 حسابات تجريبية ----------
    insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated', x.email, '', now(),
           '{"provider":"email","providers":["email"]}'::jsonb, x.meta, now(), now()
      from (values
        (adm, 'qa-admin@test.local', '{"full_name":"QA Admin","role":"customer"}'::jsonb),
        (m,   'qa-merchant@test.local', '{"full_name":"QA Merchant","role":"merchant","phone":"01000000991","store_name":"QA Store"}'::jsonb),
        (c,   'qa-customer@test.local', '{"full_name":"QA Customer","role":"customer","phone":"01000000992"}'::jsonb),
        (s1,  'qa-s1@test.local', '{"full_name":"QA Student One","role":"student","phone":"01100000991","faculty":"QA"}'::jsonb),
        (s2,  'qa-s2@test.local', '{"full_name":"QA Student Two","role":"student","phone":"01100000992","faculty":"QA"}'::jsonb)
      ) as x(id, email, meta);
    update public.profiles set role = 'admin' where id = adm;
    insert into public.staff(id, title, perms) values (adm, 'QA', array['*']) on conflict (id) do update set perms = array['*'];
    update public.student_profiles set verification = 'approved', avatar_path = 'qa/a.jpg', id_doc_path = 'qa/i.jpg', selfie_path = 'qa/s.jpg', card_path = 'qa/c.jpg',
           match_mode = 'route', route_radius_km = 3,
           route_a_label = 'الشاطبي', route_a_lat = 31.2085, route_a_lng = 29.9120,
           route_b_label = 'سموحة', route_b_lat = 31.2156, route_b_lng = 29.9553
     where id in (s1, s2);
    update public.merchant_profiles set store_label = 'الشاطبي', store_lat = 31.2085, store_lng = 29.9120 where id = m;
    update public.settings set dispatch_mode = 'first', require_payment_confirmation = true, weather_alert = false where id = 1;

    -- ---------- 1) التاجر يعمل طلب ----------
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', m, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', m::text, true); perform set_config('test.uid', m::text, true); execute 'set local role authenticated';
    begin
      select x.order_id, x.tracking_token, x.price::text into o1, tok, v
        from public.create_order('الشاطبي', 31.2085, 29.9120, 'سموحة', 31.2156, 29.9553, 'مستلم تجريبي', '01200000991',
                                 'small', 'كتب', null, now() + interval '2 hours', 'QA-REF', 0) x;
      names := array_append(names, 'التاجر يعمل طلب والسعر بين 25 و100'); oks := array_append(oks, (v::int between 25 and 100)); dets := array_append(dets, ('السعر ' || v));
    exception when others then names := array_append(names, 'التاجر يعمل طلب والسعر بين 25 و100'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;

    begin
      perform public.create_order('هنا', 31.2085, 29.9120, 'هنا', 31.2085, 29.9120, 'x', '01200000992', 'small', 'x', null, now() + interval '2 hours', 'QA', 0);
      names := array_append(names, 'طلب من مكان لنفس المكان بيترفض'); oks := array_append(oks, false); dets := array_append(dets, 'اتقبل');
    exception when others then names := array_append(names, 'طلب من مكان لنفس المكان بيترفض'); oks := array_append(oks, (sqlerrm like '%TOO_CLOSE%')); dets := array_append(dets, sqlerrm); end;

    -- ---------- 2) الأمان قبل التوزيع ----------
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', s1, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', s1::text, true); perform set_config('test.uid', s1::text, true); execute 'set local role authenticated';
    begin
      select count(*) into i from public.order_secrets;
      names := array_append(names, 'الطالب مايشوفش أكواد التسليم'); oks := array_append(oks, (i = 0)); dets := array_append(dets, (i || ' صف'));
    exception when others then names := array_append(names, 'الطالب مايشوفش أكواد التسليم'); oks := array_append(oks, true); dets := array_append(dets, 'ممنوع'); end;
    begin
      perform public.log_event(o1, 'payment_confirmed', 'مزيف');
      names := array_append(names, 'الطالب مايكتبش أحداث مزيفة في سجل الطلب'); oks := array_append(oks, false); dets := array_append(dets, 'اتكتب');
    exception when others then names := array_append(names, 'الطالب مايكتبش أحداث مزيفة في سجل الطلب'); oks := array_append(oks, true); dets := array_append(dets, sqlerrm); end;
    begin
      update public.student_profiles set deliveries_count = 999 where id = s1;
      names := array_append(names, 'الطالب مايغيّرش عدد توصيلاته'); oks := array_append(oks, false); dets := array_append(dets, 'اتغيّر');
    exception when others then names := array_append(names, 'الطالب مايغيّرش عدد توصيلاته'); oks := array_append(oks, true); dets := array_append(dets, sqlerrm); end;
    begin
      update public.profiles set role = 'admin' where id = s1;
      names := array_append(names, 'الطالب مايخليش نفسه أدمن'); oks := array_append(oks, false); dets := array_append(dets, 'اتغيّر');
    exception when others then names := array_append(names, 'الطالب مايخليش نفسه أدمن'); oks := array_append(oks, true); dets := array_append(dets, sqlerrm); end;
    begin
      update public.student_profiles set id_doc_path = 'qa/other.jpg' where id = s1;
      names := array_append(names, 'مستندات التوثيق مقفولة بعد الموافقة'); oks := array_append(oks, false); dets := array_append(dets, 'اتغيّرت');
    exception when others then names := array_append(names, 'مستندات التوثيق مقفولة بعد الموافقة'); oks := array_append(oks, true); dets := array_append(dets, sqlerrm); end;
    begin
      update public.student_profiles set route_path = (select jsonb_agg(jsonb_build_array(31.2, 29.9)) from generate_series(1, 600)) where id = s1;
      names := array_append(names, 'طريق ضخم (600 نقطة) بيترفض'); oks := array_append(oks, false); dets := array_append(dets, 'اتحفظ');
    exception when others then names := array_append(names, 'طريق ضخم (600 نقطة) بيترفض'); oks := array_append(oks, (sqlerrm like '%BAD_LOCATION%')); dets := array_append(dets, sqlerrm); end;

    -- ---------- 3) الفريق يأكد الدفع ----------
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', adm::text, true); perform set_config('test.uid', adm::text, true); execute 'set local role authenticated';
    begin
      perform public.admin_confirm_payment(o1, 'QA-REF');
      select status::text into v from public.orders where id = o1;
      names := array_append(names, 'الفريق يأكد الدفع والطلب يبقى مستني بطل'); oks := array_append(oks, (v = 'waiting')); dets := array_append(dets, v);
    exception when others then names := array_append(names, 'الفريق يأكد الدفع والطلب يبقى مستني بطل'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;

    -- ---------- 4) الطالب يقبل ويستلم ويسلّم ----------
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', s1, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', s1::text, true); perform set_config('test.uid', s1::text, true); execute 'set local role authenticated';
    begin
      perform public.set_online(true);
      v := public.accept_order(o1);
      names := array_append(names, 'الطالب يقبل الطلب'); oks := array_append(oks, (v = 'accepted')); dets := array_append(dets, v);
    exception when others then names := array_append(names, 'الطالب يقبل الطلب'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', s2, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', s2::text, true); perform set_config('test.uid', s2::text, true); execute 'set local role authenticated';
    begin
      perform public.set_online(true);
      perform public.accept_order(o1);
      names := array_append(names, 'طالب تاني مايقدرش ياخد نفس الطلب'); oks := array_append(oks, false); dets := array_append(dets, 'اتقبل مرتين');
    exception when others then names := array_append(names, 'طالب تاني مايقدرش ياخد نفس الطلب'); oks := array_append(oks, (sqlerrm like '%ORDER_TAKEN%')); dets := array_append(dets, sqlerrm); end;
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', s1, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', s1::text, true); perform set_config('test.uid', s1::text, true); execute 'set local role authenticated';
    begin
      perform public.mark_picked_up(o1, 'qa/pickup.jpg');
      select status::text into v from public.orders where id = o1;
      names := array_append(names, 'الطالب يستلم الطرد'); oks := array_append(oks, (v = 'picked_up')); dets := array_append(dets, v);
    exception when others then names := array_append(names, 'الطالب يستلم الطرد'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;
    begin
      i := public.complete_delivery(o1, null);
      select status::text into v from public.orders where id = o1;
      names := array_append(names, 'التسليم من غير كود بيترفض'); oks := array_append(oks, (i < 0 and v = 'picked_up')); dets := array_append(dets, (i || ' / ' || v));
    exception when others then names := array_append(names, 'التسليم من غير كود بيترفض'); oks := array_append(oks, true); dets := array_append(dets, sqlerrm); end;
    begin
      i := public.complete_delivery(o1, '0000x');
      names := array_append(names, 'كود غلط بيترفض'); oks := array_append(oks, (i < 0)); dets := array_append(dets, i::text);
    exception when others then names := array_append(names, 'كود غلط بيترفض'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;
    execute 'reset role'; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('test.uid', '', true);
    select delivery_code into code from public.order_secrets where order_id = o1;
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', s1, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', s1::text, true); perform set_config('test.uid', s1::text, true); execute 'set local role authenticated';
    begin
      i := public.complete_delivery(o1, code);
      select status::text into v from public.orders where id = o1;
      bal := public.my_balance();
      names := array_append(names, 'التسليم بالكود الصح والفلوس في المحفظة'); oks := array_append(oks, (i > 0 and v = 'delivered' and bal > 0)); dets := array_append(dets, (v || '، الرصيد ' || bal));
    exception when others then names := array_append(names, 'التسليم بالكود الصح والفلوس في المحفظة'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;

    -- ---------- 5) الخصوصية بعد التسليم ----------
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', m, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', m::text, true); perform set_config('test.uid', m::text, true); execute 'set local role authenticated';
    select count(*) into i from public.profiles where id = s1;
    names := array_append(names, 'التاجر مايشوفش بيانات الطالب بعد التسليم'); oks := array_append(oks, (i = 0)); dets := array_append(dets, (i || ' صف'));
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c::text, true); perform set_config('test.uid', c::text, true); execute 'set local role authenticated';
    select count(*) into i from public.orders where id = o1;
    names := array_append(names, 'عميل تاني مايشوفش طلب مش بتاعه'); oks := array_append(oks, (i = 0)); dets := array_append(dets, (i || ' صف'));

    -- ---------- 5ب) التقييم: المرسل يقيّم مرة واحدة والصفحة بتعرض تقييمه ----------
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', m, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', m::text, true); perform set_config('test.uid', m::text, true); execute 'set local role authenticated';
    begin
      declare r1 int; r2 text; r3 int; tot int;
      begin
        perform public.rate_order_as_sender(o1, 4);
        begin perform public.rate_order_as_sender(o1, 1); r2 := 'اتقبل'; exception when others then r2 := sqlerrm; end;
        r1 := public.sender_rating(o1);
        execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c::text, true); perform set_config('test.uid', c::text, true); execute 'set local role authenticated';
        r3 := public.sender_rating(o1);
        execute 'reset role'; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('test.uid', '', true); execute 'set local role anon';
        perform public.rate_by_token(tok, 5);
        execute 'reset role'; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('test.uid', '', true);
        select count(*) into tot from public.ratings where order_id = o1;
        names := array_append(names, 'التاجر يقيّم مرة واحدة، والتاني بيترفض، والتقييم بيرجع، وتقييم المستلم شغال');
        oks := array_append(oks, (r1 = 4 and r2 like '%ALREADY_RATED%' and r3 is null and tot = 2));
        dets := array_append(dets, ('التقييم ' || coalesce(r1::text, 'فاضي') || ' • التاني: ' || r2 || ' • عميل تاني: ' || coalesce(r3::text, 'فاضي') || ' • الإجمالي ' || tot));
      end;
    exception when others then names := array_append(names, 'التاجر يقيّم مرة واحدة، والتاني بيترفض، والتقييم بيرجع، وتقييم المستلم شغال'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;

    -- ---------- 5ج) الأيام في لوحة الفريق بتوقيت القاهرة ----------
    -- طلب وقته 12:30 بعد نص الليل بتوقيت القاهرة (لسه "امبارح" بتوقيت جرينتش) لازم يتحسب في يوم القاهرة بتاعه
    begin
      declare cd date := (now() at time zone 'Africa/Cairo')::date; t0 timestamptz; c0 int; d0 int; c1 int; d1 int;
      begin
        execute 'reset role'; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('test.uid', '', true);
        update public.settings set pilot_start = cd - 5 where id = 1;
        execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', adm::text, true); perform set_config('test.uid', adm::text, true); execute 'set local role authenticated';
        select coalesce((e->>'created')::int, 0), coalesce((e->>'delivered')::int, 0) into c0, d0
          from jsonb_array_elements(public.admin_kpis()->'daily') e where e->>'d' = (cd - 1)::text;
        execute 'reset role'; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('test.uid', '', true);
        t0 := ((cd - 1)::timestamp at time zone 'Africa/Cairo') + interval '30 minutes';
        update public.orders set created_at = t0, delivered_at = t0 where id = o1;
        execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', adm::text, true); perform set_config('test.uid', adm::text, true); execute 'set local role authenticated';
        select coalesce((e->>'created')::int, 0), coalesce((e->>'delivered')::int, 0) into c1, d1
          from jsonb_array_elements(public.admin_kpis()->'daily') e where e->>'d' = (cd - 1)::text;
        names := array_append(names, 'أيام الرسمة اليومية بتوقيت القاهرة');
        oks := array_append(oks, (coalesce(c1, 0) = coalesce(c0, 0) + 1 and coalesce(d1, 0) = coalesce(d0, 0) + 1));
        dets := array_append(dets, ('اتعمل ' || coalesce(c0, 0) || '←' || coalesce(c1, 0) || ' • اتسلّم ' || coalesce(d0, 0) || '←' || coalesce(d1, 0)));
      end;
    exception when others then names := array_append(names, 'أيام الرسمة اليومية بتوقيت القاهرة'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;

    -- ---------- 6) التسوية ----------
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', adm::text, true); perform set_config('test.uid', adm::text, true); execute 'set local role authenticated';
    begin
      perform public.admin_record_payout(s1, bal + 1, 'QA');
      names := array_append(names, 'التسوية مش بتسحب أكتر من الرصيد'); oks := array_append(oks, false); dets := array_append(dets, 'اتسحبت');
    exception when others then names := array_append(names, 'التسوية مش بتسحب أكتر من الرصيد'); oks := array_append(oks, (sqlerrm like '%BAD_AMOUNT%')); dets := array_append(dets, sqlerrm); end;
    begin
      perform public.admin_record_payout(s1, bal, 'QA');
      select coalesce(sum(amount), 0) into i from public.ledger where student_id = s1;
      names := array_append(names, 'تسوية الرصيد كله والرصيد يبقى صفر'); oks := array_append(oks, (i = 0)); dets := array_append(dets, ('الرصيد ' || i));
    exception when others then names := array_append(names, 'تسوية الرصيد كله والرصيد يبقى صفر'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;

    -- ---------- 7) الحظر ----------
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', m, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', m::text, true); perform set_config('test.uid', m::text, true); execute 'set local role authenticated';
    select x.order_id into o2 from public.create_order('الشاطبي', 31.2085, 29.9120, 'سموحة', 31.2156, 29.9553, 'مستلم 2', '01200000993',
                                 'small', 'هدوم', null, now() + interval '3 hours', 'QA-REF2', 0) x;
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', adm::text, true); perform set_config('test.uid', adm::text, true); execute 'set local role authenticated';
    perform public.admin_confirm_payment(o2, 'QA-REF2');
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', s2, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', s2::text, true); perform set_config('test.uid', s2::text, true); execute 'set local role authenticated';
    perform public.set_online(true);
    perform public.accept_order(o2);
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', adm::text, true); perform set_config('test.uid', adm::text, true); execute 'set local role authenticated';
    begin
      perform public.admin_set_blocked(s2, true, 'اختبار');
      select status::text into v from public.orders where id = o2;
      names := array_append(names, 'حظر الطالب يرجّع طلبه لغيره'); oks := array_append(oks, (v = 'waiting')); dets := array_append(dets, v);
    exception when others then names := array_append(names, 'حظر الطالب يرجّع طلبه لغيره'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;
    begin
      perform public.admin_set_blocked(s2, true, '');
      names := array_append(names, 'الحظر من غير سبب بيترفض'); oks := array_append(oks, false); dets := array_append(dets, 'اتقبل');
    exception when others then names := array_append(names, 'الحظر من غير سبب بيترفض'); oks := array_append(oks, (sqlerrm like '%REASON_REQUIRED%')); dets := array_append(dets, sqlerrm); end;
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', s2, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', s2::text, true); perform set_config('test.uid', s2::text, true); execute 'set local role authenticated';
    begin
      perform public.accept_order(o2);
      names := array_append(names, 'الطالب المحظور مايقبلش طلبات'); oks := array_append(oks, false); dets := array_append(dets, 'قبل');
    exception when others then names := array_append(names, 'الطالب المحظور مايقبلش طلبات'); oks := array_append(oks, (sqlerrm like '%BLOCKED%')); dets := array_append(dets, sqlerrm); end;

    -- ---------- 8) صفحة المستلم والشغل الدوري ----------
    execute 'reset role'; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('test.uid', '', true);
    execute 'set local role anon';
    begin
      select status::text into v from public.get_tracking(tok);
      names := array_append(names, 'المستلم يفتح لينك التتبع من غير حساب'); oks := array_append(oks, (v = 'delivered')); dets := array_append(dets, coalesce(v, 'فاضي'));
    exception when others then names := array_append(names, 'المستلم يفتح لينك التتبع من غير حساب'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;
    begin
      select count(*) into i from public.orders;
      names := array_append(names, 'الزائر مايشوفش الطلبات'); oks := array_append(oks, (i = 0)); dets := array_append(dets, (i || ' صف'));
    exception when others then names := array_append(names, 'الزائر مايشوفش الطلبات'); oks := array_append(oks, true); dets := array_append(dets, 'ممنوع'); end;
    execute 'reset role'; perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', adm::text, true); perform set_config('test.uid', adm::text, true); execute 'set local role authenticated';
    begin
      v := public.run_housekeeping()::text;
      names := array_append(names, 'الشغل الدوري شغال'); oks := array_append(oks, true); dets := array_append(dets, v);
    exception when others then names := array_append(names, 'الشغل الدوري شغال'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm); end;

    raise exception 'QA_ROLLBACK';
  exception when others then
    if sqlerrm <> 'QA_ROLLBACK' then
      names := array_append(names, 'الاختبار وقف في النص'); oks := array_append(oks, false); dets := array_append(dets, sqlerrm);
    end if;
  end;
  return query select g::int, names[g], case when oks[g] then 'PASS' else 'FAIL' end, dets[g]
    from generate_subscripts(names, 1) g order by g;
end $fn$;

select * from pg_temp.fi_tests();
