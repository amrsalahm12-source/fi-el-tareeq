-- =====================================================================
--  في الطريق — مسح كل البيانات القديمة ما عدا حسابات الفريق
--  ⚠️ مفيش رجوع بعد التشغيل. لو عايز نسخة احتياطية: Database → Backups الأول،
--     أو صدّر الحسابات والطلبات لـ Excel من لوحة الفريق قبل ما تشغّله.
--
--  بيمسح:
--    • كل الحسابات اللي مش فريق: الطلبة (موثّقين أو لأ) والتجار والعملاء،
--      ودخولهم نفسه (auth.users) عشان يقدروا يسجّلوا من جديد بنفس الإيميل
--    • كل الطلبات وكل حاجة مربوطة بيها: الدفع، الأكواد، السجل، الطلبات المعلّقة،
--      التقييمات، مسار الرحلة، المشاكل
--    • المحفظة (أرباح وتسويات وبونص الدعوات) وصندوق الضمان
--    • العملاء والأماكن المحفوظة، النشاط، وسجل حركات الفريق على الحسابات القديمة
--    • صور البطاقات والسيلفي والكارنيهات والطرود والصور الشخصية (لو Supabase سمح، شوف آخر الملف)
--    • ترقيم الطلبات بيرجع يبدأ من FT-10001
--
--  بيسيب زي ما هو:
--    • حسابات الفريق (جدول staff + أي حساب دوره admin) بصلاحياتها وكلمات السر
--    • الإعدادات (التسعير، InstaPay، واتساب الفريق...) وحدود إسكندرية
--    • ذاكرة مسافات الشوارع (route_cache) لأنها مش بيانات حد
--
--  الاستخدام: Supabase → SQL Editor → New query → الصق الملف كله → Run
--  آخره جدول "بعد المسح": كل صف لازم عمود ok فيه يبقى true.
-- =====================================================================

begin;

-- 0) أمان: لو مفيش حسابات فريق، منكمّلش (عشان محدش يتقفل برا اللوحة)
do $$
begin
  if (select count(*) from public.staff) = 0 then
    raise exception 'مفيش حسابات فريق في جدول staff. شغّل 0004_team_accounts.sql الأول. مامسحتش حاجة.';
  end if;
end $$;

-- الحسابات اللي هتفضل
create temp table _keep on commit drop as
  select id from public.staff
  union
  select id from public.profiles where role = 'admin';

-- 1) الطلبات وكل اللي مربوط بيها (المشاكل، الدفع، الأكواد، السجل، التقييمات، مسار الرحلة بتتمسح معاها)
delete from public.fund_ledger;
delete from public.ledger;
delete from public.issues;
delete from public.order_tracks;
delete from public.order_requests;
delete from public.ratings;
delete from public.payments;
delete from public.order_events;
delete from public.order_secrets;
delete from public.orders;
alter sequence public.order_no_seq restart with 10001;

-- 2) بيانات الحسابات القديمة
delete from public.saved_recipients where owner_id not in (select id from _keep);
delete from public.saved_places     where owner_id not in (select id from _keep);
delete from public.user_activity    where user_id  not in (select id from _keep);
delete from public.staff_actions;   -- سجل الحظر والعينة والتصدير كان كله على الحسابات القديمة

-- 3) الصور (قبل الحسابات). Supabase الجديد ممكن يرفض المسح من SQL: ساعتها امسحهم يدوي (شوف تحت)
do $$
begin
  delete from storage.objects where bucket_id in ('verification', 'parcels', 'avatars');
  raise notice 'الصور اتمسحت.';
exception when others then
  raise notice 'الصور متمسحتش من هنا (%). امسحها يدوي: Storage ← verification و parcels و avatars ← علّم الكل ← Delete', sqlerrm;
end $$;

-- الملفات اللي فضلت (لو المسح اترفض) منفكّها من أصحابها عشان مسح الحسابات ميقفش
do $$
begin
  update storage.objects set owner = null where owner is not null and owner not in (select id from _keep);
exception when others then null;
end $$;

-- 4) الحسابات نفسها: الدخول (auth.users) وبياناتها (profiles ← student_profiles / merchant_profiles بتتمسح معاها)
delete from auth.users      where id not in (select id from _keep);
delete from public.profiles where id not in (select id from _keep);   -- لو فيه بيانات من غير دخول

-- حسابات الفريق: شيل أي حظر أو أثر قديم
update public.profiles set blocked = false, blocked_reason = null, blocked_at = null, blocked_by = null
 where id in (select id from _keep);

commit;

-- 5) الفحص بعد المسح
select * from (
  select 1 as n, 'حسابات الفريق فاضلة' as check_name,
         (select count(*) from public.staff)::text as value, (select count(*) from public.staff) > 0 as ok
  union all
  select 2, 'حسابات مش فريق (لازم 0)',
         (select count(*) from public.profiles p where p.id not in (select id from public.staff) and p.role <> 'admin')::text,
         (select count(*) from public.profiles p where p.id not in (select id from public.staff) and p.role <> 'admin') = 0
  union all
  select 3, 'دخول مش فريق (لازم 0)',
         (select count(*) from auth.users u where u.id not in (select id from public.profiles))::text,
         (select count(*) from auth.users u where u.id not in (select id from public.profiles)) = 0
  union all
  select 4, 'الطلبات (لازم 0)', (select count(*) from public.orders)::text, (select count(*) from public.orders) = 0
  union all
  select 5, 'المحفظة وصندوق الضمان (لازم 0)',
         ((select count(*) from public.ledger) + (select count(*) from public.fund_ledger))::text,
         (select count(*) from public.ledger) + (select count(*) from public.fund_ledger) = 0
  union all
  select 6, 'الإعدادات موجودة', (select count(*) from public.settings)::text, (select count(*) from public.settings) = 1
  union all
  select 7, 'الصور المتبقية (0 = اتمسحت، غير كده امسحها يدوي)',
         (select count(*) from storage.objects where bucket_id in ('verification','parcels','avatars'))::text, true
) x order by n;
