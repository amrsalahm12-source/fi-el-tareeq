import { expect, test, type BrowserContext, type Page } from '@playwright/test';
import type { SupabaseClient } from '@supabase/supabase-js';
import { ar } from '../../src/i18n/ar';
import { adminClient, createUsers, leftoverCount, removeLeftovers, removeUsers, ROUTE_B, STORE, type QaUsers } from './qa-data';

/* رحلة الطلب كاملة زي المستخدم الحقيقي:
   تاجر يعمل طلب ← الفريق يأكد الدفع ← طالب موثّق يقبل ويستلم ويسلّم بالكود ← التاجر يشوف "اتسلّم".
   الحسابات التجريبية بتتمسح في الآخر حتى لو الاختبار فشل في النص. */

const MOBILE = { width: 390, height: 844 };
const DESKTOP = { width: 1280, height: 800 };
// صورة PNG صغيرة بتتعامل كأنها صورة الطرد
const PHOTO = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64');

const done: { name: string; ok: boolean; why?: string }[] = [];
async function step(name: string, fn: () => Promise<void>) {
  try {
    await fn();
    done.push({ name, ok: true });
    console.log(`✅ ${name}`);
  } catch (e) {
    const why = String((e as Error).message).split('\n')[0];
    done.push({ name, ok: false, why });
    console.log(`❌ ${name}\n   السبب: ${why}`);
    throw e;
  }
}

/** الخرايط والعناوين الحرة برا التطبيق: بنثبّتها عشان الاختبار مايتعطلش لو الخدمة المجانية بطيئة. */
async function stubOutside(ctx: BrowserContext) {
  await ctx.route(/tile\.openstreetmap\.org|maptiler\.com/, (r) => r.abort());
  await ctx.route(/nominatim\.openstreetmap\.org\/search/, (r) =>
    r.fulfill({ json: [{ lat: String(ROUTE_B.lat), lon: String(ROUTE_B.lng), display_name: ROUTE_B.label }] }));
  await ctx.route(/nominatim\.openstreetmap\.org\/reverse/, (r) => r.fulfill({ json: { display_name: ROUTE_B.label } }));
}

async function login(page: Page, email: string, password: string, expectUrl: RegExp) {
  await page.goto('/login');
  await page.locator('input[type=email]').fill(email);
  await page.locator('input[type=password]').fill(password);
  await page.getByRole('button', { name: ar['l.submit'], exact: true }).click();
  await expect(page).toHaveURL(expectUrl);
}

