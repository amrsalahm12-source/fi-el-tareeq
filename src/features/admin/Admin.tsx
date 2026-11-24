import { useEffect, useMemo, useState } from 'react';
import { Navigate, NavLink, Route, Routes } from 'react-router-dom';
import { api, humanError, signedUrl, type NewOrderInput } from '../../lib/api';
import { useAuth } from '../../lib/auth';
import { useLive } from '../../lib/hooks';
import { supabase } from '../../lib/supabase';
import { date, egp, km, sizeLabel, waLink, when } from '../../lib/format';
import { LangToggle, t, useTabTitle, type Key } from '../../i18n';
import type { Candidate, Issue, IssueStatus, Kpis, KpisExtra, MerchantProfile, Order, OrderEvent, OrderStatus, ParcelSize, Point, Profile, Settings, StudentProfile } from '../../lib/types';
import { Chips, Field, Logo, Sheet, Spinner, StatusPill, useToast } from '../../components/ui';
import { AdminMap, orderTone } from '../../components/AdminMap';
import { MapPicker } from '../../components/Maps';
import { ActivitySection, EventsPanel, LowRatings, OrderDetailSheet, OrderSearch, OrdersExport, PeoplePage, TempPasswordSheet } from './People';

type Student = StudentProfile & { profile?: Profile };
type Can = (p: string) => boolean;

/* ---------- data for the operational tabs (only what the member may read) ---------- */
async function loadOps(can: Can) {
  const seeOrders = can('orders.view') || can('payments.confirm');
  const seePeople = can('orders.view') || can('verify') || can('payouts');
  // expire late orders + run the "best match" dispatch (also runs from pg_cron if enabled)
  if (seeOrders) await api.housekeeping().catch(() => api.expireOverdue().catch(() => 0));
  const since = new Date(Date.now() - 30 * 864e5).toISOString();
  const empty = { data: [] as never[], error: null };
  const [orders, events, students, profiles, payments, requests, settings] = await Promise.all([
    seeOrders ? supabase.from('orders').select('*').gte('created_at', since).order('created_at', { ascending: false }).limit(500) : empty,
    can('orders.view') ? supabase.from('order_events').select('*').order('created_at', { ascending: false }).limit(40) : empty,
    seePeople ? supabase.from('student_profiles').select('*') : empty,
    seePeople ? supabase.from('profiles').select('*') : empty,
    seeOrders ? supabase.from('payments').select('order_id, amount, status, reference, method') : empty,
    can('orders.view') ? supabase.from('order_requests').select('*') : empty,
    api.settings(),
  ]);
  const err = orders.error || students.error || profiles.error;
  if (err) throw new Error(humanError(err));
  const byId = new Map((profiles.data as Profile[]).map((p) => [p.id, p]));
  return {
    orders: orders.data as Order[],
    events: events.data as OrderEvent[],
    students: (students.data as StudentProfile[]).map((s) => ({ ...s, profile: byId.get(s.id) })) as Student[],
    payments: (payments.data ?? []) as { order_id: string; amount: number; status: string; reference: string | null; method: string | null }[],
    requests: (requests.data ?? []) as { order_id: string; student_id: string }[],
    settings, byId,
  };
}
type Ops = Awaited<ReturnType<typeof loadOps>>;

const permLabel = (p: string) => { const k = `perm.${p}` as Key; const v = t(k); return v === k ? p : v; };

export default function Admin() {
  const { profile, staff, can, signOut } = useAuth();
  const [pw, setPw] = useState(false);
  useTabTitle('tab.admin');
  const seeOps = can('orders.view') || can('payments.confirm') || can('verify') || can('payouts') || can('settings');
  const d = useLive(() => (seeOps ? loadOps(can) : Promise.resolve(null)), [staff?.perms.join(',')],
    { every: 30000, tables: seeOps ? ['orders', 'order_events', 'student_profiles'] : [] });
  const pending = d.data?.students.filter((s) => s.verification === 'pending').length || 0;
  const awaiting = d.data?.orders.filter((o) => o.status === 'awaiting_payment').length || 0;

  if (!staff) return <Spinner />;
  const tabs = [
    { to: '/admin', t: t('ad.tab.kpi'), show: can('dashboard'), end: true, badge: 0 },
    { to: '/admin/orders', t: t('ad.tab.orders'), show: can('orders.view') || can('payments.confirm'), end: false, badge: awaiting },
    { to: '/admin/map', t: t('ad.tab.map'), show: can('orders.view'), end: false, badge: 0 },
    { to: '/admin/issues', t: t('ad.tab.issues'), show: can('orders.view'), end: false, badge: 0 },
    { to: '/admin/people', t: t('ad.tab.people'), show: can('people.view'), end: false, badge: 0 },
    { to: '/admin/verify', t: t('ad.tab.verify'), show: can('verify'), end: false, badge: pending },
    { to: '/admin/payouts', t: t('ad.tab.payouts'), show: can('payouts'), end: false, badge: 0 },
    { to: '/admin/settings', t: t('ad.tab.settings'), show: can('settings'), end: false, badge: 0 },
    { to: '/admin/team', t: t('ad.tab.team'), show: can('*'), end: false, badge: 0 },
  ].filter((x) => x.show);

  return (
    <div className="admin">
      <header className="admin-top">
        <div className="row gap"><Logo kind="lockup" tone="white" h={34} /><span className="admin-board">{t('ad.board')}</span></div>
        <nav className="admin-tabs">
          {tabs.map((x) => <NavLink key={x.to} to={x.to} end={x.end}>{x.t}{x.badge ? <em>{x.badge}</em> : null}</NavLink>)}
        </nav>
        <div className="row gap who">
          <div className="who-t"><b>{profile?.full_name}</b><span>{staff.title || t('ad.defaultTitle')}</span></div>
          <LangToggle light />
          <button className="btn small ghost-light" onClick={() => setPw(true)}>{t('ad.pw')}</button>
          <button className="btn small ghost-light" onClick={signOut}>{t('ad.out')}</button>
        </div>
      </header>
      <main className="admin-main">
        {d.data?.settings.weather_alert && <div className="card banner-storm admin-storm"><b>{t('wx.bannerT')}</b> {d.data.settings.weather_note || t('wx.adminOn', { km: d.data.settings.alert_max_km, n: egp(d.data.settings.alert_surcharge) })}</div>}
        {!tabs.length ? <p className="hint">{t('ad.noPerms')}</p> : (
          <Routes>
            <Route index element={can('dashboard') ? <KpiPage /> : <Navigate to={tabs[0].to} replace />} />
            <Route path="orders" element={d.data ? <Orders d={d.data} reload={d.reload} can={can} /> : <Spinner />} />
            <Route path="map" element={<MapPage />} />
            <Route path="issues" element={<IssuesPage can={can} byId={d.data?.byId} orders={d.data?.orders} />} />
            <Route path="people" element={<PeoplePage can={can} />} />
            <Route path="verify" element={d.data ? <Verify d={d.data} reload={d.reload} /> : <Spinner />} />
            <Route path="payouts" element={<Payouts />} />
            <Route path="settings" element={d.data ? <SettingsPage s={d.data.settings} reload={d.reload} /> : <Spinner />} />
            <Route path="team" element={<Team />} />
          </Routes>
        )}
        {d.error && <p className="hint bad">{d.error}</p>}
      </main>
      {pw && <ChangePassword onClose={() => setPw(false)} />}
    </div>
  );
}

