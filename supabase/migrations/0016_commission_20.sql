-- 0016: عمولة المنصة 20% من سعر التوصيل (قرار 12 نوفمبر 2026، بدل 15%)
-- آمن لو اتشغّل أكتر من مرة. الطلبات القديمة بتفضل بعمولتها وقت ما اتعملت.
alter table public.settings alter column commission_pct set default 20;
update public.settings set commission_pct = 20, updated_at = now() where id = 1;
