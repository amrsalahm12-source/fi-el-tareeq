-- Make an existing account an ops-team admin.
-- 1) Sign up normally in the app with the email you want (any role).
-- 2) Replace the email below, then run this in SQL Editor.
update public.profiles
   set role = 'admin'
 where id = (select id from auth.users where email = 'PUT-YOUR-EMAIL-HERE@example.com');
