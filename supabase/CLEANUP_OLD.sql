-- بيمسح بقايا نسخة Claude Code القديمة (0014_ratings_and_cairo_days) والنسخ القديمة من الدوال اللي اتغيّر اسمها.
-- محدش بيستخدمهم خلاص. الصقه كله في Supabase ← SQL Editor ← Run. آمن لو اتشغّل أكتر من مرة، ومش بيمسح أي بيانات.
drop function if exists public.sender_rating(uuid);
drop function if exists public._old_rate_order_as_sender_0013(uuid, int, text);
drop function if exists public._old_rate_by_token_0013(text, int, text);
drop function if exists public._old_admin_balances_0013();
drop function if exists public._old_create_order_0013(text, double precision, double precision, text, double precision, double precision, text, text, public.parcel_size, text, text, timestamptz, text, int);
select 'تمام ✅' as result;