/* ================= المؤشرات ================= */
const pct = (a: number, b: number) => (b ? Math.round((a / b) * 100) : null);

function KpiPage() {
  const k = useLive(() => Promise.all([api.kpis(), api.kpisExtra().catch(() => null)]), [], { every: 60000, tables: ['orders'] });
  if (k.error) return <p className="hint bad">{k.error}</p>;
  if (!k.data) return <Spinner />;
  return <><KpiView k={k.data[0]} x={k.data[1]} /><div className="dash mt16"><ActivitySection /></div></>;
}

export function KpiView({ k, x }: { k: Kpis; x?: KpisExtra | null }) {
  const P = k.pilot;
  const success = pct(k.delivered, k.delivered + k.failed_after_accept);
  const fill = pct(k.accepted_ever, k.accepted_ever + k.expired);
  const onTime = pct(k.on_time_pickups, k.pickups);
  const decision = k.merchants_reordered >= P.target_reorders
    ? { t: t('k.dec.ok'), c: 'ok', s: t('k.dec.okS') }
    : k.merchants_reordered === P.target_reorders - 1
      ? { t: t('k.dec.warn'), c: 'warn', s: t('k.dec.warnS') }
      : { t: t('k.dec.bad'), c: 'bad', s: t('k.dec.badS') };
  const maxDay = Math.max(1, ...k.daily.map((d) => Math.max(d.created, d.delivered)));

  return (
    <div className="dash">
      <div className="dhead">
        <div><span className="eyebrow">{t('k.eyebrow')}</span><h1>{t('k.day', { d: P.day, n: P.days })}</h1></div>
        <div className="pilot"><span>{t('k.started', { date: date(P.start) })}</span><span>{t('k.live')}</span></div>
      </div>

      <div className="kpis">
        <div className="kpi main"><small>{t('k.main')}</small>
          <b className="num">{t('k.of', { a: k.merchants_reordered, b: P.target_merchants })}</b>
          <span className="tgt">{t('k.target', { a: P.target_reorders, b: P.target_merchants })}</span>
          <div className="bar"><i style={{ width: `${Math.min(100, (k.merchants_reordered / Math.max(1, P.target_merchants)) * 100)}%` }} /></div></div>
        <div className={`kpi decision ${decision.c}`}><small>{t('k.decisionL')}</small><b>{decision.t}</b><span className="tgt">{decision.s}</span></div>
      </div>

      <Section title={t('k.guards')} sub={t('k.guardsS')}>
        <Kpi label={t('k.success')} value={success === null ? '—' : `${success}%`} target={t('k.successT', { n: P.target_success })}
          tone={success === null ? '' : success >= P.target_success ? 'ok' : 'bad'} hint={t('k.successH', { a: k.delivered, b: k.failed_after_accept })} />
        <Kpi label={t('k.lecture')} value={k.lecture_late} target={t('k.zero')} tone={k.lecture_late ? 'bad' : 'ok'} hint={t('k.lectureH')} />
      </Section>

      <Section title={t('k.demand')} sub={t('k.demandS')}>
        <Kpi label={t('k.mActive')} value={t('k.of', { a: k.merchants_active, b: P.target_merchants })} hint={t('k.mTotal', { n: k.merchants_total })} />
        <Kpi label={t('k.orders')} value={k.orders_total} hint={t('k.ordersH', { a: k.orders_merchant, b: k.orders_customer })} />
        <Kpi label={t('k.cRepeat')} value={t('k.of', { a: k.customers_repeat, b: k.customers_total })} />
        <Kpi label={t('k.avgPrice')} value={k.avg_price ? egp(k.avg_price) : '—'} />
      </Section>

      <Section title={t('k.supply')} sub={t('k.supplyS')}>
        <Kpi label={t('k.approved')} value={t('k.of', { a: k.students_approved, b: P.target_students })} hint={t('k.approvedH', { a: k.students_pending, b: k.students_registered })} />
        <Kpi label={t('k.active')} value={k.students_active} />
        <Kpi label={t('k.online')} value={k.students_online} />
        <Kpi label={t('k.net')} value={k.avg_net ? egp(k.avg_net) : '—'} hint={t('k.netH', { n: egp(k.student_earnings) })} />
      </Section>

      <Section title={t('k.ops')} sub={t('k.opsS')}>
        <Kpi label={t('k.fill')} value={fill === null ? '—' : `${fill}%`} hint={t('k.fillH', { n: k.expired })} tone={fill !== null && fill < 50 ? 'warn' : ''} />
        <Kpi label={t('k.accept')} value={k.median_accept_min === null ? '—' : t('c.min', { n: k.median_accept_min })} hint={t('k.acceptH')} />
        <Kpi label={t('k.onTime')} value={onTime === null ? '—' : `${onTime}%`} hint={t('k.onTimeH')} />
        <Kpi label={t('k.duration')} value={k.avg_delivery_min === null ? '—' : t('c.min', { n: k.avg_delivery_min })} hint={t('k.durationH')} />
        <Kpi label={t('k.inProgress')} value={k.in_progress} hint={t('k.inProgressH', { a: k.waiting, b: k.awaiting_payment })} />
      </Section>

      <Section title={t('k.quality')} sub={t('k.qualityS')}>
        <Kpi label={t('k.rating')} value={k.avg_rating ? `${k.avg_rating} ★` : '—'} hint={t('k.ratingH', { n: k.ratings_count })} tone={k.avg_rating && k.avg_rating < 4 ? 'warn' : ''} />
        <Kpi label={t('k.released')} value={k.released} hint={t('k.releasedH')} tone={k.released > 2 ? 'warn' : ''} />
        <Kpi label={t('k.codeFail')} value={k.code_failures} tone={k.code_failures > 3 ? 'warn' : ''} />
        <Kpi label={t('k.issues')} value={k.issues} hint={t('k.issuesH')} />
        {x && <Kpi label={t('k.issuesOpen')} value={x.issues_open} hint={t('k.issuesOpenH', { n: x.issues_overdue })} tone={x.issues_overdue ? 'bad' : x.issues_open ? 'warn' : ''} />}
      </Section>

      {x && (
        <Section title={t('k.new')} sub={t('k.newS')}>
          <Kpi label={t('k.fund')} value={egp(x.fund_balance)} hint={t('k.fundH', { n: egp(x.fund_claims) })} />
          <Kpi label={t('k.referrals')} value={t('k.of', { a: x.referral_done, b: x.referred_students })} hint={t('k.referralsH', { n: egp(x.referral_paid) })} />
          <Kpi label={t('k.nearby')} value={x.nearby_students} hint={t('k.nearbyH')} />
          <Kpi label={t('k.staffOrders')} value={x.staff_orders} hint={t('k.staffOrdersH')} />
          <Kpi label={t('k.weather')} value={x.weather_alert ? t('k.weatherOn') : t('k.weatherOff')} tone={x.weather_alert ? 'warn' : 'ok'} />
        </Section>
      )}

      <Section title={t('k.money')} sub={t('k.moneyS')}>
        <Kpi label={t('k.gmv')} value={egp(k.gmv)} />
        <Kpi label={t('k.revenue')} value={egp(k.revenue)} />
        <Kpi label={t('k.earned')} value={egp(k.student_earnings)} />
      </Section>

      <section className="panel">
        <h2>{t('k.daily')}</h2><p className="ps">{t('k.dailyS')}</p>
        <div className="chart" role="img" aria-label={t('k.dailyAria')}>
          {k.daily.map((d) => (
            <div className="col" key={d.d}>
              <div className="bars">
                <i className="b1" style={{ height: `${(d.created / maxDay) * 100}%` }} title={`${d.created}`} />
                <i className="b2" style={{ height: `${(d.delivered / maxDay) * 100}%` }} title={`${d.delivered}`} />
              </div>
              <span className="num">{new Date(d.d).getDate()}</span>
            </div>
          ))}
        </div>
        <div className="legend"><span><i className="b1" />{t('k.created')}</span><span><i className="b2" />{t('k.deliveredL')}</span></div>
      </section>
    </div>
  );
}

