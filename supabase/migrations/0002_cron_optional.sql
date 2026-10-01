-- OPTIONAL: housekeeping every minute: expire orders nobody accepted before pickup time,
-- and run the "best match" dispatch (settings.dispatch_mode = 'smart').
-- 1) Supabase Dashboard → Database → Extensions → enable "pg_cron"
-- 2) Run this file.
-- Without it, the ops dashboard and the students' apps run public.run_housekeeping() while they're open.
select cron.unschedule('fi-el-tareeq-expire') where exists (select 1 from cron.job where jobname = 'fi-el-tareeq-expire');
select cron.schedule('fi-el-tareeq-housekeeping', '* * * * *', $$ select public.run_housekeeping(); $$);
