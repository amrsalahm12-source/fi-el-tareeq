-- =====================================================================
--  في الطريق — activate accounts stuck at "email not confirmed"
--  Accounts made while Supabase → Authentication → Email → "Confirm email"
--  was ON can't log in until confirmed. For the pilot we confirm them here.
--  Run in SQL Editor any time. Safe to re-run.
--  (Also turn "Confirm email" OFF so new sign-ups don't get stuck again.)
-- =====================================================================
update auth.users
   set email_confirmed_at = coalesce(email_confirmed_at, now()),
       updated_at = now()
 where email_confirmed_at is null;

select count(*) filter (where email_confirmed_at is null) as still_unconfirmed,
       count(*) as total_accounts
  from auth.users;
