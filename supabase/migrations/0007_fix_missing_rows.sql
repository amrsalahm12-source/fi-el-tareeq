-- =====================================================================
--  في الطريق — repair accounts that are missing their data rows
--  Why: accounts created before the tables existed, or from the Supabase
--  dashboard, or whose role was changed by hand, have no profile /
--  student_profiles / merchant_profiles row, so the app waits forever.
--  Run once in Supabase → SQL Editor (after the other files). Safe to re-run.
-- =====================================================================

-- 1) every login gets a profile (role from sign-up data; never admin)
insert into public.profiles (id, role, full_name, phone)
select u.id,
       case coalesce(u.raw_user_meta_data->>'role', 'customer')
         when 'student' then 'student'::public.user_role
         when 'merchant' then 'merchant'::public.user_role
         else 'customer'::public.user_role end,
       coalesce(nullif(u.raw_user_meta_data->>'full_name', ''), split_part(u.email, '@', 1), 'مستخدم'),
       u.raw_user_meta_data->>'phone'
  from auth.users u
 where not exists (select 1 from public.profiles p where p.id = u.id);

-- 2) every student / merchant gets their extra row
insert into public.student_profiles (id, faculty, study_year)
select p.id, u.raw_user_meta_data->>'faculty', u.raw_user_meta_data->>'study_year'
  from public.profiles p join auth.users u on u.id = p.id
 where p.role = 'student' and not exists (select 1 from public.student_profiles s where s.id = p.id);

insert into public.merchant_profiles (id, store_name)
select p.id, u.raw_user_meta_data->>'store_name'
  from public.profiles p join auth.users u on u.id = p.id
 where p.role = 'merchant' and not exists (select 1 from public.merchant_profiles m where m.id = p.id);

-- 3) from now on: if someone's role is changed by hand, create the matching row automatically
create or replace function public.ensure_role_row() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.role = 'student' then
    insert into public.student_profiles (id) values (new.id) on conflict (id) do nothing;
  elsif new.role = 'merchant' then
    insert into public.merchant_profiles (id) values (new.id) on conflict (id) do nothing;
  end if;
  return new;
end $$;
drop trigger if exists profiles_role_row on public.profiles;
create trigger profiles_role_row after update of role on public.profiles
  for each row execute function public.ensure_role_row();

-- 4) the app calls this if it still finds a missing row for the logged-in person (self-repair)
create or replace function public.repair_my_account() returns text
language plpgsql security definer set search_path = public as $$
declare u auth.users; r public.user_role;
begin
  select * into u from auth.users where id = auth.uid();
  if u.id is null then raise exception 'NOT_ALLOWED'; end if;
  insert into public.profiles (id, role, full_name, phone)
  values (u.id,
          case coalesce(u.raw_user_meta_data->>'role', 'customer')
            when 'student' then 'student'::public.user_role
            when 'merchant' then 'merchant'::public.user_role
            else 'customer'::public.user_role end,
          coalesce(nullif(u.raw_user_meta_data->>'full_name', ''), split_part(u.email, '@', 1), 'مستخدم'),
          u.raw_user_meta_data->>'phone')
  on conflict (id) do nothing;
  select role into r from public.profiles where id = u.id;
  if r = 'student' then
    insert into public.student_profiles (id, faculty, study_year)
    values (u.id, u.raw_user_meta_data->>'faculty', u.raw_user_meta_data->>'study_year') on conflict (id) do nothing;
  elsif r = 'merchant' then
    insert into public.merchant_profiles (id, store_name)
    values (u.id, u.raw_user_meta_data->>'store_name') on conflict (id) do nothing;
  end if;
  return r::text;
end $$;
revoke execute on function public.repair_my_account() from public, anon;
grant execute on function public.repair_my_account() to authenticated;

-- check: all three numbers should be 0
select
  (select count(*) from auth.users u where not exists (select 1 from public.profiles p where p.id = u.id)) as logins_without_profile,
  (select count(*) from public.profiles p where p.role = 'student' and not exists (select 1 from public.student_profiles s where s.id = p.id)) as students_missing_row,
  (select count(*) from public.profiles p where p.role = 'merchant' and not exists (select 1 from public.merchant_profiles m where m.id = p.id)) as merchants_missing_row;