test('رحلة الطلب كاملة: تاجر ← فريق ← طالب ← تسليم', async ({ browser }) => {
  const db: SupabaseClient = adminClient();
  let users: QaUsers | null = null;
  let orderId = '';
  const ctxs: BrowserContext[] = [];
  const errors: string[] = [];
  const open = async (viewport: { width: number; height: number }, extra: Record<string, unknown> = {}) => {
    const ctx = await browser.newContext({ viewport, locale: 'ar-EG', ...extra });
    ctxs.push(ctx);
    await stubOutside(ctx);
    const page = await ctx.newPage();
    page.on('pageerror', (e) => errors.push(e.message));
    return page;
  };

  try {
    await step('تجهيز الحسابات التجريبية (تاجر + فريق + طالب موثّق)', async () => {
      await removeLeftovers(db);
      users = await createUsers(db);
    });
    const u = users as unknown as QaUsers;

    const { data: settings } = await db.from('settings').select('require_payment_confirmation, dispatch_mode').eq('id', 1).single();
    console.log(`ℹ️  إعدادات المشروع: تأكيد الدفع ${settings?.require_payment_confirmation ? 'شغّال' : 'مقفول'} • التوزيع ${settings?.dispatch_mode}`);

    const merchant = await open(MOBILE);

    await step('التاجر يدخل', () => login(merchant, u.merchant.email, u.password, /\/m(\/|$)/));

    await step('التاجر يعمل طلب جديد (3 خطوات) وينشره', async () => {
      await merchant.locator('a[href="/m/new"]').first().click();
      // الخطوة 1: الاستلام من المحل جاهز، نختار مكان التسليم
      await merchant.locator('.picker-bar input').fill(ROUTE_B.label);
      await merchant.getByRole('button', { name: ar['mp.go'], exact: true }).click();
      await merchant.locator('.picker-results button').first().click();
      await expect(merchant.getByRole('button', { name: ar['c.next'], exact: true })).toBeEnabled();   // ظهر السعر
      await merchant.getByRole('button', { name: ar['c.next'], exact: true }).click();
      // الخطوة 2: المستلم والطرد والميعاد
      await merchant.getByLabel(ar['n.rcvName']).fill('مستلم QA');
      await merchant.getByLabel(ar['n.rcvPhone']).fill('01200000881');
      await merchant.getByLabel(ar['n.contents']).fill('كتب QA');
      await merchant.getByRole('button', { name: ar['n.q2'], exact: true }).click();
      await merchant.locator('label.check input[type=checkbox]').check();
      await merchant.getByRole('button', { name: ar['c.next'], exact: true }).click();
      // الخطوة 3: الدفع
      await merchant.locator('.paybox input').fill('QA-E2E');
      await merchant.getByRole('button', { name: ar['n.submit'], exact: true }).click();
      await expect(merchant).toHaveURL(/\/m\/o\/[0-9a-f-]{36}/);
      orderId = merchant.url().split('/m/o/')[1];
    });

    const { data: order } = await db.from('orders').select('order_no, status').eq('id', orderId).single();
    const orderNo = String(order?.order_no ?? '');

    if (settings?.require_payment_confirmation) {
      await step('الطلب مستني دفع، وحساب الفريق يأكد الدفع من اللوحة', async () => {
        expect(order?.status).toBe('awaiting_payment');
        const team = await open(DESKTOP);
        await login(team, u.admin.email, u.password, /\/admin/);
        await team.goto('/admin/orders');
        await team.getByRole('button', { name: ar['o.f.pay'], exact: true }).click();
        const row = team.locator('tr', { hasText: orderNo });
        await row.getByRole('button', { name: ar['o.confirm'], exact: true }).click();
        await expect(team.getByText(ar['o.confirmed'])).toBeVisible();
      });
    } else {
      console.log('⏭️  تأكيد الدفع مقفول في المشروع: الطلب اتنشر على طول، فخطوة الفريق اتخطّت');
    }

    const student = await open(MOBILE, { geolocation: { latitude: STORE.lat, longitude: STORE.lng }, permissions: ['geolocation'] });

    await step('الطالب الموثّق يدخل ويفتح أونلاين ويلاقي الطلب', async () => {
      await login(student, u.student.email, u.password, /\/s(\/|$)/);
      await student.getByRole('button', { name: ar['s.goOnline'] }).click();
      await expect(student.getByText(ar['s.online'])).toBeVisible();
      await expect(student.locator('.ticket', { hasText: STORE.label }).first()).toBeVisible({ timeout: 45_000 });
    });

    await step('الطالب يقبل الطلب', async () => {
      await student.locator('.ticket', { hasText: STORE.label }).first().click();
      await student.getByRole('button', { name: ar['s.a.accept'], exact: true }).click();
      await expect(student, 'لو الصفحة مافتحتش "مشواري"، يبقى التوزيع مش "الأول يقبل": الطلب مستني الفريق يوزّعه').toHaveURL(/\/s\/task/);
    });

    await step('الطالب يستلم الطرد (صورة تجريبية)', async () => {
      await student.locator('input[type=file]').setInputFiles({ name: 'parcel.png', mimeType: 'image/png', buffer: PHOTO });
      await student.getByRole('button', { name: ar['s.t.picked'], exact: true }).click();
      await expect(student.getByText(ar['s.t.step2'], { exact: true })).toBeVisible();
    });

    await step('الطالب يسلّم بالكود', async () => {
      const { data: sec, error } = await db.from('order_secrets').select('delivery_code').eq('order_id', orderId).single();
      if (error || !sec) throw new Error(`مقدرتش أقرا كود التسليم: ${error?.message}`);
      await student.getByLabel(ar['c.code']).fill(String(sec.delivery_code));
      await student.getByRole('button', { name: ar['s.t.confirm'], exact: true }).click();
      await expect(student).toHaveURL(/\/s\/wallet/);
    });

    await step('التاجر يشوف الطلب "اتسلّم"', async () => {
      await merchant.goto(`/m/o/${orderId}`);
      await expect(merchant.getByText(ar['st.delivered']).first()).toBeVisible();
    });
  } catch (e) {
    if (errors.length) console.log(`   أخطاء ظهرت في الصفحة: ${errors.slice(0, 3).join(' | ')}`);
    for (const [i, c] of ctxs.entries()) for (const p of c.pages()) await p.screenshot({ path: `test-results/فشل-${i}.png` }).catch(() => {});
    throw e;
  } finally {
    for (const c of ctxs) await c.close().catch(() => {});
    const ids = users ? [(users as QaUsers).merchant.id, (users as QaUsers).admin.id, (users as QaUsers).student.id] : [];
    if (ids.length) {
      try {
        await removeUsers(db, ids);
        const left = await leftoverCount(db, ids);
        console.log(left === 0 ? '🧹 اتمسحت كل الحسابات والطلبات التجريبية' : `⚠️  فاضل ${left} صف تجريبي ماتمسحش. شغّل الاختبار تاني وهيمسحهم`);
      } catch (e) {
        console.log(`⚠️  المسح فشل (${(e as Error).message}). شغّل الاختبار تاني وهيمسح القديم الأول`);
      }
    }
    const bad = done.filter((d) => !d.ok).length;
    console.log(`\nالنتيجة: ${done.length - bad} من ${done.length} خطوات نجحت${bad ? ` • ${bad} فشلت` : ' 🎉'}`);
  }
});
