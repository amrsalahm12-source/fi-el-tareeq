import { useEffect, useMemo, useState } from 'react';
import { api, signedUrl } from '../../lib/api';
import { useLive } from '../../lib/hooks';
import { egp, eventText, km, sizeLabel, statusLabel, time, waLink, when } from '../../lib/format';
import { ALEX_AREAS, areaLabel } from '../../lib/areas';
import { downloadCsv } from '../../lib/csv';
import { getLang, t, type Key } from '../../i18n';
import { payoutTarget } from '../../lib/types';
import type { AdminReview, Activity, ActorRole, NamedEvent, Order, OrderDetail, Person, PersonRole } from '../../lib/types';
import { Sheet, Spinner, StatusPill, Stars, useToast } from '../../components/ui';
import { useAuth } from '../../lib/auth';
import { tagLabel } from '../../components/Rating';

type Can = (p: string) => boolean;
const today = () => new Date().toISOString().slice(0, 10);
const ago = (iso: string | null | undefined) => {
  if (!iso) return t('pp.never');
  const m = Math.round((Date.now() - new Date(iso).getTime()) / 60000);
  if (m < 2) return t('pp.now');
  if (m < 60) return t('pp.minAgo', { n: m });
  if (m < 60 * 24) return t('pp.hAgo', { n: Math.round(m / 60) });
  return t('pp.dAgo', { n: Math.round(m / 1440) });
};
const roleLabel = (r: ActorRole | string) => { const k = `ar.${r}` as Key; const v = t(k); return v === k ? r : v; };
const actionLabel = (a: string) => { const k = `pp.act.${a}` as Key; const v = t(k); return v === k ? a : v; };

/* ---------- column names for the Excel files (both languages) ---------- */
const COLS: Record<string, [string, string]> = {
  id: ['الكود', 'ID'], role: ['النوع', 'Role'], full_name: ['الاسم', 'Name'], phone: ['الموبايل', 'Phone'], email: ['الإيميل', 'Email'],
  created_at: ['تاريخ التسجيل', 'Signed up'], last_seen_at: ['آخر ظهور', 'Last seen'], blocked: ['محظور', 'Blocked'],
  blocked_reason: ['سبب الحظر', 'Block reason'], blocked_at: ['تاريخ الحظر', 'Blocked at'], blocked_by_name: ['حظره', 'Blocked by'],
  active_days_30: ['أيام نشاط (30 يوم)', 'Active days (30d)'], minutes_30: ['دقايق في التطبيق (30 يوم)', 'Minutes in app (30d)'],
  opens_30: ['مرات الفتح (30 يوم)', 'Opens (30d)'], issues: ['مشاكل فتحها', 'Issues opened'],
  university: ['الجامعة', 'University'], faculty: ['الكلية', 'Faculty'], study_year: ['السنة', 'Year'], verification: ['التوثيق', 'Verification'],
  rejection_reason: ['سبب الرفض', 'Rejection reason'], is_online: ['أونلاين', 'Online'], match_mode: ['طريقة الشغل الحالية', 'Current mode'],
  route_a: ['الطريق من', 'Route from'], route_b: ['الطريق إلى', 'Route to'], radius_km: ['النطاق (كم)', 'Range (km)'],
  home_area: ['المنطقة', 'Area'], work_pref: ['يحب يشتغل', 'Prefers'], free_times: ['الأوقات الفاضية', 'Free times'],
  pains: ['اللي بيضايقه', 'Pain points'], needs: ['اللي محتاجه', 'Needs'], survey_at: ['ملا الاستمارة', 'Survey at'], pilot: ['في العينة', 'In pilot'],
  payout_method: ['يقبض على', 'Paid via'], archived: ['مؤرشف', 'Archived'],
  deliveries: ['التوصيلات', 'Deliveries'], rating: ['التقييم', 'Rating'], payout_handle: ['حساب InstaPay', 'InstaPay account'], payout_wallet: ['رقم المحفظة', 'Wallet number'],
  balance: ['الرصيد', 'Balance'], earned_total: ['إجمالي المكسب', 'Total earned'], bonus_total: ['البونص', 'Bonus'],
  ref_code: ['كود الدعوة', 'Referral code'], referred_by: ['دعاه', 'Referred by'], invited: ['دعا', 'Invited'], releases_30: ['رجّع طلبات (30 يوم)', 'Released (30d)'],
  store_name: ['اسم المحل', 'Store'], store_label: ['عنوان المحل', 'Store address'], store_lat: ['خط العرض', 'Lat'], store_lng: ['خط الطول', 'Lng'],
  orders_total: ['الطلبات', 'Orders'], orders_delivered: ['اتسلّمت', 'Delivered'], orders_cancelled: ['اتلغت/انتهت', 'Cancelled/expired'],
  spend_total: ['صرف على التوصيل', 'Spent on delivery'], last_order_at: ['آخر طلب', 'Last order'], saved_recipients: ['عملاء محفوظين', 'Saved recipients'],
  // orders file
  order_no: ['رقم الطلب', 'Order no'], status: ['الحالة', 'Status'], pickup_at: ['ميعاد الاستلام', 'Pickup time'], accepted_at: ['اتقبل', 'Accepted'],
  picked_up_at: ['اتستلم', 'Picked up'], delivered_at: ['اتسلّم', 'Delivered at'], sender_role: ['نوع المرسل', 'Sender type'], sender: ['المرسل', 'Sender'],
  sender_phone: ['موبايل المرسل', 'Sender phone'], sender_email: ['إيميل المرسل', 'Sender email'], via_whatsapp_by: ['دخّله من واتساب', 'Entered from WhatsApp by'],
  pickup: ['من', 'From'], dropoff: ['إلى', 'To'], recipient: ['المستلم', 'Recipient'], recipient_phone: ['موبايل المستلم', 'Recipient phone'],
  contents: ['المحتوى', 'Contents'], size: ['الحجم', 'Size'], declared_value: ['قيمة الطرد', 'Declared value'], distance_km: ['المسافة (كم)', 'Distance (km)'],
  price: ['السعر', 'Price'], surcharge: ['زيادة الجو', 'Weather surcharge'], commission: ['العمولة', 'Commission'], student_net: ['صافي الطالب', 'Student net'],
  payment_status: ['حالة الدفع', 'Payment status'], payment_ref: ['رقم التحويل', 'Payment ref'], payment_confirmed_by: ['أكّد الدفع', 'Payment confirmed by'],
  student: ['بطل الطريق', 'Hero'], student_phone: ['موبايل البطل', 'Hero phone'], student_faculty: ['كلية البطل', 'Hero faculty'],
  rating_sender: ['تقييم المرسل', 'Sender rating'], rating_recipient: ['تقييم المستلم', 'Recipient rating'], cancel_reason: ['سبب الإلغاء', 'Cancel reason'],
};
const headers = () => Object.fromEntries(Object.entries(COLS).map(([k, v]) => [k, v[getLang() === 'ar' ? 0 : 1]]));
const DROP = ['avatar_path', 'id_doc_path', 'selfie_path', 'card_path'];

