import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { parseEnv } from 'node:util';

const read = (file: string): Record<string, string> => {
  const p = resolve(process.cwd(), file);
  return existsSync(p) ? (parseEnv(readFileSync(p, 'utf8')) as Record<string, string>) : {};
};

/** عنوان المشروع من .env، ومفتاح service_role من .env.test (الاتنين على جهازك بس ومش بيترفعوا). */
export function testEnv() {
  const app = read('.env');
  const test = read('.env.test');
  const url = (process.env.VITE_SUPABASE_URL || app.VITE_SUPABASE_URL || '').replace(/\/+$/, '');
  const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY || test.SUPABASE_SERVICE_ROLE_KEY || '';
  if (!url) throw new Error('مفيش VITE_SUPABASE_URL في ملف .env');
  if (!serviceKey) {
    throw new Error('مفيش مفتاح service_role. اعمل ملف .env.test جنب package.json وحط فيه سطر واحد: SUPABASE_SERVICE_ROLE_KEY=المفتاح');
  }
  return { url, serviceKey };
}