function Section({ title, sub, children }: { title: string; sub: string; children: React.ReactNode }) {
  return (
    <section className="kpi-sec">
      <div className="kpi-sec-h"><h2>{title}</h2><span>{sub}</span></div>
      <div className="kpis">{children}</div>
    </section>
  );
}
function Kpi({ label, value, target, hint, tone = '' }: { label: string; value: React.ReactNode; target?: string; hint?: string; tone?: string }) {
  return (
    <div className="kpi"><small>{label}</small><b className={`num ${tone}`}>{value}</b>
      {target && <span className="tgt">{target}</span>}{hint && <span className="tgt">{hint}</span>}</div>
  );
}

/* ================= الطلبات ================= */
function Orders({ d, reload, can }: { d: Ops; reload: () => void; can: Can }) {
  const [f, setF] = useState<'live' | 'all' | OrderStatus>(can('orders.view') ? 'live' : 'awaiting_payment');
  const [creating, setCreating] = useState(false);
  const [detail, setDetail] = useState<string | null>(null);
  const rows = d.orders.filter((o) => f === 'all' || (f === 'live' ? !['delivered', 'cancelled', 'expired'].includes(o.status) : o.status === f));
  return (
    <div className="grid2">
      <section className="panel">
        <div className="row between wrap"><div><h2>{t('o.title')}</h2><p className="ps">{t('o.last30')} {d.settings.dispatch_mode === 'smart' ? `• ${t('o.smartOn', { n: d.settings.smart_wait_min })}` : ''}</p></div>
          {can('orders.manage') && <button className="btn small sun" onClick={() => setCreating(true)}>{t('co.btn')}</button>}
          <div className="seg">{([['live', 'o.f.live'], ['awaiting_payment', 'o.f.pay'], ['waiting', 'o.f.waiting'], ['delivered', 'o.f.delivered'], ['all', 'o.f.all']] as const).map(([v, k]) =>
            <button key={v} aria-pressed={f === v} onClick={() => setF(v)}>{t(k)}</button>)}</div></div>
        <div className="toolbar">
          <OrderSearch onOpen={setDetail} />
          {can('people.export') && can('orders.view') && <OrdersExport />}
        </div>
        <OrderTable orders={rows} d={d} reload={reload} can={can} onOpen={setDetail} />
        {detail && <OrderDetailSheet id={detail} onClose={() => setDetail(null)} />}
        {creating && <CreateOrderSheet s={d.settings} can={can} onClose={() => setCreating(false)} onDone={() => { setCreating(false); reload(); }} />}
      </section>
      <div className="stack-col">
      {(can('orders.manage') || can('settings')) && <WeatherCard s={d.settings} reload={reload} />}
      {can('orders.view') && <EventsPanel onOpen={setDetail} />}
      </div>
    </div>
  );
}

function OrderTable({ orders, d, reload, can, onOpen }: { orders: Order[]; d: Ops; reload: () => void; can: Can; onOpen: (id: string) => void }) {
  const toast = useToast();
  const [busy, setBusy] = useState<string | null>(null);
  const [pick, setPick] = useState<Order | null>(null);
  const approved = d.students.filter((s) => s.verification === 'approved');
  const run = async (id: string, fn: () => Promise<unknown>, ok: string) => {
    setBusy(id);
    try { await fn(); toast(ok); reload(); } catch (e) { toast((e as Error).message, 'bad'); } finally { setBusy(null); }
  };
  if (!orders.length) return <p className="hint">{t('o.none')}</p>;
  return (
    <div className="tbl"><table>
      <thead><tr>{(['o.h.order', 'o.h.sender', 'o.h.route', 'o.h.pickup', 'o.h.price', 'o.h.hero', 'o.h.status', 'o.h.action'] as Key[]).map((k) => <th key={k}>{t(k)}</th>)}</tr></thead>
      <tbody>{orders.map((o) => {
        const pay = d.payments.find((p) => p.order_id === o.id);
        const reqs = d.requests.filter((r) => r.order_id === o.id);
        const candidates = reqs.length ? approved.filter((s) => reqs.some((r) => r.student_id === s.id)) : approved.filter((s) => s.is_online);
        const open = !['delivered', 'cancelled', 'expired'].includes(o.status);
        return (
          <tr key={o.id}>
            <td className="num nowrap"><button type="button" className="linkish num" onClick={() => onOpen(o.id)} title={t('od.open')}>{o.order_no}</button><div className="hint">{when(o.created_at)}</div></td>
            <td>{o.sender_name}<div className="hint">{o.creator_role === 'merchant' ? t('o.merchant') : t('o.customer')}</div></td>
            <td>{o.pickup_label} {t('c.arrow')} {o.dropoff_label}<div className="hint">{o.contents} • {sizeLabel(o.size)} • {km(o.distance_km)}</div>
              {o.created_by_staff && <div className="hint">{t('co.viaWa')}</div>}</td>
            <td className="nowrap">{when(o.pickup_at)}</td>
            <td className="num nowrap">{egp(o.price)}<div className="hint">{t('o.net', { n: o.student_net })}</div></td>
            <td>{o.student_id ? d.byId.get(o.student_id)?.full_name ?? '—' : '—'}</td>
            <td><StatusPill status={o.status} /></td>
            <td className="actions">
              {o.status === 'awaiting_payment' && (
                <>
                  <span className="hint">{pay?.method === 'wallet' ? t('pm.wallet') : 'InstaPay'} • {t('o.ref', { r: pay?.reference || '—' })}</span>
                  {can('payments.confirm') && <button className="btn small primary" disabled={busy === o.id} onClick={() => run(o.id, () => api.confirmPayment(o.id), t('o.confirmed'))}>{t('o.confirm')}</button>}
                  {can('payments.confirm') && <button className="btn small ghost" disabled={busy === o.id} onClick={() => window.confirm(t('o.noTransferQ')) && run(o.id, () => api.cancelOrder(o.id, t('o.noTransferReason')), t('o.cancelledT'))}>{t('o.noTransfer')}</button>}
                </>
              )}
              {can('orders.manage') && ['waiting', 'requested'].includes(o.status) && (
                candidates.length || approved.length
                  ? <button className="btn small primary" disabled={busy === o.id} onClick={() => setPick(o)}>{reqs.length ? t('o.assignReq', { n: reqs.length }) : t('o.assignBest')}</button>
                  : <span className="hint">{t('o.noneOnline')}</span>
              )}
              {can('orders.manage') && open && o.status !== 'awaiting_payment' && (
                <button className="btn small ghost" disabled={busy === o.id} onClick={() => window.confirm(t('o.cancelQ')) && run(o.id, () => api.cancelOrder(o.id, t('o.cancelReason')), t('o.cancelledT'))}>{t('o.cancel')}</button>
              )}
            </td>
          </tr>
        );
      })}</tbody>
    </table>
    {pick && <CandidatesSheet o={pick} onClose={() => setPick(null)} onDone={() => { setPick(null); reload(); }} />}
    </div>
  );
}

