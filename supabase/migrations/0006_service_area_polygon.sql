-- =====================================================================
--  في الطريق — (1) service area = the real Alexandria Governorate shape
--               (2) fix: settings readable by everyone who opens the app (406 errors)
--  Run once in Supabase → SQL Editor (after 0005). Safe to re-run.
--  Boundary source: geoBoundaries gbOpen EGY ADM1 (CC BY 4.0, OpenStreetMap-based),
--  widened 1 km so the Corniche/beaches and GPS jitter at the edge still count as inside.
--  Same polygon as src/lib/area.ts. Points are (lng, lat).
-- =====================================================================

-- ---------- (2) settings: make sure the single row exists and can be read ----------
insert into public.settings (id) values (1) on conflict (id) do nothing;
grant select on public.settings to anon, authenticated;
drop policy if exists settings_read on public.settings;
create policy settings_read on public.settings for select to anon, authenticated using (true);

-- ---------- (1) the governorate polygon ----------
alter table public.settings add column if not exists service_area polygon;
update public.settings set service_area = polygon '((29.57468,31.00293),(29.65282,31.05391),(29.66598,31.06596),(29.67365,31.07086),(29.6747,31.06918),(29.7035,31.09201),(29.70231,31.0963),(29.71719,31.09982),(29.72486,31.10342),(29.7525,31.12285),(29.7717,31.14053),(29.76443,31.14493),(29.77264,31.15029),(29.77271,31.15297),(29.80475,31.165),(29.8164,31.16279),(29.81593,31.14775),(29.82114,31.15202),(29.82374,31.15052),(29.83061,31.15563),(29.83055,31.15836),(29.83504,31.16206),(29.84032,31.18867),(29.84174,31.19189),(29.84887,31.19765),(29.84656,31.2032),(29.85112,31.20371),(29.85486,31.2078),(29.86553,31.21188),(29.86993,31.21855),(29.87017,31.22328),(29.87709,31.22223),(29.88634,31.22531),(29.88676,31.22379),(29.89818,31.22429),(29.89916,31.22215),(29.90126,31.22417),(29.91118,31.22116),(29.91294,31.22376),(29.91611,31.22365),(29.92298,31.22806),(29.92189,31.22919),(29.92903,31.23337),(29.94029,31.24521),(29.94343,31.24431),(29.95062,31.25028),(29.94948,31.25423),(29.96083,31.2575),(29.97038,31.26344),(29.97863,31.27653),(29.98808,31.27998),(29.99558,31.29052),(30.00182,31.29451),(30.00258,31.30605),(30.00954,31.30237),(30.01108,31.30618),(30.02039,31.29945),(30.028,31.30044),(30.03416,31.30877),(30.03089,31.31403),(30.03454,31.31734),(30.0347,31.32073),(30.03886,31.32207),(30.04461,31.32907),(30.05238,31.32864),(30.05427,31.33046),(30.0367,31.34743),(30.0713,31.33854),(30.09385,31.34349),(30.09763,31.3242),(30.09093,31.32333),(30.08657,31.31952),(30.09063,31.31566),(30.09218,31.30921),(30.08747,31.30225),(30.09966,31.28931),(30.09782,31.28695),(30.1038,31.19385),(30.02477,31.10399),(29.92275,30.88992),(29.88273,30.86646),(29.97447,30.72668),(29.94728,30.69697),(30.00399,30.57499),(29.73192,30.45756),(29.60807,30.33693),(29.60157,30.46658),(29.59277,30.75252),(29.58185,30.98867))' where id = 1;

create or replace function public.in_service_area(p_lat double precision, p_lng double precision)
returns boolean language sql stable security definer set search_path = public as $$
  select p_lat is not null and p_lng is not null and case
      when s.service_area is not null then s.service_area @> point(p_lng, p_lat)
      else p_lat between s.area_min_lat and s.area_max_lat and p_lng between s.area_min_lng and s.area_max_lng
    end
    from public.settings s where s.id = 1
$$;
grant execute on function public.in_service_area(double precision, double precision) to anon, authenticated;

-- quick check: every row should say what the last column says
select place, public.in_service_area(lat, lng) as inside, expected
  from (values
    ('الشاطبي - كلية التجارة', 31.2100, 29.9100, true),
    ('كورنيش ستانلي',          31.2365, 29.9480, true),
    ('أبو قير',                31.3150, 30.0600, true),
    ('العجمي',                 31.0950, 29.7550, true),
    ('برج العرب الجديدة',      30.8490, 29.6120, true),
    ('كفر الدوار (البحيرة)',   31.1340, 30.1300, false),
    ('إدكو (البحيرة)',         31.3050, 30.3000, false),
    ('الحمام (مطروح)',         30.8300, 29.3900, false)
  ) as t(place, lat, lng, expected);
