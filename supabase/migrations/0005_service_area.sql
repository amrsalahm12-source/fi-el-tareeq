-- =====================================================================
--  في الطريق — service area: Alexandria only
--  Run once in Supabase → SQL Editor (after 0004). Safe to re-run.
--  The box matches isInsideAlexandria() in src/lib/geo.ts.
--  To change the area later: update public.settings set area_min_lat = ... where id = 1;
-- =====================================================================
alter table public.settings
  add column if not exists area_min_lat double precision not null default 30.85,
  add column if not exists area_max_lat double precision not null default 31.33,
  add column if not exists area_min_lng double precision not null default 29.50,
  add column if not exists area_max_lng double precision not null default 30.30;

create or replace function public.in_service_area(p_lat double precision, p_lng double precision)
returns boolean language sql stable security definer set search_path = public as $$
  select p_lat is not null and p_lng is not null
     and p_lat between s.area_min_lat and s.area_max_lat
     and p_lng between s.area_min_lng and s.area_max_lng
    from public.settings s where s.id = 1
$$;
grant execute on function public.in_service_area(double precision, double precision) to anon, authenticated;

-- orders: pickup and dropoff must both be inside
create or replace function public.guard_order_area() returns trigger
language plpgsql set search_path = public as $$
begin
  if not public.in_service_area(new.pickup_lat, new.pickup_lng)
     or not public.in_service_area(new.dropoff_lat, new.dropoff_lng) then
    raise exception 'OUTSIDE_AREA';
  end if;
  return new;
end $$;
drop trigger if exists orders_area on public.orders;
create trigger orders_area before insert or update of pickup_lat, pickup_lng, dropoff_lat, dropoff_lng
  on public.orders for each row execute function public.guard_order_area();

-- students: both ends of the daily route
create or replace function public.guard_student_area() returns trigger
language plpgsql set search_path = public as $$
begin
  if (new.route_a_lat is not null and not public.in_service_area(new.route_a_lat, new.route_a_lng))
     or (new.route_b_lat is not null and not public.in_service_area(new.route_b_lat, new.route_b_lng)) then
    raise exception 'OUTSIDE_AREA';
  end if;
  return new;
end $$;
drop trigger if exists student_area on public.student_profiles;
create trigger student_area before insert or update of route_a_lat, route_a_lng, route_b_lat, route_b_lng
  on public.student_profiles for each row execute function public.guard_student_area();

-- merchants: store location
create or replace function public.guard_merchant_area() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.store_lat is not null and not public.in_service_area(new.store_lat, new.store_lng) then
    raise exception 'OUTSIDE_AREA';
  end if;
  return new;
end $$;
drop trigger if exists merchant_area on public.merchant_profiles;
create trigger merchant_area before insert or update of store_lat, store_lng
  on public.merchant_profiles for each row execute function public.guard_merchant_area();

-- quick check: should return true, false
select public.in_service_area(31.2001, 29.9187) as shatby_inside,
       public.in_service_area(30.0444, 31.2357) as cairo_inside;
