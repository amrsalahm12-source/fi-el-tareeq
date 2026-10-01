# في الطريق (Fi El Tareeq) — rules for Claude Code

Crowd-shipping MVP in Alexandria: university students ("بطل الطريق" / Road Hero) carry small parcels along their daily routes.
React + TypeScript + Vite PWA · Supabase (Postgres + RLS + RPCs) · Leaflet/OpenStreetMap · Cloudflare Pages.
The owner (Amr) is non-technical and writes in Egyptian Arabic: answer in Egyptian Arabic, short and practical.

## Never
- Never use the word "مندوب" anywhere (UI, SQL notes, messages). The student is always "بطل الطريق" (`{hero}` / `{heroes}` in i18n).
- Never touch `.env` (real keys). Never print or commit keys.
- Never add cash-on-delivery / collecting the product price: the app only handles the delivery fee (owner's decision).
- Never change an old migration that is already applied. Every DB change = a NEW file `supabase/migrations/00NN_name.sql`
  (next free number), safe to re-run, AND appended to `supabase/SETUP_ALL.sql` before the "الفحص النهائي" block.
- Never weaken RLS or grant a table/function to `authenticated` without a reason. Internal helpers start with `_` and are revoked.
- Don't rewrite the app in another framework, and don't add features nobody asked for.

## Always
- Every user-facing string goes through `t('key')` and exists in BOTH `src/i18n/ar.ts` and `src/i18n/en.ts`
  (en is typed from ar, so a missing key fails `tsc`). Arabic is Egyptian colloquial, short.
- The brand text in top bars / tab titles is the logo text `X الطريق` (`LOGO_TEXT` + `rtlTitle()` in `src/i18n`).
- Handle empty/null data from RPCs (an empty database must never crash a screen).
- New server error codes: raise them in SQL as a plain code (`raise exception 'TOO_CLOSE'`), add the code to `CODES` in
  `src/lib/api.ts`, and add `e.<CODE>` to both i18n files.

## Check before saying "done"
1. `npx tsc --noEmit -p .` — must be clean.
2. `npm run build` — must succeed.
3. Any SQL change: run `supabase/tests/RUN_TESTS.sql` (Supabase SQL Editor, or psql). It creates test accounts and orders,
   runs the full order journey + security checks, then rolls EVERYTHING back. Every row must be `PASS`.
   Add a test there for every bug you fix on the server.

## Map of the code
- `src/features/student/StudentApp.tsx` — student face (orders, task, wallet, profile, route, survey)
- `src/features/sender/SenderApp.tsx` — merchant `/m` + customer `/c` (3-step new order, order page, account)
- `src/features/track/Track.tsx` — public recipient page `/t/:token`
- `src/features/admin/Admin.tsx`, `People.tsx` — team dashboard (permissions in `public.staff.perms`)
- `src/lib/api.ts` (all RPC calls), `auth.tsx`, `hooks.ts` (`useLive`), `geo.ts` (OSRM + Nominatim), `location.ts`
- `supabase/migrations/` — 0001..0013 in order; `SETUP_ALL.sql` = all of them in one file; `RESET_KEEP_TEAM.sql` wipes data but keeps the team
- Product decisions: `docs/ARCHITECTURE.md`, `docs/KPIS.md`, `docs/VOICE.md` (tone per face)

## Known limits (not bugs)
- Web app: live location and new-order alerts only work while the app is open on screen. Fix = Android build (Capacitor), planned later.
- OSRM public server is for testing; it falls back to straight line × 1.3 when down.
