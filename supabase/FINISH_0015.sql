-- تحديث صغير لزرار «مسح/أرشفة حساب»: لما حساب طالب يتأرشف، رقم المحفظة بتاعه يتمسح هو كمان.
-- الصقه كله في Supabase ← SQL Editor ← Run. آمن لو اتشغّل أكتر من مرة.

create or replace function public.admin_remove_user(p_user uuid, p_reason text default null)
returns text language plpgsql security definer set search_path = public as $$
declare p public.profiles; used boolean;
begin
  perform public.assert_perm('people.manage');
  select * into p from public.profiles where id = p_user for update;
  if p.id is null then raise exception 'NOT_FOUND'; end if;
  if p.role = 'admin' or p_user = auth.uid() then raise exception 'NOT_ALLOWED'; end if;
  used := exists (select 1 from public.orders where creator_id = p_user or student_id = p_user)
       or exists (select 1 from public.ledger where student_id = p_user)
       or exists (select 1 from public.order_events where actor_id = p_user)
       or exists (select 1 from public.ratings where ratee_id = p_user)
       or exists (select 1 from public.issues where opened_by = p_user)
       or exists (select 1 from public.student_profiles where referred_by = p_user);
  perform public._staff_log('removed', null, coalesce(p.full_name, '') || ' • ' || coalesce(p.phone, '') || ' • ' || p.role || coalesce(' • ' || nullif(trim(p_reason), ''), ''));
  if not used then
    begin
      delete from auth.users where id = p_user;
      delete from public.profiles where id = p_user;
      return 'deleted';
    exception when foreign_key_violation then null;   -- مربوط بحاجة تانية: نأرشفه بدل المسح
    end;
  end if;
  -- أرشفة
  delete from public.order_requests where student_id = p_user;
  insert into public.order_events(order_id, actor_id, kind, note)
    select id, auth.uid(), 'released', 'الطلب رجع للطلبة بعد أرشفة حساب الطالب' from public.orders where student_id = p_user and status = 'accepted';
  update public.orders set status = 'waiting', student_id = null, accepted_at = null where student_id = p_user and status = 'accepted';
  delete from public.saved_recipients where owner_id = p_user;
  delete from public.saved_places where owner_id = p_user;
  update public.student_profiles set is_online = false, id_doc_path = null, selfie_path = null, card_path = null, avatar_path = null,
         payout_handle = null, payout_wallet = null, here_lat = null, here_lng = null, route_path = null, pains = null, needs = null
   where id = p_user;
  update public.merchant_profiles set store_lat = null, store_lng = null where id = p_user;
  update public.profiles set archived = true, blocked = true, blocked_reason = coalesce(nullif(trim(p_reason), ''), 'حساب مؤرشف'),
         blocked_at = now(), blocked_by = auth.uid(), full_name = 'حساب مؤرشف', phone = null
   where id = p_user;
  begin
    update auth.users set email = 'archived+' || p_user::text || '@deleted.local', banned_until = 'infinity'::timestamptz,
                          raw_user_meta_data = '{}'::jsonb where id = p_user;
  exception when others then
    update auth.users set email = 'archived+' || p_user::text || '@deleted.local', raw_user_meta_data = '{}'::jsonb where id = p_user;
  end;
  begin delete from auth.refresh_tokens where user_id = p_user::text; exception when others then null; end;
  begin delete from auth.sessions where user_id = p_user; exception when others then null; end;
  return 'archived';
end $$;

revoke execute on function public.admin_remove_user(uuid, text) from public, anon;
grant execute on function public.admin_remove_user(uuid, text) to authenticated;
select 'تمام ✅' as result;
