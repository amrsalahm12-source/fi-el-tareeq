-- =====================================================================
--  0009 — تسعير بالشرايح (مناسب لنطاق إسكندرية)
--
--  السعر = رسوم ثابتة
--        + سعر الكيلو (الشريحة 1) × أول band1_km كم
--        + سعر الكيلو (الشريحة 2) × المسافة من band1_km لحد band2_km
--        + سعر الكيلو (الشريحة 3) × اللي بعد band2_km
--  مقرّب لأقرب 5 ج، وبين min_price و max_price.
--  العمولة = commission_pct % من السعر، والطالب بيتحوّله الباقي.
--
--  القيم الافتراضية: 20 ج + 5 ج/كم لأول 5 كم + 0.5 ج/كم لحد 25 كم + 2.25 ج/كم بعد كده
--    1 كم = 25 | 3 كم = 35 | 5 كم = 45 | 10 كم = 50 | 24 كم = 55 | 35 كم = 80 | 45 كم فأكتر = 100
--
--  آمن لو اتشغّل أكتر من مرة.
-- =====================================================================

alter table public.settings add column if not exists band1_km  numeric not null default 5;
alter table public.settings add column if not exists band2_km  numeric not null default 25;
alter table public.settings add column if not exists per_km2   numeric not null default 0.5;
alter table public.settings add column if not exists per_km3   numeric not null default 2.25;

-- per_km بقى سعر الكيلو في الشريحة الأولى
alter table public.settings alter column base_fee set default 20;
alter table public.settings alter column per_km   set default 5;

update public.settings
   set base_fee = 20, per_km = 5, band1_km = 5, band2_km = 25, per_km2 = 0.5, per_km3 = 2.25,
       min_price = 25, max_price = 100, commission_pct = 15, updated_at = now()
 where id = 1;

-- ---------- السعر (السيرفر بس هو اللي بيحسبه) ------------------------
create or replace function public.quote_price(p_pickup_lat double precision, p_pickup_lng double precision,
                                              p_dropoff_lat double precision, p_dropoff_lng double precision)
returns table (distance_km numeric, price int, commission int, student_net int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare s public.settings; d numeric; b1 numeric; b2 numeric; raw numeric; p int; c int;
begin
  select * into s from public.settings where id = 1;
  d := round((public.haversine_km(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng) * s.road_factor)::numeric, 1);
  d := greatest(d, 0.5);
  b1 := greatest(s.band1_km, 0);
  b2 := greatest(s.band2_km, b1);                       -- الشريحة التانية مينفعش تبدأ قبل الأولى
  raw := s.base_fee
       + s.per_km  * least(d, b1)
       + s.per_km2 * greatest(least(d, b2) - b1, 0)
       + s.per_km3 * greatest(d - b2, 0);
  p := (round(raw / 5) * 5)::int;
  p := least(s.max_price, greatest(s.min_price, p));
  c := round(p * s.commission_pct / 100)::int;          -- عمولة المنصة من سعر التوصيل بس
  return query select d, p, c, p - c;                   -- p - c = صافي الطالب
end $$;

-- ---------- حفظ الإعدادات من لوحة الفريق -----------------------------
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
