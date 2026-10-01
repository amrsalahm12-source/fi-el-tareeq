import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { randomBytes } from 'node:crypto';
import { testEnv } from './env';

/** كل حسابات الاختبار إيميلها بيبدأ بـ qa-e2e- وبينتهي بـ @test.local: ده اللي بيتمسح، ومفيش حاجة تانية بتتلمس. */
export const QA_PREFIX = 'qa-e2e-';
export const QA_DOMAIN = '@test.local';

export function adminClient(): SupabaseClient {
  const { url, serviceKey } = testEnv();
  return createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
}

const must = (what: string, error: { message: string } | null) => {
  if (error) throw new Error(`${what}: ${error.message}`);
};

export interface QaUsers {
  password: string;
  merchant: { id: string; email: string };
  admin: { id: string; email: string };
  student: { id: string; email: string };
}

// الشاطبي ← سموحة: نفس نقط اختبار السيرفر (RUN_TESTS.sql)
export const STORE = { label: 'الشاطبي', lat: 31.2085, lng: 29.912 };
export const ROUTE_B = { label: 'سموحة', lat: 31.2156, lng: 29.9553 };

/** بيمسح أي حسابات اختبار قديمة (من تشغيلة اتقطعت) قبل ما نبدأ. */
export async function removeLeftovers(admin: SupabaseClient) {
  const { data, error } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
  must('قراءة الحسابات', error);
  const old = data.users.filter((u) => u.email?.startsWith(QA_PREFIX) && u.email.endsWith(QA_DOMAIN)).map((u) => u.id);
  if (old.length) await removeUsers(admin, old);
}

export async function createUsers(admin: SupabaseClient): Promise<QaUsers> {
  const password = `Qa-${randomBytes(9).toString('hex')}`;
  const make = async (name: string, meta: Record<string, string>) => {
    const email = `${QA_PREFIX}${name}${QA_DOMAIN}`;
    const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true, user_metadata: meta });
    must(`إنشاء حساب ${name}`, error);
    return { id: data.user!.id, email };
  };
  const merchant = await make('merchant', { role: 'merchant', full_name: 'QA تاجر', phone: '01000000881', store_name: 'QA محل' });
  const adminU = await make('admin', { role: 'customer', full_name: 'QA فريق', phone: '01000000882' });
  const student = await make('student', { role: 'student', full_name: 'QA طالب', phone: '01100000883', faculty: 'QA', study_year: 'سنة 3' });

  let r = await admin.from('profiles').update({ role: 'admin' }).eq('id', adminU.id);
  must('ترقية حساب الفريق', r.error);
  r = await admin.from('staff').upsert({ id: adminU.id, title: 'QA', perms: ['*'] });
  must('صلاحيات الفريق', r.error);
  r = await admin.from('merchant_profiles').update({ store_label: STORE.label, store_lat: STORE.lat, store_lng: STORE.lng }).eq('id', merchant.id);
  must('مكان المحل', r.error);
  r = await admin.from('student_profiles').update({
    verification: 'approved', avatar_path: 'qa/a.jpg', id_doc_path: 'qa/i.jpg', selfie_path: 'qa/s.jpg', card_path: 'qa/c.jpg',
    match_mode: 'route', route_radius_km: 3,
    route_a_label: STORE.label, route_a_lat: STORE.lat, route_a_lng: STORE.lng,
    route_b_label: ROUTE_B.label, route_b_lat: ROUTE_B.lat, route_b_lng: ROUTE_B.lng,
  }).eq('id', student.id);
  must('توثيق الطالب ومساره', r.error);
  return { password, merchant, admin: adminU, student };
}

/** بيمسح الحسابات وكل طلباتها ودفعاتها وصور الاستلام. آمن لو اتشغّل مرتين. */
export async function removeUsers(admin: SupabaseClient, ids: string[]) {
  if (!ids.length) return;
  const list = ids.join(',');
  const { data: orders, error } = await admin.from('orders').select('id').or(`creator_id.in.(${list}),student_id.in.(${list})`);
  must('قراءة طلبات الاختبار', error);
  const orderIds = (orders ?? []).map((o) => o.id as string);

  for (const id of orderIds) {
    const { data: files } = await admin.storage.from('parcels').list(id);
    if (files?.length) await admin.storage.from('parcels').remove(files.map((f) => `${id}/${f.name}`));
  }
  let r = await admin.from('ledger').delete().in('student_id', ids);
  must('مسح حركات المحفظة', r.error);
  if (orderIds.length) {
    r = await admin.from('ledger').delete().in('order_id', orderIds);
    must('مسح حركات الطلبات', r.error);
    r = await admin.from('orders').delete().in('id', orderIds);
    must('مسح الطلبات', r.error);
  }
  for (const id of ids) {
    const d = await admin.auth.admin.deleteUser(id);
    must('مسح حساب', d.error);
  }
}

/** بعد المسح: لازم مفيش ولا صف باقي. بيرجّع عدد اللي فاضل (المفروض 0). */
export async function leftoverCount(admin: SupabaseClient, ids: string[]) {
  const p = await admin.from('profiles').select('id', { count: 'exact', head: true }).in('id', ids);
  const o = await admin.from('orders').select('id', { count: 'exact', head: true }).or(`creator_id.in.(${ids.join(',')}),student_id.in.(${ids.join(',')})`);
  return (p.count ?? 0) + (o.count ?? 0);
}