/* ================= الحسابات (طلبة، تجار، عملاء) ================= */
type Filter = 'all' | 'active7' | 'inactive' | 'blocked' | 'pending' | 'approved' | 'pilot' | 'survey' | 'noSurvey' | 'archived';
export function PeoplePage({ can }: { can: Can }) {
  const toast = useToast();
  const [role, setRole] = useState<PersonRole>('student');
  const [q, setQ] = useState('');
  const [f, setF] = useState<Filter>('all');
  const [area, setArea] = useState('');
  const [open, setOpen] = useState<Person | null>(null);
  const [adding, setAdding] = useState(false);
  const [busy, setBusy] = useState(false);
  const d = useLive(() => api.people(role), [role], { every: 60000, tables: ['profiles', 'student_profiles'] });
  const lang = getLang();

  const rows = useMemo(() => {
    const list = d.data ?? [];
    const s = q.trim().toLowerCase();
    const week = Date.now() - 7 * 864e5;
    return list.filter((p) => {
      if (s && !`${p.full_name} ${p.phone ?? ''} ${p.email ?? ''} ${p.store_name ?? ''} ${p.home_area ?? ''} ${p.faculty ?? ''}`.toLowerCase().includes(s)) return false;
      if (area && p.home_area !== area) return false;
      const seen = p.last_seen_at ? new Date(p.last_seen_at).getTime() : 0;
      switch (f) {
        case 'active7': return seen >= week;
        case 'inactive': return seen < week;
        case 'blocked': return p.blocked;
        case 'pending': return p.verification === 'pending';
        case 'approved': return p.verification === 'approved';
        case 'pilot': return !!p.pilot;
        case 'survey': return !!p.survey_at;
        case 'noSurvey': return !p.survey_at;
        case 'archived': return !!p.archived;
        default: return true;
      }
    });
  }, [d.data, q, f, area]);

  const exportAll = async () => {
    setBusy(true);
    try {
      const all = await api.people(role, true);
      const clean = all.map((p) => Object.fromEntries(Object.entries(p).filter(([k]) => !DROP.includes(k))));
      downloadCsv(`fi-el-tareeq-${role}s-${today()}.csv`, clean, headers());
      toast(t('pp.exported', { n: all.length }));
    } catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  const exportShown = () => {
    downloadCsv(`fi-el-tareeq-${role}s-filtered-${today()}.csv`, rows.map((p) => Object.fromEntries(Object.entries(p).filter(([k]) => !DROP.includes(k)))), headers());
  };
  const pilotAll = async () => {
    const add = rows.filter((p) => !p.pilot && !p.blocked);
    if (!add.length || !window.confirm(t('pp.pilotAllQ', { n: add.length }))) return;
    setBusy(true);
    try { for (const p of add) await api.setPilot(p.id, true); toast(t('pp.pilotAllOk', { n: add.length })); d.reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };

  const filters: Filter[] = role === 'student'
    ? ['all', 'active7', 'inactive', 'pending', 'approved', 'pilot', 'survey', 'noSurvey', 'blocked', 'archived']
    : ['all', 'active7', 'inactive', 'blocked', 'archived'];
  const count = (x: Filter) => (x === 'all' ? d.data?.length ?? 0 : null);
  const isStudent = role === 'student';

  return (
    <div className="dash">
      <section className="panel">
        <div className="row between wrap">
          <div><h2>{t('pp.title')}</h2><p className="ps">{t('pp.help')}</p></div>
          <div className="seg">{(['student', 'merchant', 'customer'] as PersonRole[]).map((r) => (
            <button key={r} aria-pressed={role === r} onClick={() => { setRole(r); setF('all'); setArea(''); }}>{t(`pp.r.${r}` as Key)}</button>
          ))}</div>
        </div>
        <div className="toolbar">
          <input className="inline-input" value={q} onChange={(e) => setQ(e.target.value)} placeholder={t(isStudent ? 'pp.searchS' : 'pp.search')} />
          {isStudent && (
            <select className="inline-input" value={area} onChange={(e) => setArea(e.target.value)} aria-label={t('sv.area')}>
              <option value="">{t('pp.allAreas')}</option>
              {ALEX_AREAS.map((a) => <option key={a.ar} value={a.ar}>{lang === 'ar' ? a.ar : a.en}</option>)}
            </select>
          )}
          {can('people.manage') && <button className="btn small sun" onClick={() => setAdding(true)}>+ {t('ac.new')}</button>}
          {can('people.export') && <button className="btn small primary" disabled={busy} onClick={exportAll}>⬇ {t('pp.export')}</button>}
          {can('people.export') && rows.length !== (d.data?.length ?? 0) && <button className="btn small ghost" onClick={exportShown}>⬇ {t('pp.exportShown', { n: rows.length })}</button>}
          {isStudent && (can('verify') || can('people.block')) && (f !== 'all' || area || q) && <button className="btn small sun" disabled={busy} onClick={pilotAll}>{t('pp.pilotAll')}</button>}
        </div>
        <div className="chips filters">{filters.map((x) => (
          <button type="button" key={x} className="chip" aria-pressed={f === x} onClick={() => setF(x)}>{t(`pp.f.${x}` as Key)}{count(x) !== null ? ` (${count(x)})` : ''}</button>
        ))}</div>
        {d.error ? <p className="hint bad">{d.error}</p> : !d.data ? <Spinner /> : !rows.length ? <p className="hint">{t('pp.none')}</p> : (
          <div className="tbl"><table className="people">
            <thead><tr>
              <th>{t('pp.h.name')}</th><th>{t('pp.h.contact')}</th>
              {isStudent ? <><th>{t('pp.h.study')}</th><th>{t('pp.h.area')}</th><th>{t('pp.h.work')}</th></>
                : <><th>{role === 'merchant' ? t('pp.h.store') : t('pp.h.joined')}</th><th>{t('pp.h.orders')}</th><th>{t('pp.h.spend')}</th></>}
              <th>{t('pp.h.seen')}</th><th>{t('pp.h.activity')}</th><th>{t('pp.h.status')}</th>
            </tr></thead>
            <tbody>{rows.map((p) => (
              <tr key={p.id} className={`clickable ${p.blocked ? 'is-blocked' : ''}`} onClick={() => setOpen(p)}>
                <td><b>{p.full_name}</b><div className="hint">{t('pp.since', { d: when(p.created_at) })}</div></td>
                <td><span dir="ltr" className="num">{p.phone || '—'}</span><div className="hint" dir="ltr">{p.email}</div></td>
                {isStudent ? (
                  <>
                    <td>{p.faculty || '—'}<div className="hint">{p.study_year} • {p.university}</div></td>
                    <td>{areaLabel(p.home_area, lang) || '—'}</td>
                    <td className="num">{t('pp.deliv', { n: p.deliveries ?? 0 })}<div className="hint">★ {Number(p.rating ?? 0).toFixed(1)} • {egp(p.balance ?? 0)}</div></td>
                  </>
                ) : (
                  <>
                    <td>{role === 'merchant' ? <>{p.store_name || '—'}<div className="hint">{p.store_label}</div></> : when(p.created_at)}</td>
                    <td className="num">{p.orders_total ?? 0}<div className="hint">{t('pp.delivered', { n: p.orders_delivered ?? 0 })}</div></td>
                    <td className="num">{egp(p.spend_total ?? 0)}<div className="hint">{p.last_order_at ? t('pp.lastOrder', { d: ago(p.last_order_at) }) : '—'}</div></td>
                  </>
                )}
                <td className="nowrap">{ago(p.last_seen_at)}</td>
                <td className="num nowrap">{t('pp.days', { n: p.active_days_30 })}<div className="hint">{t('pp.mins', { n: p.minutes_30 })}</div></td>
                <td className="pills">
                  {p.archived ? <span className="pill tone-off">{t('ac.archived')}</span> : p.blocked && <span className="pill tone-bad">{t('pp.blocked')}</span>}
                  {isStudent && <span className={`pill tone-${p.verification === 'approved' ? 'done' : p.verification === 'rejected' ? 'off' : 'wait'}`}>{t(`v.${p.verification}` as Key)}</span>}
                  {p.pilot && <span className="pill tone-info">{t('pp.pilot')}</span>}
                  {isStudent && p.is_online && <span className="pill tone-move">{t('mp.a.online')}</span>}
                </td>
              </tr>
            ))}</tbody>
          </table></div>
        )}
        <p className="hint">{t('pp.showing', { n: rows.length, all: d.data?.length ?? 0 })}</p>
      </section>
      {adding && <NewAccountSheet role={role} onClose={() => setAdding(false)} onDone={() => d.reload()} />}
      {open && <PersonSheet p={open} can={can} onClose={() => setOpen(null)} onChange={() => { d.reload(); }} />}
    </div>
  );
}

/** Everything about one account + block / pilot + what the team did to it. */
function PersonSheet({ p: first, can, onClose, onChange }: { p: Person; can: Can; onClose: () => void; onChange: () => void }) {
  const toast = useToast();
  const [p, setP] = useState(first);
  const [reason, setReason] = useState('');
  const [asking, setAsking] = useState(false);
  const [busy, setBusy] = useState(false);
  const log = useLive(() => api.personLog(p.id), [p.id, p.blocked, p.pilot]);
  const [pw, setPw] = useState<string | null>(null);
  const lang = getLang();
  const isStudent = p.role === 'student';

  const resetPw = async () => {
    if (!window.confirm(t('ac.resetQ', { name: p.full_name }))) return;
    setBusy(true);
    try { setPw(await api.resetPassword(p.id)); log.reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  const remove = async () => {
    const why = window.prompt(t('ac.removeQ', { name: p.full_name }), '');
    if (why === null) return;
    setBusy(true);
    try {
      const r = await api.removeUser(p.id, why);
      toast(r === 'deleted' ? t('ac.deleted') : t('ac.archivedOk'));
      onChange(); onClose();
    } catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  const block = async (on: boolean) => {
    if (on && !reason.trim()) return toast(t('e.REASON_REQUIRED'), 'bad');
    setBusy(true);
    try {
      await api.setBlocked(p.id, on, on ? reason.trim() : undefined);
      toast(on ? t('pp.blockedOk') : t('pp.unblockedOk'));
      setP({ ...p, blocked: on, blocked_reason: on ? reason.trim() : null, blocked_at: on ? new Date().toISOString() : null });
      setAsking(false); setReason(''); onChange();
    } catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  const pilot = async () => {
    setBusy(true);
    try { await api.setPilot(p.id, !p.pilot); setP({ ...p, pilot: !p.pilot }); toast(t('pp.saved')); onChange(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  const kv = (label: string, v: React.ReactNode) => (v === null || v === undefined || v === '' ? null : <div><span>{label}</span><b>{v}</b></div>);

  return (
    <Sheet wide onClose={onClose} title={p.full_name}>
      <div className="row wrap gap person-top">
        <span className="pill tone-info">{t(`pp.r1.${p.role}` as Key)}</span>
        {p.blocked && <span className="pill tone-bad">{t('pp.blocked')}</span>}
        {p.pilot && <span className="pill tone-info">{t('pp.pilot')}</span>}
        {p.phone && <a className="btn small ghost" href={`tel:${p.phone}`}>📞 <span dir="ltr">{p.phone}</span></a>}
        {p.phone && <a className="btn small ghost" target="_blank" rel="noreferrer" href={waLink(p.phone, t('pp.waHi', { name: p.full_name.split(' ')[0] }))}>{t('pp.wa')}</a>}
      </div>
      {p.blocked && <div className="card banner-warn"><b>{t('pp.blockedSince', { d: p.blocked_at ? when(p.blocked_at) : '—', by: p.blocked_by_name ?? '—' })}</b><p>{p.blocked_reason}</p></div>}

      <div className="grid2c person-grid">
        <div className="card kvs">
          <b className="kvs-h">{t('pp.s.account')}</b>
          {kv(t('pp.h.email'), <span dir="ltr">{p.email}</span>)}
          {kv(t('pp.h.joined'), when(p.created_at))}
          {kv(t('pp.h.seen'), ago(p.last_seen_at))}
          {kv(t('pp.h.activity'), `${t('pp.days', { n: p.active_days_30 })} • ${t('pp.mins', { n: p.minutes_30 })} • ${t('pp.opens', { n: p.opens_30 })}`)}
          {kv(t('pp.h.issues'), p.issues)}
          {p.role === 'merchant' && kv(t('pp.h.store'), `${p.store_name ?? '—'}${p.store_label ? ` • ${p.store_label}` : ''}`)}
          {!isStudent && kv(t('pp.h.orders'), `${p.orders_total ?? 0} • ${t('pp.delivered', { n: p.orders_delivered ?? 0 })} • ${t('pp.cancelled', { n: p.orders_cancelled ?? 0 })}`)}
          {!isStudent && kv(t('pp.h.spend'), egp(p.spend_total ?? 0))}
          {!isStudent && kv(t('pp.h.lastOrder'), p.last_order_at ? when(p.last_order_at) : '—')}
          {!isStudent && kv(t('pp.h.saved'), p.saved_recipients)}
        </div>
        {isStudent && (
          <div className="card kvs">
            <b className="kvs-h">{t('pp.s.student')}</b>
            {kv(t('pp.h.study'), [p.university, p.faculty, p.study_year].filter(Boolean).join(' • '))}
            {kv(t('pp.h.verify'), t(`v.${p.verification}` as Key))}
            {kv(t('pp.h.reject'), p.rejection_reason)}
            {kv(t('pp.h.mode'), p.match_mode === 'nearby' ? t('s.p.modeNear') : t('s.p.modeRoute'))}
            {kv(t('pp.h.route'), p.route_a ? `${p.route_a} ${t('c.arrow')} ${p.route_b}` : null)}
            {kv(t('pp.h.range'), p.radius_km ? km(p.radius_km) : null)}
            {kv(t('pp.h.work'), `${t('pp.deliv', { n: p.deliveries ?? 0 })} • ★ ${Number(p.rating ?? 0).toFixed(1)} • ${t('pp.released', { n: p.releases_30 ?? 0 })}`)}
            {kv(t('pp.h.money'), `${t('pp.bal', { n: egp(p.balance ?? 0) })} • ${t('pp.earned', { n: egp(p.earned_total ?? 0) })} • ${t('pp.bonus', { n: egp(p.bonus_total ?? 0) })}`)}
            {kv(t('pp.h.payout'), (() => { const d = payoutTarget(p); if (!d) return null; const o = d.m === 'wallet' ? p.payout_handle : p.payout_wallet;
              return <>{d.m === 'wallet' ? t('pm.wallet') : 'InstaPay'}: <span dir="ltr">{d.v}</span>{o && <small className="hint"> • {t('pm.also', { m: d.m === 'wallet' ? 'InstaPay' : t('pm.wallet'), v: o })}</small>}</>; })())}
            {kv(t('pp.h.ref'), `${p.ref_code ?? '—'}${p.referred_by ? ` • ${t('pp.refBy', { n: p.referred_by })}` : ''} • ${t('pp.invited', { n: p.invited ?? 0 })}`)}
          </div>
        )}
      </div>

      {isStudent && (
        <div className="card kvs survey">
          <b className="kvs-h">{t('pp.s.survey')} {p.survey_at ? <small className="hint">{when(p.survey_at)}</small> : <small className="hint bad">{t('pp.noSurvey')}</small>}</b>
          {kv(t('sv.area'), areaLabel(p.home_area, lang))}
          {kv(t('sv.times'), (p.free_times ?? []).map((k) => t(`sv.t.${k}` as Key)).join('، '))}
          {kv(t('sv.pref'), p.work_pref ? t(`sv.p.${p.work_pref}` as Key) : null)}
          {kv(t('sv.pains'), p.pains)}
          {kv(t('sv.needs'), p.needs)}
        </div>
      )}
      {isStudent && <DocThumbs p={p} />}

      <div className="row wrap gap person-actions">
        {isStudent && (can('verify') || can('people.block')) && (
          <button className={`btn small ${p.pilot ? 'ghost' : 'sun'}`} disabled={busy} onClick={pilot}>{p.pilot ? t('pp.pilotOut') : t('pp.pilotIn')}</button>
        )}
        {can('people.block') && !p.archived && (p.blocked
          ? <button className="btn small primary" disabled={busy} onClick={() => block(false)}>{t('pp.unblock')}</button>
          : !asking && <button className="btn small ghost danger" disabled={busy} onClick={() => setAsking(true)}>{t('pp.block')}</button>)}
        {(can('people.block') || can('people.manage')) && !p.archived && <button className="btn small ghost" disabled={busy} onClick={resetPw}>🔑 {t('ac.reset')}</button>}
        {can('people.manage') && !p.archived && <button className="btn small ghost danger" disabled={busy} onClick={remove}>🗑 {t('ac.remove')}</button>}
      </div>
      {pw && <TempPasswordSheet name={p.full_name} phone={p.phone} email={p.email ?? ''} pw={pw} onClose={() => setPw(null)} />}
      {isStudent && <PersonReviews id={p.id} can={can} />}
      {asking && !p.blocked && (
        <div className="card banner-warn">
          <b>{t('pp.blockQ', { name: p.full_name })}</b>
          <p className="hint">{t('pp.blockHelp')}</p>
          <label className="field"><span className="field-l">{t('pp.reason')}</span><input value={reason} onChange={(e) => setReason(e.target.value)} placeholder={t('pp.reasonPh')} autoFocus /></label>
          <div className="row gap"><button className="btn small primary danger-bg" disabled={busy || !reason.trim()} onClick={() => block(true)}>{t('pp.blockConfirm')}</button>
            <button className="btn small ghost" onClick={() => setAsking(false)}>{t('c.cancel')}</button></div>
        </div>
      )}

      <div className="sect"><h2>{t('pp.log')}</h2></div>
      {!log.data ? <Spinner /> : !log.data.length ? <p className="hint">{t('pp.logNone')}</p> : (
        <div className="feed">{log.data.map((a, i) => <div key={i}><time className="num">{when(a.created_at)}</time><span><b>{a.staff_name ?? '—'}</b> {actionLabel(a.action)}{a.note ? `: ${a.note}` : ''}</span></div>)}</div>
      )}
    </Sheet>
  );
}

function DocThumbs({ p }: { p: Person }) {
  const [urls, setUrls] = useState<(string | null)[]>([]);
  const [big, setBig] = useState<string | null>(null);
  useEffect(() => {
    Promise.all([signedUrl('avatars', p.avatar_path ?? null), ...[p.id_doc_path, p.selfie_path, p.card_path].map((x) => signedUrl('verification', x ?? null))]).then(setUrls);
  }, [p.id]); // eslint-disable-line react-hooks/exhaustive-deps
  const names = [t('v.avatar'), t('v.id'), t('v.selfie'), t('v.card')];
  return (
    <>
      <div className="docs person-docs">{names.map((n, i) => urls[i]
        ? <button key={n} type="button" className="docbtn" onClick={() => setBig(urls[i])} aria-label={t('v.zoom', { t: n })}><img src={urls[i]!} alt={n} /></button>
        : <i key={n}>{n}<br />{t('v.missing')}</i>)}</div>
      {big && <div className="lightbox" onClick={() => setBig(null)}><img src={big} alt={t('v.doc')} /></div>}
    </>
  );
}

/* ================= تفاصيل طلب بكل أطرافه ================= */
export function OrderDetailSheet({ id, onClose }: { id: string; onClose: () => void }) {
  const toast = useToast();
  const d = useLive(() => api.orderDetail(id), [id], { tables: ['orders', 'order_events', 'issues'] });
  const x: OrderDetail | undefined = d.data ?? undefined;
  const o = x?.order;
  const copy = async (s: string) => { try { await navigator.clipboard.writeText(s); toast(t('d.copied')); } catch { toast(t('d.copyFail'), 'bad'); } };
  const url = x?.tracking_token ? `${window.location.origin}/t/${x.tracking_token}` : '';
  return (
    <Sheet wide onClose={onClose} title={o ? t('od.title', { no: o.order_no }) : t('c.loading')}>
      {d.error ? <p className="hint bad">{d.error}</p> : !x || !o ? <Spinner /> : (
        <>
          <div className="row wrap gap"><StatusPill status={o.status} /><span className="hint">{t('d.meta', { no: o.order_no, when: when(o.created_at) })}</span>
            {x.staff_created_by && <span className="pill tone-info">{t('od.viaWa', { n: x.staff_created_by })}</span>}</div>
          <p className="od-route"><b>{o.pickup_label}</b> {t('c.arrow')} <b>{o.dropoff_label}</b></p>

          <div className="od-parties">
            <Party title={o.creator_role === 'merchant' ? t('od.merchant') : t('od.customer')} name={x.sender?.store ? `${x.sender.store} (${x.sender.name})` : x.sender?.name}
              phone={x.sender?.phone} email={x.sender?.email} blocked={x.sender?.blocked}
              lines={[x.sender?.store_label, x.sender ? t('od.ordersN', { n: x.sender.orders_total }) : null]} />
            <Party title={t('od.recipient')} name={o.recipient_name} phone={o.recipient_phone} lines={[o.dropoff_label]} />
            <Party title={t('od.hero')} name={x.student?.name} phone={x.student?.phone} email={x.student?.email} blocked={x.student?.blocked} empty={t('od.noHero')}
              lines={x.student ? [[x.student.faculty, x.student.study_year].filter(Boolean).join(' • '), `★ ${Number(x.student.rating).toFixed(1)} • ${t('pp.deliv', { n: x.student.deliveries })}`, x.student.home_area] : []} />
          </div>

          <div className="grid2c">
            <div className="card kvs">
              <b className="kvs-h">{t('od.parcel')}</b>
              <div><span>{t('n.parcel')}</span><b>{o.contents} • {sizeLabel(o.size)}</b></div>
              {o.notes && <div><span>{t('od.notes')}</span><b>{o.notes}</b></div>}
              {o.declared_value > 0 && <div><span>{t('n.declaredShort')}</span><b className="num">{egp(o.declared_value)}</b></div>}
              <div><span>{t('n.when')}</span><b>{when(o.pickup_at)}</b></div>
              <div><span>{t('od.dist')}</span><b className="num">{km(o.distance_km)}</b></div>
              {o.cancel_reason && <div><span>{t('od.cancel')}</span><b>{o.cancel_reason}</b></div>}
            </div>
            <div className="card kvs">
              <b className="kvs-h">{t('od.money')}</b>
              <div><span>{t('d.price')}</span><b className="num">{egp(o.price)}</b></div>
              {o.surcharge > 0 && <div><span>{t('wx.surcharge')}</span><b className="num">{egp(o.surcharge)}</b></div>}
              <div><span>{t('od.commission')}</span><b className="num">{egp(o.commission)}</b></div>
              <div><span>{t('od.net')}</span><b className="num">{egp(o.student_net)}</b></div>
              <div><span>{t('od.pay')}</span><b>{x.payment ? `${x.payment.method === 'wallet' ? t('pm.wallet') : 'InstaPay'} • ${t(`od.ps.${x.payment.status}` as Key)}${x.payment.reference ? ` • ${x.payment.reference}` : ''}` : '—'}</b></div>
              {x.payment?.confirmed_by && <div><span>{t('od.confirmedBy')}</span><b>{x.payment.confirmed_by}{x.payment.confirmed_at ? ` • ${when(x.payment.confirmed_at)}` : ''}</b></div>}
            </div>
          </div>

          {(url || x.delivery_code) && (
            <div className="row wrap gap od-links">
              {url && <a className="btn small ghost" href={url} target="_blank" rel="noreferrer">{t('od.track')}</a>}
              {url && <button className="btn small ghost" onClick={() => copy(url)}>{t('d.copy')}</button>}
              {x.delivery_code && <span className="pill tone-wait num">{t('od.code', { c: x.delivery_code })}</span>}
            </div>
          )}

          <div className="sect"><h2>{t('od.timeline')}</h2><span>{x.events.length}</span></div>
          <div className="feed timeline">{x.events.map((e, i) => (
            <div key={i}><time className="num">{when(e.at)}</time>
              <span>{eventText({ id: i, order_id: o.id, actor_id: null, kind: e.kind, note: e.note, created_at: e.at }, o.price)}
                <em className={`actor ar-${e.actor_role}`}>{e.actor ? `${e.actor}${e.actor_title ? ` (${e.actor_title})` : ''}` : ''} {roleLabel(e.actor_role)}</em></span></div>
          ))}</div>

          {!!x.issues.length && (
            <>
              <div className="sect"><h2>{t('od.issues')}</h2><span>{x.issues.length}</span></div>
              {x.issues.map((i) => (
                <div className="kv" key={i.id}><span><b>{t(`is.cat.${i.category}` as Key)}</b> • {t(`is.by.${i.opener}` as Key)} • {when(i.created_at)}{i.note ? `: ${i.note}` : ''}{i.resolution ? <><br /><small>{t('is.reply', { r: i.resolution })}</small></> : null}</span>
                  <span className="pill tone-info">{t(`is.st.${i.status}` as Key)}</span></div>
              ))}
            </>
          )}
          {!!x.ratings.length && (
            <>
              <div className="sect"><h2>{t('rt.adminT')}</h2></div>
              {x.ratings.map((r) => (
                <div className={`kv ${r.hidden ? 'is-hidden' : ''}`} key={r.id}>
                  <span><b>{t(r.by === 'sender' ? 'od.rateSender' : 'od.rateRecipient')}</b> {'★'.repeat(r.stars)}{'☆'.repeat(5 - r.stars)}
                    {!!r.tags?.length && <> • {r.tags.map(tagLabel).join('، ')}</>}{r.comment ? <> • “{r.comment}”</> : null}
                    {r.hidden && <> • <em>{t('rt.hidden')}</em></>}</span>
                  <HideButton id={r.id} hidden={r.hidden} onDone={d.reload} />
                </div>
              ))}
            </>
          )}
        </>
      )}
    </Sheet>
  );
}

function Party({ title, name, phone, email, blocked, lines = [], empty }: { title: string; name?: string | null; phone?: string | null; email?: string | null; blocked?: boolean; lines?: (string | null | undefined)[]; empty?: string }) {
  return (
    <div className="party card">
      <small>{title}</small>
      {!name ? <p className="hint">{empty ?? '—'}</p> : (
        <>
          <b>{name} {blocked && <span className="pill tone-bad">{t('pp.blocked')}</span>}</b>
          {lines.filter(Boolean).map((l, i) => <span key={i} className="hint">{l}</span>)}
          {email && <span className="hint" dir="ltr">{email}</span>}
          {phone && (
            <span className="row gap wrap">
              <a href={`tel:${phone}`} className="num" dir="ltr">{phone}</a>
              <a href={waLink(phone, '')} target="_blank" rel="noreferrer">{t('pp.wa')}</a>
            </span>
          )}
        </>
      )}
    </div>
  );
}

/* ================= بحث الطلبات ================= */
export function OrderSearch({ onOpen }: { onOpen: (id: string) => void }) {
  const [q, setQ] = useState('');
  const [res, setRes] = useState<Order[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => {
    const s = q.trim();
    if (s.length < 2) { setRes(null); return; }
    const id = setTimeout(async () => {
      setBusy(true); setErr(null);
      try { setRes(await api.findOrders(s)); } catch (e) { setErr((e as Error).message); } finally { setBusy(false); }
    }, 350);
    return () => clearTimeout(id);
  }, [q]);
  return (
    <div className="osearch">
      <input className="inline-input" value={q} onChange={(e) => setQ(e.target.value)} placeholder={t('os.ph')} aria-label={t('os.ph')} />
      {busy && <span className="hint">...</span>}
      {err && <p className="hint bad">{err}</p>}
      {res && (
        <div className="os-results card">
          {!res.length ? <p className="hint">{t('os.none')}</p> : res.map((o) => (
            <button type="button" key={o.id} className="os-row" onClick={() => onOpen(o.id)}>
              <b className="num">{o.order_no}</b><span>{o.sender_name} {t('c.arrow')} {o.recipient_name}</span>
              <span className="hint">{when(o.created_at)} • {egp(o.price)}</span><StatusPill status={o.status} />
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

/** Export every order (all parties) of the last N days to Excel. */
export function OrdersExport() {
  const toast = useToast();
  const [days, setDays] = useState(30);
  const [busy, setBusy] = useState(false);
  const go = async () => {
    setBusy(true);
    try {
      const rows = await api.ordersExport(days);
      const nice = rows.map((r) => ({ ...r, status: statusLabel(r.status as Order['status']), size: sizeLabel(r.size as Order['size']),
        sender_role: roleLabel(String(r.sender_role)), payment_status: r.payment_status ? t(`od.ps.${r.payment_status}` as Key) : '' }));
      downloadCsv(`fi-el-tareeq-orders-${days}d-${today()}.csv`, nice, headers());
      toast(t('pp.exported', { n: rows.length }));
    } catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  return (
    <div className="row gap wrap">
      <select className="inline-input narrow" value={days} onChange={(e) => setDays(+e.target.value)} aria-label={t('ox.days')}>
        {[7, 30, 90, 365].map((n) => <option key={n} value={n}>{t('mp.a.days', { n })}</option>)}
      </select>
      <button className="btn small ghost" disabled={busy} onClick={go}>⬇ {t('ox.btn')}</button>
    </div>
  );
}

/* ================= آخر الأحداث بالأسماء ================= */
export function EventsPanel({ onOpen }: { onOpen: (id: string) => void }) {
  const [q, setQ] = useState('');
  const [qq, setQq] = useState('');
  useEffect(() => { const id = setTimeout(() => setQq(q.trim()), 400); return () => clearTimeout(id); }, [q]);
  const d = useLive(() => api.namedEvents(qq, 80), [qq], { every: 30000, tables: ['order_events'] });
  return (
    <section className="panel"><h2>{t('o.events')}</h2><p className="ps">{t('ev.sub')}</p>
      <input className="inline-input" value={q} onChange={(e) => setQ(e.target.value)} placeholder={t('ev.ph')} />
      {d.error ? <p className="hint bad">{d.error}</p> : !d.data ? <Spinner /> : !d.data.length ? <p className="hint">{t('os.none')}</p> : (
        <div className="feed">{d.data.map((e: NamedEvent) => (
          <div key={e.id}><time className="num">{time(e.created_at)}</time>
            <span><button type="button" className="linkish num" onClick={() => onOpen(e.order_id)}>{e.order_no}</button>{' '}
              {eventText({ id: e.id, order_id: e.order_id, actor_id: null, kind: e.kind, note: e.note, created_at: e.created_at })}
              <em className={`actor ar-${e.actor_role}`}>{e.actor ? `${e.actor}${e.actor_title ? ` (${e.actor_title})` : ''}` : ''} {roleLabel(e.actor_role)}</em></span></div>
        ))}</div>
      )}
    </section>
  );
}

/* ================= النشاط ================= */
export function ActivitySection() {
  const a = useLive(() => api.activity(), [], { every: 120000 });
  if (a.error) return <p className="hint bad">{a.error}</p>;
  if (!a.data) return <Spinner />;
  // an empty database (e.g. right after the reset) sends roles = null: show zeros instead of crashing
  const x: Activity = { roles: a.data?.roles ?? {}, daily: (a.data?.daily ?? []).filter(Boolean) };
  const roles: PersonRole[] = ['student', 'merchant', 'customer'];
  const zero = { total: 0, blocked: 0, today: 0, d7: 0, d30: 0, avg_min: 0, avg_days: 0 };
  const max = Math.max(1, ...x.daily.map((d) => (d.student ?? 0) + (d.merchant ?? 0) + (d.customer ?? 0)));
  return (
    <section className="kpi-sec">
      <div className="kpi-sec-h"><h2>{t('ac.title')}</h2><span>{t('ac.sub')}</span></div>
      <div className="kpis">
        {roles.map((r) => {
          const v = x.roles[r] ?? zero;
          return (
            <div className="kpi" key={r}><small>{t(`pp.r.${r}` as Key)}</small>
              <b className="num">{v.today}<span className="of">/{v.total}</span></b>
              <span className="tgt">{t('ac.today')}</span>
              <span className="tgt">{t('ac.d7', { n: v.d7 })} • {t('ac.d30', { n: v.d30 })}</span>
              <span className="tgt">{t('ac.avg', { m: v.avg_min ?? 0, d: v.avg_days ?? 0 })}{v.blocked ? ` • ${t('ac.blocked', { n: v.blocked })}` : ''}</span>
            </div>
          );
        })}
      </div>
      <section className="panel">
        <h2>{t('ac.daily')}</h2><p className="ps">{t('ac.dailyS')}</p>
        <div className="chart" role="img" aria-label={t('ac.daily')}>
          {x.daily.map((d) => (
            <div className="col" key={d.d}>
              <div className="bars stack">
                {roles.map((r) => <i key={r} className={`r-${r}`} style={{ height: `${((d[r] ?? 0) / max) * 100}%` }} title={`${t(`pp.r.${r}` as Key)}: ${d[r] ?? 0}`} />)}
              </div>
              <span className="num">{new Date(d.d).getDate()}</span>
            </div>
          ))}
        </div>
        <div className="legend">{roles.map((r) => <span key={r}><i className={`r-${r}`} />{t(`pp.r.${r}` as Key)}</span>)}</div>
      </section>
    </section>
  );
}

/* ================= التقييمات (الفريق يشوف كل البيانات ويخفي الظالم) ================= */
function HideButton({ id, hidden, onDone }: { id: number; hidden: boolean; onDone: () => void }) {
  const { can } = useAuth();
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  if (!(can('orders.manage') || can('people.block'))) return null;
  const go = async () => {
    if (!hidden && !window.confirm(t('rt.hideQ'))) return;
    setBusy(true);
    try { await api.hideReview(id, !hidden); toast(hidden ? t('rt.shownOk') : t('rt.hiddenOk')); onDone(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  return <button className={`btn small ${hidden ? 'ghost' : 'ghost danger'}`} disabled={busy} onClick={go}>{hidden ? t('rt.show') : t('rt.hide')}</button>;
}

function ReviewRows({ rows, onDone, showStudent = false }: { rows: AdminReview[]; onDone: () => void; showStudent?: boolean }) {
  if (!rows.length) return <p className="hint">{t('rt.none')}</p>;
  return (
    <div className="reviews">
      {rows.map((r) => (
        <div className={`review ${r.hidden ? 'is-hidden' : ''}`} key={r.id}>
          <div className="row between wrap gap">
            <span className="row gap"><Stars value={r.stars} />{r.hidden && <span className="pill tone-off">{t('rt.hidden')}{r.hidden_by ? ` • ${r.hidden_by}` : ''}</span>}</span>
            <HideButton id={r.id} hidden={r.hidden} onDone={onDone} />
          </div>
          {!!r.tags?.length && <div className="chips small">{r.tags.map((k) => <span key={k} className="chip static">{tagLabel(k)}</span>)}</div>}
          {r.comment && <p className="review-text">“{r.comment}”</p>}
          <p className="hint">
            <span className="num">{r.order_no}</span> • {t(r.rater_kind === 'sender' ? 'od.rateSender' : 'od.rateRecipient')}: {r.rater_name ?? '—'}
            {r.rater_phone && <> • <span dir="ltr">{r.rater_phone}</span></>}
            {showStudent && <> • {t('rt.forHero', { name: r.student_name ?? '—' })}</>} • {when(r.updated_at ?? r.created_at)}
          </p>
        </div>
      ))}
    </div>
  );
}

function PersonReviews({ id }: { id: string; can: Can }) {
  const r = useLive(() => api.adminReviews(id, 5, 50), [id]);
  return (
    <>
      <div className="sect"><h2>{t('rt.adminT')}</h2><span>{r.data?.length ?? ''}</span></div>
      {r.error ? <p className="hint bad">{r.error}</p> : !r.data ? <Spinner /> : <ReviewRows rows={r.data} onDone={r.reload} />}
    </>
  );
}

/** Low ratings (3 stars or less) from everyone, to review and hide the unfair ones. */
export function LowRatings({ can }: { can: Can }) {
  const r = useLive(() => (can('orders.view') || can('people.view') ? api.adminReviews(undefined, 3, 100) : Promise.resolve([])), [], { every: 60000 });
  if (!(can('orders.view') || can('people.view'))) return null;
  return (
    <section className="panel">
      <h2>{t('rt.lowT')}</h2><p className="ps">{t('rt.lowS')}</p>
      {r.error ? <p className="hint bad">{r.error}</p> : !r.data ? <Spinner /> : <ReviewRows rows={r.data} onDone={r.reload} showStudent />}
    </section>
  );
}

/* ================= الحسابات: حساب جديد + كلمة سر مؤقتة ================= */
export function TempPasswordSheet({ name, phone, email, pw, onClose }: { name: string; phone: string | null; email: string; pw: string; onClose: () => void }) {
  const toast = useToast();
  const msg = t('ac.waMsg', { name: name.split(' ')[0], email, pw, url: window.location.origin });
  const copy = async () => { try { await navigator.clipboard.writeText(msg); toast(t('d.copied')); } catch { toast(t('d.copyFail'), 'bad'); } };
  return (
    <Sheet onClose={onClose} title={t('ac.pwT', { name })}>
      <p className="hint">{t('ac.pwHelp')}</p>
      <div className="kvs card">
        {email && <div><span>{t('pp.h.email')}</span><b dir="ltr">{email}</b></div>}
        <div><span>{t('ac.pw')}</span><b className="num temp-pw" dir="ltr">{pw}</b></div>
      </div>
      {phone && <a className="btn primary" target="_blank" rel="noreferrer" href={waLink(phone, msg)}>{t('ac.sendWa')}</a>}
      <button className="btn ghost" onClick={copy}>{t('ac.copyMsg')}</button>
      <button className="btn ghost" onClick={onClose}>{t('c.close')}</button>
    </Sheet>
  );
}

function NewAccountSheet({ role: first, onClose, onDone }: { role: PersonRole; onClose: () => void; onDone: () => void }) {
  const toast = useToast();
  const [role, setRole] = useState<PersonRole>(first);
  const [f, setF] = useState({ name: '', phone: '', email: '', store: '' });
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState<string | null>(null);
  const ok = f.name.trim().length > 1 && /^\S+@\S+\.\S+$/.test(f.email.trim()) && (!f.phone || /^01[0-9]{9}$/.test(f.phone));
  const create = async () => {
    setBusy(true);
    try { const r = await api.createUser(role, f.name.trim(), f.phone, f.email.trim(), f.store.trim()); setDone(r.temp_password); onDone(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  if (done) return <TempPasswordSheet name={f.name} phone={f.phone || null} email={f.email.trim()} pw={done} onClose={onClose} />;
  return (
    <Sheet onClose={onClose} title={t('ac.new')}>
      <p className="hint">{t('ac.newHelp')}</p>
      <div className="seg seg-full">{(['merchant', 'customer', 'student'] as PersonRole[]).map((r) => (
        <button key={r} type="button" aria-pressed={role === r} onClick={() => setRole(r)}>{t(`pp.r1.${r}` as Key)}</button>
      ))}</div>
      <label className="field"><span className="field-l">{t('pp.h.name')}</span><input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></label>
      {role === 'merchant' && <label className="field"><span className="field-l">{t('a.storeName')}</span><input value={f.store} onChange={(e) => setF({ ...f, store: e.target.value })} /></label>}
      <label className="field"><span className="field-l">{t('ac.phone')}</span><input dir="ltr" inputMode="tel" placeholder="01xxxxxxxxx" value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value.replace(/\D/g, '').slice(0, 11) })} /></label>
      <label className="field"><span className="field-l">{t('pp.h.email')}</span><input dir="ltr" type="email" value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></label>
      {role === 'student' && <p className="hint">{t('ac.studentNote')}</p>}
      <button className="btn primary" disabled={!ok || busy} onClick={create}>{busy ? '...' : t('ac.create')}</button>
    </Sheet>
  );
}