/* ================= التوثيق ================= */
function Verify({ d, reload }: { d: Ops; reload: () => void }) {
  const toast = useToast();
  const [f, setF] = useState<'pending' | 'rejected' | 'approved'>('pending');
  const list = d.students.filter((s) => s.verification === f);
  const act = async (s: Student, status: 'approved' | 'rejected') => {
    const reason = status === 'rejected' ? window.prompt(t('v.reasonQ'), t('v.reasonDef')) ?? undefined : undefined;
    if (status === 'rejected' && reason === undefined) return;
    try { await api.setVerification(s.id, status, reason); toast(status === 'approved' ? t('v.approvedOk') : t('v.rejectedOk')); reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
  };
  return (
    <section className="panel">
      <div className="row between wrap"><div><h2>{t('v.title')}</h2><p className="ps">{t('v.help')}</p></div>
        <div className="seg">{([['pending', 'v.pending'], ['rejected', 'v.rejected'], ['approved', 'v.approved']] as const).map(([v, k]) =>
          <button key={v} aria-pressed={f === v} onClick={() => setF(v)}>{t(k)} ({d.students.filter((s) => s.verification === v).length})</button>)}</div></div>
      {!list.length ? <p className="hint">{t('v.none')}</p> : list.map((s) => (
        <div className="qitem" key={s.id}>
          <div className="av">{s.profile?.full_name?.slice(0, 1)}</div>
          <div className="grow"><b>{s.profile?.full_name}</b>
            <div className="hint">{s.faculty} • {s.study_year} • <span dir="ltr">{s.profile?.phone}</span></div>
            {s.rejection_reason && <div className="hint bad">{t('v.reason', { r: s.rejection_reason })}</div>}
            {s.payout_handle && <div className="hint">InstaPay: <span dir="ltr">{s.payout_handle}</span></div>}
            {s.payout_wallet && <div className="hint">{t('pm.wallet')}: <span dir="ltr">{s.payout_wallet}</span></div>}</div>
          <Docs s={s} />
          {s.verification !== 'approved' && <button className="btn small primary" onClick={() => act(s, 'approved')} disabled={!s.id_doc_path || !s.selfie_path || !s.card_path}>{t('v.approve')}</button>}
          <button className="btn small ghost" onClick={() => act(s, 'rejected')}>{s.verification === 'approved' ? t('v.revoke') : t('v.reject')}</button>
        </div>
      ))}
    </section>
  );
}

function Docs({ s }: { s: Student }) {
  const [urls, setUrls] = useState<(string | null)[]>([]);
  const [big, setBig] = useState<string | null>(null);
  useEffect(() => {
    Promise.all([...[s.id_doc_path, s.selfie_path, s.card_path].map((p) => signedUrl('verification', p)), signedUrl('avatars', s.avatar_path)]).then(setUrls);
  }, [s.id_doc_path, s.selfie_path, s.card_path, s.avatar_path]);
  return (
    <>
      <div className="docs">{[t('v.id'), t('v.selfie'), t('v.card'), t('v.avatar')].map((n, i) => urls[i]
        ? <button key={n} type="button" className="docbtn" onClick={() => setBig(urls[i])} aria-label={t('v.zoom', { t: n })}><img src={urls[i]!} alt={n} /></button>
        : <i key={n}>{n}<br />{t('v.missing')}</i>)}</div>
      {big && <Sheet onClose={() => setBig(null)} title={t('v.doc')}><img src={big} alt={t('v.doc')} className="doc-big" /></Sheet>}
    </>
  );
}

/* ================= التسويات ================= */
function Payouts() {
  const toast = useToast();
  const b = useLive(() => Promise.all([api.balances(), api.settings()]), [], { tables: ['ledger'] });
  if (b.error) return <p className="hint bad">{b.error}</p>;
  if (!b.data) return <Spinner />;
  const [rows, s] = b.data;
  const pay = async (id: string, amount: number) => {
    const ref = window.prompt(t('p.refQ', { n: amount }), '');
    if (ref === null) return;
    try { await api.recordPayout(id, amount, ref || 'InstaPay'); toast(t('p.ok')); b.reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
  };
  const due = rows.filter((r) => r.balance >= s.payout_threshold).reduce((a, r) => a + r.balance, 0);
  return (
    <section className="panel">
      <h2>{t('p.title')}</h2><p className="ps">{t('p.help', { n: s.payout_threshold })} <b className="num">{egp(due)}</b></p>
      {!rows.length ? <p className="hint">{t('p.none')}</p> : rows.map((r) => (
        <div className="qitem" key={r.student_id}>
          <div className="av">{r.full_name.slice(0, 1)}</div>
          <div className="grow"><b>{r.full_name}</b><div className="hint">{r.payout_handle ? <>{r.payout_method === 'wallet' ? t('pm.wallet') : 'InstaPay'}: <span dir="ltr">{r.payout_handle}</span></> : <>{t('p.noAccount')} • <span dir="ltr">{r.phone}</span></>}</div></div>
          <b className="num">{egp(r.balance)}</b>
          <button className="btn small primary" disabled={r.balance < s.payout_threshold} onClick={() => pay(r.student_id, r.balance)}>{t('p.paid')}</button>
        </div>
      ))}
    </section>
  );
}

/* ================= الإعدادات ================= */
function SettingsPage({ s, reload }: { s: Settings; reload: () => void }) {
  const toast = useToast();
  const [f, setF] = useState<Settings>(s);
  const num = (k: keyof Settings) => (e: React.ChangeEvent<HTMLInputElement>) => setF({ ...f, [k]: Number(e.target.value) });
  const save = async () => {
    try {
      await api.updateSettings({
        dispatch_mode: f.dispatch_mode, commission_pct: f.commission_pct, min_price: f.min_price, max_price: f.max_price,
        base_fee: f.base_fee, per_km: f.per_km, band1_km: f.band1_km, band2_km: f.band2_km, per_km2: f.per_km2, per_km3: f.per_km3,
        payout_threshold: f.payout_threshold, instapay_handle: f.instapay_handle, wallet_number: f.wallet_number ?? '',
        require_payment_confirmation: f.require_payment_confirmation, pilot_start: f.pilot_start || undefined, pilot_days: f.pilot_days,
        target_merchants: f.target_merchants, target_reorders: f.target_reorders, target_students: f.target_students, target_success: f.target_success,
        max_distance_km: f.max_distance_km, routing_url: f.routing_url, ops_whatsapp: f.ops_whatsapp ?? '', smart_wait_min: f.smart_wait_min,
        alert_max_km: f.alert_max_km, alert_surcharge: f.alert_surcharge,
        fund_per_order: f.fund_per_order, fund_max_cover: f.fund_max_cover, fund_undeclared_cover: f.fund_undeclared_cover,
        referral_bonus: f.referral_bonus, referral_upline_bonus: f.referral_upline_bonus,
        referral_min_deliveries: f.referral_min_deliveries, referral_max_depth: f.referral_max_depth,
      });
      toast(t('set.saved')); reload();
    } catch (e) { toast((e as Error).message, 'bad'); }
  };
  return (
    <section className="panel settings">
      <h2>{t('set.title')}</h2><p className="ps">{t('set.help')}</p>
      <h3>{t('set.pilot')}</h3>
      <div className="formgrid">
        <label className="field"><span className="field-l">{t('set.start')}</span><input type="date" value={f.pilot_start ?? ''} onChange={(e) => setF({ ...f, pilot_start: e.target.value })} /></label>
        <label className="field"><span className="field-l">{t('set.days')}</span><input type="number" value={f.pilot_days ?? 14} onChange={num('pilot_days')} /></label>
        <label className="field"><span className="field-l">{t('set.merchants')}</span><input type="number" value={f.target_merchants ?? 5} onChange={num('target_merchants')} /></label>
        <label className="field"><span className="field-l">{t('set.reorders')}</span><input type="number" value={f.target_reorders ?? 3} onChange={num('target_reorders')} /></label>
        <label className="field"><span className="field-l">{t('set.students')}</span><input type="number" value={f.target_students ?? 15} onChange={num('target_students')} /></label>
        <label className="field"><span className="field-l">{t('set.success')}</span><input type="number" value={f.target_success ?? 95} onChange={num('target_success')} /></label>
      </div>
      <h3>{t('set.who')}</h3>
      <div className="seg">
        <button aria-pressed={f.dispatch_mode === 'first'} onClick={() => setF({ ...f, dispatch_mode: 'first' })}>{t('set.first')}</button>
        <button aria-pressed={f.dispatch_mode === 'ops'} onClick={() => setF({ ...f, dispatch_mode: 'ops' })}>{t('set.ops')}</button>
        <button aria-pressed={f.dispatch_mode === 'smart'} onClick={() => setF({ ...f, dispatch_mode: 'smart' })}>{t('set.smart')}</button>
      </div>
      <p className="hint">{t(f.dispatch_mode === 'smart' ? 'set.smartHelp' : f.dispatch_mode === 'ops' ? 'set.opsHelp' : 'set.firstHelp')}</p>
      {f.dispatch_mode === 'smart' && (
        <div className="formgrid">
          <label className="field"><span className="field-l">{t('set.smartWait')}</span><input type="number" value={f.smart_wait_min} onChange={num('smart_wait_min')} /></label>
        </div>
      )}
      <h3>{t('set.pricing')}</h3>
      <p className="hint">{t('set.formula')}</p>
      <div className="formgrid">
        <label className="field"><span className="field-l">{t('set.base')}</span><input type="number" value={f.base_fee} onChange={num('base_fee')} /></label>
        <label className="field"><span className="field-l">{t('set.band1')}</span><input type="number" step="0.5" value={f.band1_km} onChange={num('band1_km')} /></label>
        <label className="field"><span className="field-l">{t('set.perKm1')}</span><input type="number" step="0.25" value={f.per_km} onChange={num('per_km')} /></label>
        <label className="field"><span className="field-l">{t('set.band2')}</span><input type="number" step="0.5" value={f.band2_km} onChange={num('band2_km')} /></label>
        <label className="field"><span className="field-l">{t('set.perKm2')}</span><input type="number" step="0.25" value={f.per_km2} onChange={num('per_km2')} /></label>
        <label className="field"><span className="field-l">{t('set.perKm3')}</span><input type="number" step="0.25" value={f.per_km3} onChange={num('per_km3')} /></label>
        <label className="field"><span className="field-l">{t('set.min')}</span><input type="number" value={f.min_price} onChange={num('min_price')} /></label>
        <label className="field"><span className="field-l">{t('set.max')}</span><input type="number" value={f.max_price} onChange={num('max_price')} /></label>
        <label className="field"><span className="field-l">{t('set.commission')}</span><input type="number" value={f.commission_pct} onChange={num('commission_pct')} /></label>
        <label className="field"><span className="field-l">{t('set.threshold')}</span><input type="number" value={f.payout_threshold} onChange={num('payout_threshold')} /></label>
      </div>
      <h3>{t('set.opsH')}</h3>
      <div className="formgrid">
        <label className="field"><span className="field-l">{t('set.maxKm')}</span><input type="number" value={f.max_distance_km} onChange={num('max_distance_km')} /></label>
        <label className="field"><span className="field-l">{t('set.opsWa')}</span><input dir="ltr" value={f.ops_whatsapp ?? ''} placeholder="01xxxxxxxxx" onChange={(e) => setF({ ...f, ops_whatsapp: e.target.value })} /></label>
        <label className="field"><span className="field-l">{t('set.routing')}</span><input dir="ltr" value={f.routing_url} onChange={(e) => setF({ ...f, routing_url: e.target.value })} /></label>
      </div>
      <p className="hint">{t('set.routingHelp')}</p>
      <h3>{t('set.weatherH')}</h3>
      <div className="formgrid">
        <label className="field"><span className="field-l">{t('set.alertKm')}</span><input type="number" value={f.alert_max_km} onChange={num('alert_max_km')} /></label>
        <label className="field"><span className="field-l">{t('set.alertFee')}</span><input type="number" value={f.alert_surcharge} onChange={num('alert_surcharge')} /></label>
      </div>
      <h3>{t('set.fundH')}</h3>
      <div className="formgrid">
        <label className="field"><span className="field-l">{t('set.fundPer')}</span><input type="number" value={f.fund_per_order} onChange={num('fund_per_order')} /></label>
        <label className="field"><span className="field-l">{t('set.fundMax')}</span><input type="number" value={f.fund_max_cover} onChange={num('fund_max_cover')} /></label>
        <label className="field"><span className="field-l">{t('set.fundUndecl')}</span><input type="number" value={f.fund_undeclared_cover} onChange={num('fund_undeclared_cover')} /></label>
      </div>
      <h3>{t('set.refH')}</h3>
      <div className="formgrid">
        <label className="field"><span className="field-l">{t('set.refBonus')}</span><input type="number" value={f.referral_bonus} onChange={num('referral_bonus')} /></label>
        <label className="field"><span className="field-l">{t('set.refUp')}</span><input type="number" value={f.referral_upline_bonus} onChange={num('referral_upline_bonus')} /></label>
        <label className="field"><span className="field-l">{t('set.refMin')}</span><input type="number" value={f.referral_min_deliveries} onChange={num('referral_min_deliveries')} /></label>
        <label className="field"><span className="field-l">{t('set.refDepth')}</span><input type="number" value={f.referral_max_depth} onChange={num('referral_max_depth')} /></label>
      </div>
      <p className="hint">{t('set.refHelp')}</p>
      <h3>{t('set.payment')}</h3>
      <label className="field"><span className="field-l">{t('set.instapay')}</span><input dir="ltr" value={f.instapay_handle} onChange={(e) => setF({ ...f, instapay_handle: e.target.value })} /></label>
      <label className="field"><span className="field-l">{t('set.wallet')}</span><input dir="ltr" inputMode="tel" placeholder="01xxxxxxxxx" value={f.wallet_number ?? ''} onChange={(e) => setF({ ...f, wallet_number: e.target.value })} /><span className="hint">{t('set.walletHint')}</span></label>
      <label className="check"><input type="checkbox" checked={f.require_payment_confirmation} onChange={(e) => setF({ ...f, require_payment_confirmation: e.target.checked })} />{t('set.requireConfirm')}</label>
      <button className="btn primary" onClick={save}>{t('c.save')}</button>
    </section>
  );
}

/* ================= الفريق ================= */
function Team() {
  const { profile, can } = useAuth();
  const toast = useToast();
  const [pw, setPw] = useState<{ name: string; phone: string | null; email: string; pw: string } | null>(null);
  const team = useLive(() => api.listStaff(), []);
  const reset = async (m: { id: string; full_name: string; email: string }) => {
    if (!window.confirm(t('ac.resetQ', { name: m.full_name }))) return;
    try { setPw({ name: m.full_name, phone: null, email: m.email, pw: await api.resetPassword(m.id) }); }
    catch (e) { toast((e as Error).message, 'bad'); }
  };
  if (team.error) return <p className="hint bad">{team.error}</p>;
  if (!team.data) return <Spinner />;
  return (
    <section className="panel">
      <h2>{t('tm.title')}</h2><p className="ps">{t('tm.help')}</p>
      {team.data.map((m) => (
        <div className="qitem" key={m.id}>
          <div className="av">{m.full_name.slice(0, 1)}</div>
          <div className="grow"><b>{m.full_name}</b><div className="hint">{m.title} • <span dir="ltr">{m.email}</span></div></div>
          <div className="chips">{m.perms.map((p) => <span key={p} className="pill tone-info">{permLabel(p)}</span>)}</div>
          {can('*') && m.id !== profile?.id && <button className="btn small ghost" onClick={() => reset(m)}>{t('ac.reset')}</button>}
        </div>
      ))}
      {pw && <TempPasswordSheet {...pw} onClose={() => setPw(null)} />}
    </section>
  );
}

function ChangePassword({ onClose }: { onClose: () => void }) {
  const toast = useToast();
  const [a, setA] = useState(''); const [b, setB] = useState(''); const [busy, setBusy] = useState(false);
  const save = async () => {
    if (a.length < 8) return toast(t('su.shortPw'), 'bad');
    if (a !== b) return toast(t('pw.mismatch'), 'bad');
    setBusy(true);
    const { error } = await supabase.auth.updateUser({ password: a });
    setBusy(false);
    if (error) return toast(humanError(error), 'bad');
    toast(t('pw.ok')); onClose();
  };
  return (
    <Sheet onClose={onClose} title={t('pw.title')}>
      <label className="field"><span className="field-l">{t('pw.new')}</span><input type="password" dir="ltr" value={a} onChange={(e) => setA(e.target.value)} autoComplete="new-password" /></label>
      <label className="field"><span className="field-l">{t('pw.again')}</span><input type="password" dir="ltr" value={b} onChange={(e) => setB(e.target.value)} autoComplete="new-password" /></label>
      <button className="btn primary" onClick={save} disabled={busy}>{t('c.save')}</button>
    </Sheet>
  );
}

/* ================= تنبيه النوة والجو ================= */
type Wx = { wind: number; gust: number; rain: number; code: number; maxGust: number; maxRain: number };
/** Live Alexandria weather (Open-Meteo, free, no key) with a nudge to switch the storm alert on. */
function WeatherCard({ s, reload }: { s: Settings; reload: () => void }) {
  const toast = useToast();
  const [note, setNote] = useState(s.weather_note ?? '');
  const wx = useLive<Wx | null>(async () => {
    const r = await fetch('https://api.open-meteo.com/v1/forecast?latitude=31.2&longitude=29.92&current=wind_speed_10m,wind_gusts_10m,precipitation,weather_code&hourly=wind_gusts_10m,precipitation&forecast_hours=24&wind_speed_unit=kmh&timezone=Africa%2FCairo');
    if (!r.ok) return null;
    const j = await r.json();
    return {
      wind: Math.round(j.current.wind_speed_10m), gust: Math.round(j.current.wind_gusts_10m), rain: j.current.precipitation, code: j.current.weather_code,
      maxGust: Math.round(Math.max(0, ...(j.hourly?.wind_gusts_10m ?? []))), maxRain: Math.max(0, ...(j.hourly?.precipitation ?? [])),
    };
  }, [], { every: 15 * 60000 });
  const w = wx.data;
  const rough = !!w && (w.gust >= 50 || w.rain >= 2 || w.code >= 95);
  const soon = !!w && !rough && (w.maxGust >= 55 || w.maxRain >= 3);
  const set = async (on: boolean) => {
    try { await api.setWeather(on, note); toast(on ? t('wx.onOk') : t('wx.offOk')); reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
  };
  return (
    <section className={`panel ${s.weather_alert ? 'storm-on' : ''}`}>
      <h2>{t('wx.title')}</h2>
      {w ? (
        <p className="ps">{t('wx.now', { wind: w.wind, gust: w.gust, rain: w.rain })} • {t('wx.next', { gust: w.maxGust, rain: w.maxRain.toFixed(1) })}</p>
      ) : <p className="ps">{wx.loading ? t('c.loading') : t('wx.noData')}</p>}
      {rough && !s.weather_alert && <p className="hint bad">{t('wx.suggest')}</p>}
      {soon && !s.weather_alert && <p className="hint warn">{t('wx.soon')}</p>}
      <label className="field"><span className="field-l">{t('wx.note')}</span><input value={note} onChange={(e) => setNote(e.target.value)} placeholder={t('wx.notePh')} /></label>
      <p className="hint">{t('wx.effect', { km: s.alert_max_km, n: egp(s.alert_surcharge) })}</p>
      {s.weather_alert
        ? <button className="btn small ghost" onClick={() => set(false)}>{t('wx.off')}</button>
        : <button className="btn small primary" onClick={() => set(true)}>{t('wx.on')}</button>}
    </section>
  );
}

/* ================= التوزيع الأذكى ================= */
function CandidatesSheet({ o, onClose, onDone }: { o: Order; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const c = useLive(() => api.candidates(o.id), [o.id]);
  const [busy, setBusy] = useState(false);
  const assign = async (x: Candidate) => {
    setBusy(true);
    try { await api.assign(o.id, x.student_id); toast(t('o.assigned')); onDone(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  return (
    <Sheet onClose={onClose} title={t('cd.title', { no: o.order_no })}>
      <p className="hint">{t('cd.help')}</p>
      {c.error ? <p className="hint bad">{c.error}</p> : !c.data ? <Spinner /> : !c.data.length ? <p className="hint">{t('o.noneOnline')}</p> : c.data.map((x, i) => (
        <div className="qitem" key={x.student_id}>
          <div className={`score ${x.score >= 70 ? 'hi' : x.score >= 45 ? 'mid' : 'lo'}`}><b className="num">{Math.round(x.score)}</b><small>/100</small></div>
          <div className="grow"><b>{x.full_name}</b> {i === 0 && <span className="pill tone-done">{t('cd.best')}</span>} {x.requested && <span className="pill tone-info">{t('cd.requested')}</span>}
            <div className="hint">{x.fit_km === null ? t('cd.noRoute') : t('cd.fit', { n: x.fit_km })} • ★ {Number(x.rating).toFixed(1)} • {t('hc.deliveries', { n: x.deliveries })}
              {x.active ? ` • ${t('mp.a.busy', { n: x.active })}` : ''} • {x.online ? t('mp.a.online') : t('mp.a.offline')}</div></div>
          <button className="btn small primary" disabled={busy} onClick={() => assign(x)}>{t('cd.assign')}</button>
        </div>
      ))}
    </Sheet>
  );
}

/* ================= طلب لتاجر (واتساب) ================= */
type MerchantRow = MerchantProfile & { profile?: Profile };
function CreateOrderSheet({ s, can, onClose, onDone }: { s: Settings; can: Can; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const merchants = useLive(async () => {
    const [m, p] = await Promise.all([supabase.from('merchant_profiles').select('*'), supabase.from('profiles').select('*').eq('role', 'merchant')]);
    const byId = new Map(((p.data ?? []) as Profile[]).map((x) => [x.id, x]));
    return ((m.data ?? []) as MerchantProfile[]).map((x) => ({ ...x, profile: byId.get(x.id) })) as MerchantRow[];
  }, []);
  const [mid, setMid] = useState('');
  const m = merchants.data?.find((x) => x.id === mid);
  const [pickup, setPickup] = useState<Point | null>(null);
  const [dropoff, setDropoff] = useState<Point | null>(null);
  const [f, setF] = useState({ name: '', phone: '', contents: '', notes: '', declared: '', when: '', ref: '' });
  const [size, setSize] = useState<ParcelSize>('small');
  const [paid, setPaid] = useState(false);
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState<{ no: string; price: number; url: string } | null>(null);
  useEffect(() => { setPickup(m?.store_lat ? { lat: m.store_lat, lng: m.store_lng!, label: m.store_label || m.store_name || '' } : null); }, [m?.id]); // eslint-disable-line react-hooks/exhaustive-deps
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement>) => setF({ ...f, [k]: e.target.value });
  const ok = !!m && !!pickup && !!dropoff && f.name.trim().length > 1 && /^01[0-9]{9}$/.test(f.phone) && f.contents.trim().length > 1 && !!f.when;
  const submit = async () => {
    if (!m || !pickup || !dropoff) return;
    setBusy(true);
    try {
      const input: NewOrderInput = { pickup, dropoff, recipientName: f.name, recipientPhone: f.phone, size, contents: f.contents, notes: f.notes,
        pickupAt: new Date(f.when), paymentRef: f.ref, declaredValue: +f.declared || 0 };
      const r = await api.adminCreateOrder(m.id, input, paid);
      toast(t('n.created', { no: r.order_no }));
      setDone({ no: r.order_no, price: r.price, url: `${window.location.origin}/t/${r.tracking_token}` });
    } catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  if (done && m) {
    return (
      <Sheet onClose={onDone} title={t('co.doneT', { no: done.no })}>
        <p>{t('co.doneBody', { price: egp(done.price) })}</p>
        {m.profile?.phone && <a className="btn primary" target="_blank" rel="noreferrer"
          href={waLink(m.profile.phone, t(paid ? 'co.waMerchantPaid' : 'co.waMerchant', { no: done.no, price: egp(done.price), pay: s.instapay_handle, url: done.url }))}>{t('co.waM')}</a>}
        <a className="btn ghost" target="_blank" rel="noreferrer"
          href={waLink(f.phone, t('d.waMsg', { name: f.name, sender: m.store_name || '', url: done.url }))}>{t('co.waR')}</a>
        <button className="btn ghost" onClick={onDone}>{t('c.close')}</button>
      </Sheet>
    );
  }
  return (
    <Sheet onClose={onClose} title={t('co.title')}>
      <p className="hint">{t('co.help')}</p>
      <Field label={t('co.merchant')}>
        <select value={mid} onChange={(e) => setMid(e.target.value)}>
          <option value="">{t('su.choose')}</option>
          {(merchants.data ?? []).map((x) => <option key={x.id} value={x.id}>{x.store_name || x.profile?.full_name} • {x.profile?.phone}</option>)}
        </select>
      </Field>
      {m && (
        <>
          <p className="field-l">{t('n.from')}</p>
          <MapPicker value={pickup} onChange={setPickup} kind="start" height={180} />
          <p className="field-l">{t('n.to')}</p>
          <MapPicker value={dropoff} onChange={setDropoff} kind="end" height={180} />
          <div className="grid2c">
            <Field label={t('n.rcvName')}><input value={f.name} onChange={set('name')} /></Field>
            <Field label={t('n.rcvPhone')}><input dir="ltr" inputMode="tel" value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value.replace(/\D/g, '').slice(0, 11) })} /></Field>
          </div>
          <Field label={t('n.size')}><Chips<ParcelSize> value={size} onChange={setSize} options={(['small', 'medium', 'large'] as ParcelSize[]).map((v) => ({ v, t: sizeLabel(v) }))} /></Field>
          <Field label={t('n.contents')}><input value={f.contents} onChange={set('contents')} /></Field>
          <Field label={t('n.notes')}><input value={f.notes} onChange={set('notes')} /></Field>
          <Field label={t('n.declaredShort')}><input type="number" value={f.declared} onChange={set('declared')} /></Field>
          <Field label={t('n.exact')}><input type="datetime-local" value={f.when} onChange={set('when')} /></Field>
          <Field label={t('n.ref')}><input dir="ltr" value={f.ref} onChange={set('ref')} /></Field>
          {(can('payments.confirm') || can('*')) && <label className="check"><input type="checkbox" checked={paid} onChange={(e) => setPaid(e.target.checked)} />{t('co.paid')}</label>}
          <button className="btn primary" disabled={!ok || busy} onClick={submit}>{busy ? '...' : t('co.submit')}</button>
        </>
      )}
    </Sheet>
  );
}

/* ================= خريطة الطلبات قصاد طرق الطلبة ================= */
function MapPage() {
  const [days, setDays] = useState(7);
  const [show, setShow] = useState({ routes: true, orders: true, heroes: true, gapsOnly: false });
  const d = useLive(() => api.mapData(days), [days], { every: 20000, tables: ['orders'] }); // live spots refresh with the 20s poll (order_tracks changes every few seconds)
  const stats = useMemo(() => {
    const o = d.data?.orders ?? [];
    const tones = o.map(orderTone);
    const gaps = o.filter((x) => orderTone(x) === 'gap');
    // where the demand is that no student route covers yet (for marketing: recruit students there)
    const areas = new Map<string, number>();
    o.filter((x) => x.fit_all === 0 && !['cancelled'].includes(x.status)).forEach((x) => {
      const k = (x.pickup_label || '').split('،')[0].trim() || '—';
      areas.set(k, (areas.get(k) ?? 0) + 1);
    });
    return {
      open: tones.filter((x) => ['gap', 'thin', 'ok'].includes(x)).length, gap: tones.filter((x) => x === 'gap').length,
      thin: tones.filter((x) => x === 'thin').length, moving: tones.filter((x) => x === 'moving').length,
      online: (d.data?.students ?? []).filter((s) => s.online).length, students: d.data?.students.length ?? 0,
      gaps, areas: [...areas.entries()].sort((a, b) => b[1] - a[1]).slice(0, 8),
    };
  }, [d.data]);
  const tog = (k: keyof typeof show) => setShow({ ...show, [k]: !show[k] });
  return (
    <div className="dash">
      <section className="panel">
        <div className="row between wrap"><div><h2>{t('mp.a.title')}</h2><p className="ps">{t('mp.a.help')}</p></div>
          <div className="seg">{[1, 7, 30].map((n) => <button key={n} aria-pressed={days === n} onClick={() => setDays(n)}>{t('mp.a.days', { n })}</button>)}</div></div>
        <div className="row wrap gap map-toggles">
          {(['routes', 'orders', 'heroes', 'gapsOnly'] as const).map((k) => (
            <label key={k} className="check inline"><input type="checkbox" checked={show[k]} onChange={() => tog(k)} />{t(`mp.a.t.${k}` as Key)}</label>
          ))}
        </div>
        {d.error && <p className="hint bad">{d.error}</p>}
        {!d.data ? <Spinner /> : <AdminMap data={d.data} show={show} />}
        <div className="legend map-legend">
          <span><i style={{ background: '#C23B3B' }} />{t('mp.a.l.gap')}</span>
          <span><i style={{ background: '#E08A00' }} />{t('mp.a.l.thin')}</span>
          <span><i style={{ background: '#1F7A52' }} />{t('mp.a.l.ok')}</span>
          <span><i style={{ background: '#39458A' }} />{t('mp.a.l.moving')}</span>
          <span><i style={{ background: '#1C7293' }} />{t('mp.a.l.route')}</span>
          <span><i style={{ background: '#8B91AB' }} />{t('mp.a.l.routeOff')}</span>
        </div>
      </section>
      <div className="kpis">
        <div className="kpi"><small>{t('mp.a.k.open')}</small><b className="num">{stats.open}</b><span className="tgt">{t('mp.a.k.moving', { n: stats.moving })}</span></div>
        <div className="kpi"><small>{t('mp.a.k.gap')}</small><b className={`num ${stats.gap ? 'bad' : 'ok'}`}>{stats.gap}</b><span className="tgt">{t('mp.a.k.gapH')}</span></div>
        <div className="kpi"><small>{t('mp.a.k.thin')}</small><b className={`num ${stats.thin ? 'warn' : ''}`}>{stats.thin}</b><span className="tgt">{t('mp.a.k.thinH')}</span></div>
        <div className="kpi"><small>{t('mp.a.k.students')}</small><b className="num">{stats.online}/{stats.students}</b><span className="tgt">{t('mp.a.k.studentsH')}</span></div>
      </div>
      <div className="grid2">
        <section className="panel"><h2>{t('mp.a.gapsT')}</h2><p className="ps">{t('mp.a.gapsS')}</p>
          {!stats.gaps.length ? <p className="hint">{t('mp.a.noGaps')}</p> : stats.gaps.map((o) => (
            <div className="kv" key={o.id}><span><b className="num">{o.no}</b> {o.pickup_label} {t('c.arrow')} {o.dropoff_label}</span><span className="hint">{when(o.pickup_at)}</span></div>
          ))}
        </section>
        <section className="panel"><h2>{t('mp.a.areasT')}</h2><p className="ps">{t('mp.a.areasS')}</p>
          {!stats.areas.length ? <p className="hint">{t('mp.a.noGaps')}</p> : stats.areas.map(([k, n]) => (
            <div className="kv" key={k}><span>{k}</span><b className="num">{n}</b></div>
          ))}
        </section>
      </div>
    </div>
  );
}

/* ================= مركز المشاكل ================= */
function IssuesPage({ can, byId, orders }: { can: Can; byId?: Map<string, Profile>; orders?: Order[] }) {
  const toast = useToast();
  const [f, setF] = useState<'active' | IssueStatus | 'all'>('active');
  const d = useLive(async () => {
    const [iss, fund, s] = await Promise.all([
      supabase.from('issues').select('*').order('created_at', { ascending: false }).limit(300),
      can('payouts') || can('orders.view') ? supabase.from('fund_ledger').select('amount') : Promise.resolve({ data: [] as { amount: number }[] }),
      api.settings(),
    ]);
    if (iss.error) throw new Error(humanError(iss.error));
    return { issues: iss.data as Issue[], fund: ((fund.data ?? []) as { amount: number }[]).reduce((a, r) => a + r.amount, 0), s };
  }, [], { every: 30000, tables: ['issues'] });
  if (d.error) return <p className="hint bad">{d.error}</p>;
  if (!d.data) return <Spinner />;
  const { issues, fund, s } = d.data;
  const rows = issues.filter((i) => f === 'all' || (f === 'active' ? ['open', 'in_progress'].includes(i.status) : i.status === f));
  const order = (id: string) => orders?.find((o) => o.id === id);
  const run = async (fn: () => Promise<unknown>, ok: string) => { try { await fn(); toast(ok); d.reload(); } catch (e) { toast((e as Error).message, 'bad'); } };
  const resolve = (i: Issue, status: IssueStatus) => {
    const r = window.prompt(t(status === 'rejected' ? 'is.a.rejectQ' : 'is.a.resolveQ'), i.resolution ?? '');
    if (r === null) return;
    run(() => api.updateIssue(i.id, status, r), t('is.a.saved'));
  };
  const compensate = (i: Issue) => {
    const o = order(i.order_id);
    const cap = Math.min(s.fund_max_cover, o && o.declared_value > 0 ? o.declared_value : s.fund_undeclared_cover);
    const v = window.prompt(t('is.a.compQ', { cap: egp(cap), fund: egp(fund) }), String(Math.min(cap, fund)));
    if (v === null) return;
    run(() => api.compensateIssue(i.id, Math.round(+v), t('is.a.compNote')), t('is.a.compOk'));
  };
  const count = (st: string) => issues.filter((i) => (st === 'active' ? ['open', 'in_progress'].includes(i.status) : i.status === st)).length;
  return (
    <div className="dash">
    <section className="panel">
      <div className="row between wrap"><div><h2>{t('is.a.title')}</h2><p className="ps">{t('is.a.help')} <b className="num">{t('is.a.fund', { n: egp(fund) })}</b></p></div>
        <div className="seg">{([['active', 'is.a.f.active'], ['resolved', 'is.st.resolved'], ['rejected', 'is.st.rejected'], ['all', 'o.f.all']] as const).map(([v, k]) =>
          <button key={v} aria-pressed={f === v} onClick={() => setF(v)}>{t(k)}{v !== 'all' ? ` (${count(v)})` : ''}</button>)}</div></div>
      {!rows.length ? <p className="hint">{t('is.a.none')}</p> : rows.map((i) => {
        const o = order(i.order_id);
        const late = ['open', 'in_progress'].includes(i.status) && new Date(i.due_at).getTime() < Date.now();
        return (
          <div className={`qitem issue ${late ? 'late' : ''}`} key={i.id}>
            <div className="grow">
              <b>{t(`is.cat.${i.category}` as Key)}</b> <span className={`pill tone-${i.status === 'resolved' ? 'done' : i.status === 'rejected' ? 'off' : i.status === 'in_progress' ? 'info' : 'wait'}`}>{t(`is.st.${i.status}` as Key)}</span>
              {late && <span className="pill tone-bad">{t('is.a.late')}</span>}
              <div className="hint"><span className="num">{o?.order_no ?? '—'}</span> • {t(`is.by.${i.opener}` as Key)} • {when(i.created_at)} • {t('is.a.due', { t: when(i.due_at) })}
                {i.assignee ? ` • ${t('is.a.owner', { n: byId?.get(i.assignee)?.full_name ?? '—' })}` : ''}</div>
              {i.note && <p className="issue-note">{i.note}</p>}
              {i.resolution && <p className="hint">{t('is.reply', { r: i.resolution })}</p>}
              {i.compensation > 0 && <p className="hint ok">{t('is.a.paid', { n: egp(i.compensation) })}</p>}
            </div>
            {['open', 'in_progress'].includes(i.status) && (
              <div className="row gap wrap">
                {i.status === 'open' && <button className="btn small ghost" onClick={() => run(() => api.updateIssue(i.id, 'in_progress', undefined, true), t('is.a.saved'))}>{t('is.a.take')}</button>}
                <button className="btn small primary" onClick={() => resolve(i, 'resolved')}>{t('is.a.resolve')}</button>
                <button className="btn small ghost" onClick={() => resolve(i, 'rejected')}>{t('is.a.reject')}</button>
                {(can('payouts') || can('*')) && i.compensation === 0 && <button className="btn small sun" onClick={() => compensate(i)}>{t('is.a.comp')}</button>}
              </div>
            )}
          </div>
        );
      })}
    </section>
    <LowRatings can={can} />
    </div>
  );
}
