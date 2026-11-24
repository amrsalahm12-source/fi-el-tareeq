import { useState } from 'react';
import { Link, Route, Routes, useNavigate } from 'react-router-dom';
import { api, humanError, uploadImage } from '../../lib/api';
import { useAuth } from '../../lib/auth';
import { useLive } from '../../lib/hooks';
import { supabase } from '../../lib/supabase';
import { date, directionsLink, egp, firstName, km, mapLink, sizeLabel, waLink, when } from '../../lib/format';
import { roadRoute, simplifyPath } from '../../lib/geo';
import { ShareCtx, useHere, useShare, useShareLocation } from '../../lib/location';
import { ALEX_AREAS, FREE_TIMES } from '../../lib/areas';
import { getLang, LangToggle, levelFor, t, useTabTitle, type Key } from '../../i18n';
import { payoutTarget } from '../../lib/types';
import type { PayMethod, AvailableOrder, IssueCategory, MatchMode, Order, Point, Referrals, StudentProfile, WeekSummary, WorkPref } from '../../lib/types';
import { BackHead, CodeInput, Empty, Field, MenuRow, MobileShell, RouteLine, Sheet, Spinner, Verified, useToast } from '../../components/ui';
import { Avatar } from '../../components/Avatar';
import { DualMapPicker, RouteMap } from '../../components/Maps';
import { TeamContact, useTeamWa } from '../../components/Team';
import { ReviewList } from '../../components/Rating';

export default function StudentApp() {
  const { session } = useAuth();
  const uid = session?.user.id;
  const active = useLive(async () => {
    if (!uid) return 0;
    const { count } = await supabase.from('orders').select('id', { count: 'exact', head: true })
      .eq('student_id', uid).in('status', ['accepted', 'picked_up']);
    return count ?? 0;
  }, [uid], { every: 30000, tables: ['orders'] });
  // live location while an order is in progress (sender + recipient + ops follow the trip)
  const share = useShareLocation((active.data ?? 0) > 0);
  useTabTitle('tab.student');
  return (
    <ShareCtx.Provider value={share}>
      <MobileShell nav={[
        { to: '/s', label: t('s.nav.orders'), icon: 'list', end: true },
        { to: '/s/task', label: t('s.nav.task'), icon: 'route', badge: (active.data ?? 0) > 0 },
        { to: '/s/wallet', label: t('s.nav.wallet'), icon: 'wallet' },
        { to: '/s/profile', label: t('s.nav.me'), icon: 'user' },
      ]}>
        <Routes>
          <Route index element={<Home />} />
          <Route path="task" element={<Task />} />
          <Route path="wallet" element={<Wallet />} />
          <Route path="profile" element={<Profile />} />
          <Route path="route" element={<MyRoute />} />
          <Route path="about" element={<About />} />
          <Route path="settings" element={<StudentSettings />} />
          <Route path="reviews" element={<MyReviews />} />
        </Routes>
      </MobileShell>
    </ShareCtx.Provider>
  );
}

const hasRoute = (s: StudentProfile) => s.route_a_lat !== null && s.route_b_lat !== null;
const docsDone = (s: StudentProfile) => !!(s.id_doc_path && s.selfie_path && s.card_path);

/* ============ الطلبات ============ */
function Home() {
  const { profile, student, refresh } = useAuth();
  const toast = useToast();
  const nav = useNavigate();
  const [busy, setBusy] = useState(false);
  const [open, setOpen] = useState<AvailableOrder | null>(null);
  const approved = student?.verification === 'approved';
  const online = !!student?.is_online;
  const nearby = student?.match_mode === 'nearby';
  const settings = useLive(() => api.settings(), [], { every: 60000 });

  const list = useLive(async () => {
    if (!(approved && online)) return [] as AvailableOrder[];
    // "best match" mode: whoever has the app open moves the automatic assignment along
    await api.housekeepingSoon();
    return api.available();
  }, [approved, online, settings.data?.dispatch_mode, student?.match_mode, student?.route_radius_km], { every: 15000, tables: ['orders'] });
  // "around me now": keep my current spot fresh while I'm online, and refresh the list when it moves
  const here = useHere(approved && online && nearby, () => list.reload());

  const toggle = async () => {
    setBusy(true);
    try { await api.setOnline(!online); await refresh(); }
    catch (e) { toast((e as Error).message, 'bad'); if ((e as { code?: string }).code === 'ROUTE_REQUIRED') nav('/s/route'); }
    finally { setBusy(false); }
  };
  const setMode = async (m: MatchMode) => {
    if (!student || m === student.match_mode) return;
    if (m === 'route' && !hasRoute(student)) { toast(t('s.h.needRoute')); nav('/s/route'); return; }
    setBusy(true);
    const { error } = await supabase.from('student_profiles').update({ match_mode: m }).eq('id', student.id);
    setBusy(false);
    if (error) return toast(humanError(error), 'bad');
    refresh();
  };

  if (!student) return <Spinner />;
  const s = settings.data;
  return (
    <div className="pad">
      <p className="sub">{t('s.hi', { name: firstName(profile?.full_name) })} {approved && <Verified />}</p>

      {s?.weather_alert && (
        <div className="card banner-storm"><b>{t('wx.bannerT')}</b><p>{s.weather_note || t('wx.studentDef')}</p></div>
      )}

      {!approved ? <Onboarding s={student} /> : (
        <>
          <div className={`onl ${online ? 'on' : 'off'}`}>
            <div className="txt">
              <b>{online ? t('s.online') : t('s.offline')}</b>
              <span>{!online ? t('s.offlineSub') : nearby ? t('s.onlineNear', { n: student.route_radius_km })
                : t('s.onlineSub', { a: student.route_a_label ?? '', b: student.route_b_label ?? '', arrow: t('c.arrow') })}</span>
            </div>
            <button className={`sw ${online ? 'on' : 'off'}`} onClick={toggle} disabled={busy} aria-pressed={online} aria-label={online ? t('s.goOffline') : t('s.goOnline')} />
          </div>
          <div className="modechips" role="group" aria-label={t('s.p.where')}>
            <button type="button" aria-pressed={!nearby} onClick={() => setMode('route')} disabled={busy}>🛣️ {t('s.h.modeRoute')}</button>
            <button type="button" aria-pressed={nearby} onClick={() => setMode('nearby')} disabled={busy}>📍 {t('s.h.modeNear')}</button>
            <Link className="mc-edit" to="/s/route">{t('s.h.editRange', { n: Number(student.route_radius_km).toFixed(1) })}</Link>
          </div>
          <Strip />

          <div className="sect"><h2>{nearby ? t('s.titleNear') : t('s.title')}</h2><span>{online && list.data ? t('s.count', { n: list.data.length }) : ''}</span></div>
          {s?.dispatch_mode === 'smart' && online && <p className="hint">{t('s.smartHint', { n: s.smart_wait_min })}</p>}
          {online && nearby && (here === 'denied' || here === 'error' || here === 'unsupported') && (
            <div className="card banner-warn"><b>{t('s.nearNoLocT')}</b><p>{t('s.nearNoLoc')}</p></div>
          )}
          {!online ? <Empty title={t('s.offT')}>{t('s.off')}</Empty>
            : list.loading ? <Spinner />
            : list.error ? <Empty title={t('c.error')}>{list.error}</Empty>
            : !list.data?.length ? <Empty title={t('s.noneT')}>{nearby ? t('s.noneNear') : t('s.none')}</Empty>
            : list.data.map((o) => <Ticket key={o.id} o={o} nearby={nearby} onOpen={() => setOpen(o)} />)}
        </>
      )}
      {open && <AcceptSheet o={open} onClose={() => setOpen(null)} onDone={(r) => { setOpen(null); list.reload(); if (r === 'accepted') nav('/s/task'); }} />}
    </div>
  );
}

/** Before approval: one checklist instead of scattered banners. */
function Onboarding({ s }: { s: StudentProfile }) {
  // the profile photo is optional: it never blocks approval
  const steps: { done: boolean; title: string; sub: string; to: string; optional?: boolean }[] = [
    { done: docsDone(s), title: t('s.o.docs'), sub: t('s.o.docsS'), to: '/s/profile' },
    { done: !!s.survey_at, title: t('s.o.about'), sub: t('s.o.aboutS'), to: '/s/about' },
    { done: s.match_mode === 'nearby' || hasRoute(s), title: t('s.o.route'), sub: t('s.o.routeS'), to: '/s/route' },
    { done: !!s.avatar_path, title: t('s.o.photo'), sub: t('s.o.photoS'), to: '/s/profile', optional: true },
  ];
  const left = steps.filter((x) => !x.done && !x.optional).length;
  const rejected = s.verification === 'rejected';
  return (
    <section className="card onboard">
      <b className="ob-title">{rejected ? t('s.rejectedT') : left ? t('s.o.title', { n: left }) : t('s.reviewT')}</b>
      <p className="hint">{rejected ? (s.rejection_reason || t('s.rejectedDef')) : left ? t('s.o.sub') : t('s.review')}</p>
      <ol className="ob-steps">
        {steps.map((x, i) => (
          <li key={i} className={x.done ? 'done' : x.optional ? 'optional' : ''}>
            <Link to={x.to}><span className="c num">{x.done ? '✓' : i + 1}</span><span className="grow"><b>{x.title}</b><small>{x.sub}</small></span>{!x.done && <span className="mr-go">‹</span>}</Link>
          </li>
        ))}
        <li className={`wait ${left ? '' : 'now'}`}><span className="c">⏳</span><span className="grow"><b>{t('s.o.wait')}</b><small>{t('s.o.waitS')}</small></span></li>
      </ol>
      <TeamContact text={t('s.o.waMsg')} />
    </section>
  );
}

/** One line of numbers: today • wallet • this week's goal • level. Tap → the wallet. */
function Strip() {
  const { student } = useAuth();
  const money = useLive(async () => {
    const start = new Date(); start.setHours(0, 0, 0, 0);
    const [{ data }, bal, wk] = await Promise.all([
      supabase.from('ledger').select('amount').in('kind', ['earning', 'bonus']).gte('created_at', start.toISOString()),
      api.balance(), api.myWeek().catch(() => null),
    ]);
    return { today: (data ?? []).reduce((s, r) => s + r.amount, 0), balance: bal, week: wk };
  }, [student?.deliveries_count], { every: 60000, tables: ['ledger'] });
  if (!student) return null;
  const lvl = levelFor(student.deliveries_count);
  const w = money.data?.week;
  const pct = w && w.goal > 0 ? Math.min(100, Math.round((w.earned / w.goal) * 100)) : null;
  return (
    <Link to="/s/wallet" className="strip">
      <span><b className="num">{egp(money.data?.today ?? 0)}</b><small>{t('s.today')}</small></span>
      <span><b className="num">{egp(money.data?.balance ?? 0)}</b><small>{t('s.inWallet')}</small></span>
      <span><b className="num">{pct === null ? '—' : `${pct}%`}</b><small>{t('s.h.goal')}</small>{pct !== null && <i className="mini-bar"><i style={{ width: `${pct}%` }} /></i>}</span>
      <span><b>{lvl.icon}</b><small>{lvl.name}</small></span>
    </Link>
  );
}

/** This week's goal + last week's summary (week = Saturday → Friday). */
function WeekCard() {
  const { student } = useAuth();
  const w = useLive(() => api.myWeek(), [student?.deliveries_count], { every: 120000, tables: ['ledger'] });
  if (!w.data || !student) return null;
  const x: WeekSummary = w.data;
  const goal = Math.max(0, x.goal);
  const pctDone = goal ? Math.min(100, Math.round((x.earned / goal) * 100)) : 0;
  const left = Math.max(0, goal - x.earned);
  return (
    <section className="card week">
      <div className="row between"><b>{t('wk.title')}</b><span className="hint">{t('wk.since', { d: date(x.week_start) })}</span></div>
      <div className="week-amt"><b className="num">{egp(x.earned)}</b>{goal > 0 && <span className="num"> / {egp(goal)}</span>}</div>
      {goal > 0 && <div className="bar light"><i style={{ width: `${pctDone}%` }} /></div>}
      <p className="week-meta">
        {goal > 0 && (left > 0 ? t('wk.left', { n: egp(left) }) : t('wk.done'))}
        {' • '}{t('wk.deliveries', { n: x.deliveries })}
        {x.rating ? <> • ★ {x.rating}</> : null}
      </p>
      <p className="hint">{x.last_deliveries || x.last_earned
        ? t('wk.last', { amt: egp(x.last_earned), n: x.last_deliveries, diff: x.earned >= x.last_earned ? t('wk.up') : t('wk.down') })
        : t('wk.first')}</p>
      {goal === 0 && <p className="hint"><Link to="/s/settings">{t('wk.setGoal')}</Link></p>}
    </section>
  );
}

/** Level card: the student climbs with every delivery (names in i18n/brand.ts). */
function Level({ n }: { n: number }) {
  const l = levelFor(n);
  return (
    <div className="level card">
      <span className="lv-ic" aria-hidden="true">{l.icon}</span>
      <div className="grow">
        <b>{t('s.level', { name: l.name })}</b>
        <span>{l.next ? t('s.levelNext', { n: l.next.left, name: l.next.name, icon: l.next.icon }) : t('s.levelMax')}</span>
        {l.next && <div className="bar"><i style={{ width: `${Math.round(l.next.progress * 100)}%` }} /></div>}
      </div>
    </div>
  );
}

/** An order card: where → where, when, how far from me, and what I take home. The whole card opens it. */
function Ticket({ o, nearby, onOpen }: { o: AvailableOrder; nearby: boolean; onOpen: () => void }) {
  return (
    <button type="button" className="ticket" onClick={onOpen} disabled={o.requested}>
      <div className="t-main">
        <RouteLine from={o.pickup_label} to={o.dropoff_label} />
        <div className="meta"><span>🕒 {when(o.pickup_at)}</span>
          {o.away_km !== null && <span className="num">{t(nearby ? 's.awayNear' : 's.awayRoute', { n: Number(o.away_km).toFixed(1) })}</span>}
          {o.requested && <span className="pill tone-info">{t('s.requested')}</span>}
        </div>
      </div>
      <div className="t-stub"><b className="num">{o.student_net}</b><small>{t('s.stub')}</small></div>
    </button>
  );
}

function AcceptSheet({ o, onClose, onDone }: { o: AvailableOrder; onClose: () => void; onDone: (r: string) => void }) {
  const toast = useToast();
  const { student } = useAuth();
  const [busy, setBusy] = useState(false);
  const accept = async () => {
    setBusy(true);
    try {
      const r = await api.accept(o.id);
      toast(r === 'accepted' ? t('s.a.won') : t('s.a.requestedOk'));
      onDone(r);
    } catch (e) { toast((e as Error).message, 'bad'); onDone('failed'); }
    finally { setBusy(false); }
  };
  return (
    <Sheet onClose={onClose} title={`${o.pickup_label} ${t('c.arrow')} ${o.dropoff_label}`}>
      <RouteMap a={{ lat: o.pickup_lat, lng: o.pickup_lng }} b={{ lat: o.dropoff_lat, lng: o.dropoff_lng }} height={170} />
      <Places o={o} />
      <div className="big2">
        <div><small>{t('s.a.when')}</small><b>{when(o.pickup_at)}</b></div>
        <div><small>{t('s.a.net')}</small><b className="num ok">{egp(o.student_net)}</b></div>
      </div>
      <details className="more">
        <summary>{t('c.more')}</summary>
        <div className="kvs">
          <div><span>{t('s.a.from')}</span><b>{o.sender_name}</b></div>
          <div><span>{t('s.a.contents')}</span><b>{o.contents} • {sizeLabel(o.size)}</b></div>
          <div><span>{t('s.a.dist')}</span><b className="num">{km(o.distance_km)}</b></div>
        </div>
        <p className="hint">{t('s.a.note')} {t('s.a.share')}</p>
      </details>
      {!student?.avatar_path && <p className="hint">{t('s.a.avatar')}</p>}
      <button className="btn primary" onClick={accept} disabled={busy}>{busy ? '...' : t('s.a.accept')}</button>
      <button className="btn ghost" onClick={onClose}>{t('s.a.skip')}</button>
    </Sheet>
  );
}

/** Where exactly to pick up and where to deliver. Each spot opens in Google Maps (the app on the phone, or the browser):
 *  "المكان" shows the pin, "وديني" starts directions from where the student is now. The current step is highlighted. */
type PlaceSrc = { pickup_label: string; pickup_lat: number; pickup_lng: number; dropoff_label: string; dropoff_lat: number; dropoff_lng: number };
function Places({ o, now }: { o: PlaceSrc; now?: 'pickup' | 'dropoff' }) {
  const rows = [
    { k: 'pickup' as const, title: t('s.pl.pickup'), place: o.pickup_label, lat: o.pickup_lat, lng: o.pickup_lng },
    { k: 'dropoff' as const, title: t('s.pl.dropoff'), place: o.dropoff_label, lat: o.dropoff_lat, lng: o.dropoff_lng },
  ];
  return (
    <div className="places">
      {rows.map((r) => (
        <div key={r.k} className={`place ${now === r.k ? 'now' : ''} ${now && now !== r.k ? 'later' : ''}`}>
          <span className={`pl-dot ${r.k === 'pickup' ? 'start' : 'end'}`} />
          <span className="grow place-t"><small>{r.title}</small><b>{r.place}</b></span>
          <a className="btn small ghost" href={mapLink(r.lat, r.lng)} target="_blank" rel="noreferrer" aria-label={`${t('s.pl.see')}: ${r.place}`}>📍 {t('s.pl.see')}</a>
          <a className={`btn small ${now === r.k ? 'primary' : 'ghost'}`} href={directionsLink(r.lat, r.lng)} target="_blank" rel="noreferrer" aria-label={`${t('s.pl.go')}: ${r.place}`}>🧭 {t('s.pl.go')}</a>
        </div>
      ))}
      <p className="hint places-hint">{t('s.pl.hint')}</p>
    </div>
  );
}

/* ============ مشواري ============ */
function Task() {
  const { session } = useAuth();
  const share = useShare();
  const uid = session?.user.id;
  const list = useLive(async () => {
    if (!uid) return [] as Order[];
    const { data, error } = await supabase.from('orders').select('*').eq('student_id', uid)
      .in('status', ['accepted', 'picked_up']).order('pickup_at');
    if (error) throw error;
    return data as Order[];
  }, [uid], { tables: ['orders'] });
  if (list.loading) return <Spinner />;
  return (
    <div className="pad">
      <h1 className="h1">{t('s.t.title')}</h1>
      {!!list.data?.length && <ShareBanner state={share.state} />}
      {!list.data?.length ? <Empty title={t('s.t.emptyT')}>{t('s.t.empty')}</Empty>
        : list.data.map((o) => <TaskCard key={o.id} o={o} onChange={list.reload} />)}
    </div>
  );
}

function ShareBanner({ state }: { state: string }) {
  if (state === 'on' || state === 'starting') return <div className="card share-on"><span className="dot-live" />{t('loc.on')}</div>;
  if (state === 'denied') return <div className="card banner-warn"><b>{t('loc.deniedT')}</b><p>{t('loc.denied')}</p></div>;
  if (state === 'unsupported' || state === 'error') return <div className="card banner-warn"><p>{t('loc.error')}</p></div>;
  return null;
}

/** One order in progress: one big step at a time, one main button, and one "problem?" button for everything else. */
function TaskCard({ o, onChange }: { o: Order; onChange: () => void }) {
  const toast = useToast();
  const nav = useNavigate();
  const share = useShare();
  const [file, setFile] = useState<File | null>(null);
  const [preview, setPreview] = useState<string | null>(null);
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState(false);
  const picked = o.status === 'picked_up';

  const doPickup = async () => {
    if (!file) return;
    setBusy(true);
    try {
      const path = await uploadImage('parcels', `${o.id}/pickup-${Date.now()}.jpg`, file);
      await api.pickedUp(o.id, path);
      toast(t('s.t.pickedOk')); onChange();
    } catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  const doDeliver = async () => {
    setBusy(true);
    try {
      const n = await api.deliver(o.id, code);
      if (n < 0) { toast(t('s.t.badCode'), 'bad'); setCode(''); }
      else { toast(t('s.t.done', { n })); nav('/s/wallet'); }
    } catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };

  return (
    <section className="card task">
      <div className="task-top">
        <span className={`step-chip ${picked ? 's2' : 's1'}`}>{picked ? t('s.t.step2') : t('s.t.step1')}</span>
        <span className="hint num">{o.order_no}</span>
      </div>
      <h2 className="h2">{picked ? t('s.t.deliverTo', { name: o.recipient_name, place: o.dropoff_label }) : t('s.t.goTo', { place: o.pickup_label })}</h2>
      <p className="hint">{picked ? t('s.t.deliverSub') : t('s.t.goSub', { when: when(o.pickup_at), name: o.sender_name })}</p>
      <RouteMap a={{ lat: o.pickup_lat, lng: o.pickup_lng }} b={{ lat: o.dropoff_lat, lng: o.dropoff_lng }} height={170} live={share.last} caption={false} />
      <Places o={o} now={picked ? 'dropoff' : 'pickup'} />
      <div className="row gap wrap task-links">
        {picked && <a className="btn ghost small" href={`tel:${o.recipient_phone}`}>📞 {t('s.t.call')}</a>}
        <span className="task-net num">{t('s.t.net', { n: egp(o.student_net) })}</span>
      </div>

      {!picked ? (
        <>
          <label className="photo">
            {preview ? <img src={preview} alt={t('s.t.photoAlt')} /> : <span>📷 {t('s.t.photo')}</span>}
            <input type="file" accept="image/*" capture="environment"
              onChange={(e) => { const f = e.target.files?.[0]; if (f) { setFile(f); setPreview(URL.createObjectURL(f)); } }} />
          </label>
          <button className="btn primary" onClick={doPickup} disabled={!file || busy}>{busy ? t('s.t.uploading') : t('s.t.picked')}</button>
        </>
      ) : (
        <>
          <Field label={t('s.t.codeLabel', { name: o.recipient_name })} hint={t('s.t.rule')}><CodeInput value={code} onChange={setCode} /></Field>
          <button className="btn primary" onClick={doDeliver} disabled={code.length !== 4 || busy}>{t('s.t.confirm')}</button>
        </>
      )}
      <button className="btn ghost" onClick={() => setProblem(true)}>⚠️ {t('s.t.problem')}</button>
      {problem && <ProblemSheet o={o} onClose={() => setProblem(false)} onChange={onChange} />}
    </section>
  );
}

/** Every "something went wrong" in one place: late, recipient absent/refused, lecture ran late, give it back, other. */
function ProblemSheet({ o, onClose, onChange }: { o: Order; onClose: () => void; onChange: () => void }) {
  const toast = useToast();
  const [pick, setPick] = useState<null | 'absent' | 'refused' | 'other'>(null);
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const picked = o.status === 'picked_up';
  const run = async (fn: () => Promise<unknown>, ok: string) => {
    setBusy(true);
    try { await fn(); toast(ok); onClose(); onChange(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  const issue = (category: IssueCategory, text: string) => run(() => api.reportIssue(o.id, text, category), t('s.t.lateOk'));
  if (pick) {
    return (
      <Sheet onClose={onClose} title={t(`s.pr.${pick}` as Key)}>
        <Field label={t('s.pr.noteL')}><textarea rows={3} value={note} onChange={(e) => setNote(e.target.value)} placeholder={t(pick === 'absent' ? 's.t.absentQ' : pick === 'refused' ? 's.t.refusedQ' : 's.pr.otherQ')} /></Field>
        <button className="btn primary" disabled={busy || (pick === 'other' && !note.trim())}
          onClick={() => issue(pick, note.trim() || t(`is.cat.${pick}` as Key))}>{t('s.pr.send')}</button>
        <button className="btn ghost" onClick={() => setPick(null)}>{t('c.back')}</button>
      </Sheet>
    );
  }
  return (
    <Sheet onClose={onClose} title={t('s.t.problem')}>
      <p className="hint">{t('s.pr.sub')}</p>
      <div className="problems">
        <button type="button" disabled={busy} onClick={() => issue('late', t('s.t.lateNote'))}><b>⏱️ {t('s.t.late')}</b><small>{t('s.pr.lateS')}</small></button>
        {picked && <button type="button" disabled={busy} onClick={() => setPick('absent')}><b>🚪 {t('s.t.absent')}</b><small>{t('s.pr.absentS')}</small></button>}
        {picked && <button type="button" disabled={busy} onClick={() => setPick('refused')}><b>✋ {t('s.t.refused')}</b><small>{t('s.pr.refusedS')}</small></button>}
        <button type="button" disabled={busy} onClick={() => run(() => api.reportLectureLate(o.id), t('s.t.lectureOk'))}><b>🎓 {t('s.t.lecture')}</b><small>{t('s.pr.lectureS')}</small></button>
        {!picked && <button type="button" disabled={busy} className="danger"
          onClick={() => { if (window.confirm(t('s.t.releaseQ'))) run(() => api.release(o.id), t('s.t.released')); }}><b>↩️ {t('s.t.release')}</b><small>{t('s.pr.releaseS')}</small></button>}
        <button type="button" disabled={busy} onClick={() => setPick('other')}><b>💬 {t('s.pr.other')}</b><small>{t('s.pr.otherS')}</small></button>
      </div>
      <TeamContact className="btn ghost" text={t('s.pr.waMsg', { no: o.order_no })} />
    </Sheet>
  );
}

/* ============ المحفظة ============ */
function Wallet() {
  const { student } = useAuth();
  const [ref, setRef] = useState(false);
  const w = useLive(async () => {
    const [bal, s, { data }] = await Promise.all([
      api.balance(), api.settings(),
      supabase.from('ledger').select('id, amount, kind, note, created_at').order('created_at', { ascending: false }).limit(40),
    ]);
    return { bal, threshold: s.payout_threshold, commission: s.commission_pct, bonus: s.referral_bonus, rows: data ?? [] };
  }, [], { tables: ['ledger'] });
  if (w.error && !w.data) return <div className="pad"><Empty title={t('c.error')}>{w.error}<button className="btn ghost small" onClick={w.reload}>{t('ae.retry')}</button></Empty></div>;
  if (!w.data) return <Spinner />;
  const { bal, threshold, commission, bonus, rows } = w.data;
  const dest = payoutTarget(student);
  const how = dest?.m === 'wallet' ? t('pm.walletOn') : 'InstaPay';
  const label = (r: { kind: string; note: string | null }) =>
    r.kind === 'payout' ? t('s.w.payout') : r.kind === 'bonus' ? t('s.w.bonus') : r.kind === 'adjustment' ? t('s.w.adjust') : t('s.w.earning', { no: r.note ?? '' });
  return (
    <div className="pad">
      <h1 className="h1">{t('s.w.title')}</h1>
      <div className="card wallet-hero">
        <span>{t('s.w.balance')}</span><b className="num">{egp(bal)}</b>
        <small>{!dest ? t('s.w.noAcc') : bal >= threshold ? t('s.w.due', { how }) : t('s.w.threshold', { how, n: threshold })}</small>
      </div>
      <div className="menu card">
        <MenuRow to="/s/settings" icon={dest?.m === 'wallet' ? '📱' : '🏦'} title={t('pm.rowT')}
          sub={dest ? `${dest.m === 'wallet' ? t('pm.wallet') : 'InstaPay'} • ${dest.v}` : t('pm.rowNone')} done={!!dest} />
      </div>
      {student?.verification === 'approved' && <WeekCard />}
      {student && <Level n={student.deliveries_count} />}
      <MenuRow onClick={() => setRef(true)} icon="🎁" title={t('rf.title')} sub={t('rf.short', { bonus: egp(bonus) })} />
      {ref && <Sheet onClose={() => setRef(false)} title={t('rf.title')}><ReferralCard /></Sheet>}
      <div className="sect"><h2>{t('s.w.moves')}</h2><span>{t('s.w.after', { n: commission })}</span></div>
      {!rows.length ? <Empty title={t('s.w.emptyT')}>{t('s.w.empty')}</Empty> : (
        <div className="card">
          {rows.map((r) => (
            <div className="kv" key={r.id}><span>{label(r)} • {when(r.created_at)}</span>
              <b className={`num ${r.amount > 0 ? 'ok' : ''}`}>{r.amount > 0 ? '+' : ''}{egp(r.amount)}</b></div>
          ))}
        </div>
      )}
      <p className="hint">{t('s.w.note')}</p>
    </div>
  );
}

/** Invite friends: the bonus climbs up the whole chain (amounts in the ops settings). */
function ReferralCard() {
  const toast = useToast();
  const r = useLive(() => api.myReferrals(), [], { tables: ['ledger'] });
  const [code, setCode] = useState('');
  const [saving, setSaving] = useState(false);
  if (r.error && !r.data) return <Empty title={t('c.error')}>{r.error}<button className="btn ghost small" onClick={r.reload}>{t('ae.retry')}</button></Empty>;
  if (!r.data) return <Spinner />;
  const x: Referrals = r.data;
  const link = `${window.location.origin}/signup/student?ref=${x.code}`;
  const msg = t('rf.msg', { code: x.code, url: link });
  const copy = async () => { try { await navigator.clipboard.writeText(link); toast(t('d.copied')); } catch { toast(t('d.copyFail'), 'bad'); } };
  const save = async () => {
    if (saving) return;
    setSaving(true);
    try { await api.setReferrer(code); toast(t('rf.setOk')); setCode(''); r.reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setSaving(false); }
  };
  return (
    <div className="referral">
      <p className="hint">{t('rf.rules', { min: x.min, bonus: egp(x.bonus), up: egp(x.upline) })}{x.max_depth > 0 ? ` ${t('rf.depth', { n: x.max_depth })}` : ` ${t('rf.open')}`}</p>
      <div className="ref-code num" dir="ltr">{x.code}</div>
      <div className="row gap wrap">
        <a className="btn primary small" target="_blank" rel="noreferrer" href={`https://wa.me/?text=${encodeURIComponent(msg)}`}>{t('rf.wa')}</a>
        <button className="btn ghost small" onClick={copy}>{t('rf.copy')}</button>
      </div>
      <div className="stats">
        <div className="stat"><b className="num">{x.direct_done}/{x.direct}</b><span>{t('rf.direct')}</span></div>
        <div className="stat"><b className="num">{x.network_done}/{x.network}</b><span>{t('rf.network')}</span></div>
        <div className="stat"><b className="num">{egp(x.earned)}</b><span>{t('rf.earned')}</span></div>
      </div>
      {x.referred_by && !x.my_rewarded && <p className="hint">{t('rf.mine', { name: x.referred_by, n: Math.max(0, x.min - x.my_progress), bonus: egp(x.bonus) })}</p>}
      {x.can_set && (
        <div className="row gap">
          <input className="inline-input" value={code} onChange={(e) => setCode(e.target.value.toUpperCase().slice(0, 8))} placeholder={t('rf.setPh')} dir="ltr" />
          <button className="btn ghost small" disabled={code.length < 4 || saving} onClick={save}>{t('rf.set')}</button>
        </div>
      )}
    </div>
  );
}

/* ============ حسابي ============ */
function Profile() {
  const { profile, student, refresh, signOut } = useAuth();
  const toast = useToast();
  const wa = useTeamWa();
  const [busy, setBusy] = useState<string | null>(null);
  if (!student || !profile) return <Spinner />;

  const upload = async (kind: 'id_doc_path' | 'selfie_path' | 'card_path', file?: File) => {
    if (!file) return;
    setBusy(kind);
    try {
      const path = await uploadImage('verification', `${student.id}/${kind.replace('_path', '')}.jpg`, file);
      const { error } = await supabase.from('student_profiles').update({ [kind]: path }).eq('id', student.id);
      if (error) throw error;
      toast(t('s.p.uploaded')); refresh();
    } catch (e) { toast(humanError(e), 'bad'); }
    finally { setBusy(null); }
  };
  const uploadAvatar = async (file?: File) => {
    if (!file) return;
    setBusy('avatar');
    try {
      const path = await uploadImage('avatars', `${student.id}/avatar-${Date.now()}.jpg`, file);
      const { error } = await supabase.from('student_profiles').update({ avatar_path: path }).eq('id', student.id);
      if (error) throw error;
      toast(t('s.p.avatarOk')); refresh();
    } catch (e) { toast(humanError(e), 'bad'); }
    finally { setBusy(null); }
  };
  const docs: { k: 'id_doc_path' | 'selfie_path' | 'card_path'; t: string }[] = [
    { k: 'id_doc_path', t: t('s.p.id') }, { k: 'selfie_path', t: t('s.p.selfie') }, { k: 'card_path', t: t('s.p.card') }];
  const nearby = student.match_mode === 'nearby';

  return (
    <div className="pad">
      <h1 className="h1">{t('s.p.title')}</h1>
      <div className="card row gap">
        <label className="av-edit" title={t('s.p.avatar')}>
          <Avatar path={student.avatar_path} name={profile.full_name} size={60} />
          <span>{busy === 'avatar' ? '...' : t('s.p.avatarBtn')}</span>
          <input type="file" accept="image/*" capture="user" onChange={(e) => uploadAvatar(e.target.files?.[0])} />
        </label>
        <div className="grow"><b>{profile.full_name}</b><div className="hint">{student.faculty} • {student.study_year} • {t('s.p.deliveries', { n: student.deliveries_count })}</div></div>
        {student.verification === 'approved' ? <Verified /> : <span className="pill tone-wait">{student.verification === 'rejected' ? t('s.p.rejected') : t('s.p.review')}</span>}
      </div>
      {!student.avatar_path && <p className="hint">{t('s.p.avatarNeed')}</p>}

      {student.verification !== 'approved' && (
        <>
          <div className="sect"><h2>{t('s.p.verify')}</h2><span>{t('s.p.verifySub')}</span></div>
          {student.rejection_reason && <p className="hint bad">{t('s.p.reason', { r: student.rejection_reason })}</p>}
          <div className="docs3">
            {docs.map((d) => (
              <label key={d.k} className={`doc ${student[d.k] ? 'has' : ''}`}>
                <span>{busy === d.k ? t('s.t.uploading') : student[d.k] ? '✓ ' + d.t : d.t}</span>
                <input type="file" accept="image/*" capture={d.k === 'selfie_path' ? 'user' : 'environment'} onChange={(e) => upload(d.k, e.target.files?.[0])} />
              </label>
            ))}
          </div>
        </>
      )}

      <div className="menu card">
        <MenuRow to="/s/route" icon={nearby ? '📍' : '🛣️'} title={t('s.m.route')}
          sub={nearby ? t('s.m.routeNear', { n: Number(student.route_radius_km).toFixed(1) })
            : hasRoute(student) ? `${student.route_a_label} ${t('c.arrow')} ${student.route_b_label}` : t('s.m.routeNone')}
          done={nearby || hasRoute(student)} />
        <MenuRow to="/s/about" icon="🙋" title={t('s.m.about')} sub={student.survey_at ? t('s.m.aboutDone') : t('s.m.aboutTodo')} done={!!student.survey_at} />
        <MenuRow to="/s/reviews" icon="⭐" title={t('rt.mineT')} sub={t('rt.mineS', { n: Number(student.rating_avg).toFixed(1) })} />
        <MenuRow to="/s/settings" icon="⚙️" title={t('s.m.settings')} sub={t('s.m.settingsS')} />
        {wa && <MenuRow href={waLink(wa, t('team.waMsg'))} icon="💬" title={t('team.wa')} sub={t('team.waSub')} />}
      </div>
      <button className="btn ghost" onClick={signOut}>{t('c.logout')}</button>
    </div>
  );
}

/** Where I work: along my daily route, or around wherever I am now. One map for both ends of the route. */
function MyRoute() {
  const { student, refresh } = useAuth();
  const toast = useToast();
  const nav = useNavigate();
  const [a, setA] = useState<Point | null>(student?.route_a_lat ? { lat: student.route_a_lat, lng: student.route_a_lng!, label: student.route_a_label || '' } : null);
  const [b, setB] = useState<Point | null>(student?.route_b_lat ? { lat: student.route_b_lat, lng: student.route_b_lng!, label: student.route_b_label || '' } : null);
  const [radius, setRadius] = useState(Number(student?.route_radius_km ?? 1.5));
  const [mode, setMode] = useState<MatchMode>(student?.match_mode ?? 'route');
  const [busy, setBusy] = useState(false);
  if (!student) return <Spinner />;

  const save = async () => {
    if (mode === 'route' && (!a || !b)) return toast(t('s.p.needBoth'), 'bad');
    setBusy(true);
    const patch: Record<string, unknown> = { match_mode: mode, route_radius_km: radius };
    let road = null;
    if (a && b) {
      // the real street route: orders along it show up for you (not just along a straight line)
      road = await roadRoute(a, b);
      Object.assign(patch, {
        route_a_label: a.label, route_a_lat: a.lat, route_a_lng: a.lng,
        route_b_label: b.label, route_b_lat: b.lat, route_b_lng: b.lng, route_path: road ? simplifyPath(road.coords) : null,
      });
    }
    const { error } = await supabase.from('student_profiles').update(patch).eq('id', student.id);
    setBusy(false);
    if (error) return toast(humanError(error), 'bad');
    toast(mode === 'route' && !road ? t('s.p.savedNoRoad') : t('s.p.saved'));
    await refresh(); nav(-1);
  };

  return (
    <div className="pad">
      <BackHead to="/s/profile" title={t('s.m.route')} />
      <div className="seg seg-full">
        <button type="button" aria-pressed={mode === 'route'} onClick={() => setMode('route')}>🛣️ {t('s.p.modeRoute')}</button>
        <button type="button" aria-pressed={mode === 'nearby'} onClick={() => setMode('nearby')}>📍 {t('s.p.modeNear')}</button>
      </div>
      <p className="hint">{t(mode === 'route' ? 's.p.modeRouteHint' : 's.p.modeNearHint')}</p>
      <label className="field">
        <span className="field-l">{t(mode === 'route' ? 's.p.radiusRoute' : 's.p.radiusNear')} <b className="num">{t('c.km', { n: radius.toFixed(1) })}</b></span>
        <input type="range" className="range" min={0.5} max={5} step={0.5} value={radius} onChange={(e) => setRadius(+e.target.value)} />
        <span className="range-l num"><span>{t('c.km', { n: '0.5' })}</span><span>{t('c.km', { n: '5' })}</span></span>
      </label>
      {mode === 'route' && (
        <>
          <div className="sect"><h2>{t('s.p.route')}</h2><span>{t('s.p.routeSub')}</span></div>
          <DualMapPicker a={a} b={b} onA={setA} onB={setB} labelA={t('s.p.fromShort')} labelB={t('s.p.toShort')} height={320} corridorKm={radius} />
        </>
      )}
      <div className="sticky-cta"><button className="btn primary" onClick={save} disabled={busy}>{busy ? '...' : t('c.save')}</button></div>
    </div>
  );
}

/** Settings: where my money goes, my weekly goal, language. */
function StudentSettings() {
  const { student, refresh } = useAuth();
  const toast = useToast();
  const [insta, setInsta] = useState(student?.payout_handle ?? '');
  const [wallet, setWallet] = useState(student?.payout_wallet ?? '');
  const [pm, setPm] = useState<PayMethod>(student?.payout_method ?? 'instapay');
  const [goal, setGoal] = useState(student?.weekly_goal ?? 300);
  const [busy, setBusy] = useState(false);
  if (!student) return <Spinner />;
  const i = insta.trim(), w = wallet.replace(/\D/g, '');
  const both = !!i && !!w;
  const save = async () => {
    if (w && !/^01\d{9}$/.test(w)) return toast(t('pm.badWallet'), 'bad');
    // only one filled: we pay to that one
    const method: PayMethod = both ? pm : w ? 'wallet' : 'instapay';
    setBusy(true);
    const { error } = await supabase.from('student_profiles')
      .update({ payout_handle: i || null, payout_wallet: w || null, payout_method: method, weekly_goal: Math.max(0, Math.round(goal || 0)) }).eq('id', student.id);
    setBusy(false);
    if (error) return toast(humanError(error), 'bad');
    setPm(method); toast(t('s.p.saved')); refresh();
  };
  return (
    <div className="pad">
      <BackHead to="/s/profile" title={t('s.m.settings')} />
      <div className="sect"><h2>{t('pm.studentQ')}</h2></div>
      <p className="hint">{t('pm.both')}</p>
      <Field label={`🏦 ${t('pm.instapayId')}`} hint={t('pm.instapayHint')}>
        <input value={insta} onChange={(e) => setInsta(e.target.value)} dir="ltr" placeholder="name@instapay" /></Field>
      <Field label={`📱 ${t('pm.walletNo')}`} hint={t('pm.walletHint')}>
        <input value={wallet} onChange={(e) => setWallet(e.target.value)} dir="ltr" inputMode="tel" maxLength={14} placeholder="01xxxxxxxxx" /></Field>
      {both && (
        <div className="field"><span className="field-l">{t('pm.prefQ')}</span>
          <div className="seg seg-full">
            <button type="button" aria-pressed={pm === 'instapay'} onClick={() => setPm('instapay')}>InstaPay</button>
            <button type="button" aria-pressed={pm === 'wallet'} onClick={() => setPm('wallet')}>{t('pm.wallet')}</button>
          </div>
        </div>
      )}
      <Field label={t('s.p.goal')} hint={t('s.p.goalHint')}><input type="number" inputMode="numeric" min={0} step={50} value={goal} onChange={(e) => setGoal(+e.target.value)} /></Field>
      <div className="field"><span className="field-l">{t('s.st.lang')}</span><LangToggle /></div>
      <button className="btn primary" onClick={save} disabled={busy}>{busy ? '...' : t('c.save')}</button>
    </div>
  );
}

/** "About you": the short survey the team uses to pick pilot students and plan areas/times. */
function About() {
  const { student, refresh } = useAuth();
  const toast = useToast();
  const nav = useNavigate();
  const lang = getLang();
  const [area, setArea] = useState(student?.home_area ?? '');
  const [times, setTimes] = useState<string[]>(student?.free_times ?? []);
  const [pref, setPref] = useState<WorkPref | ''>(student?.work_pref ?? '');
  const [pains, setPains] = useState(student?.pains ?? '');
  const [needs, setNeeds] = useState(student?.needs ?? '');
  const [busy, setBusy] = useState(false);
  if (!student) return <Spinner />;
  const flip = (k: string) => setTimes((x) => (x.includes(k) ? x.filter((y) => y !== k) : [...x, k]));
  const save = async () => {
    if (!area || !times.length || !pref) return toast(t('sv.need'), 'bad');
    setBusy(true);
    const { error } = await supabase.from('student_profiles').update({
      home_area: area, free_times: times, work_pref: pref, pains: pains.trim() || null, needs: needs.trim() || null,
      survey_at: new Date().toISOString(),
    }).eq('id', student.id);
    setBusy(false);
    if (error) return toast(humanError(error), 'bad');
    toast(t('sv.ok')); await refresh(); nav(-1);
  };
  return (
    <div className="pad">
      <BackHead to="/s/profile" title={t('s.m.about')} />
      <p className="hint">{t('sv.sub')}</p>
      <Field label={t('sv.area')}>
        <select value={area} onChange={(e) => setArea(e.target.value)}>
          <option value="">{t('sv.areaPick')}</option>
          {ALEX_AREAS.map((x) => <option key={x.ar} value={x.ar}>{lang === 'ar' ? x.ar : x.en}</option>)}
        </select>
      </Field>
      <div className="field"><span className="field-l">{t('sv.times')}</span>
        <div className="chips">{FREE_TIMES.map((k) => (
          <button type="button" key={k} className="chip" aria-pressed={times.includes(k)} onClick={() => flip(k)}>{t(`sv.t.${k}` as Key)}</button>
        ))}</div>
      </div>
      <div className="field"><span className="field-l">{t('sv.pref')}</span>
        <div className="chips">{(['route', 'nearby', 'both'] as WorkPref[]).map((k) => (
          <button type="button" key={k} className="chip" aria-pressed={pref === k} onClick={() => setPref(k)}>{t(`sv.p.${k}` as Key)}</button>
        ))}</div>
      </div>
      <Field label={t('sv.pains')}><textarea rows={3} value={pains} onChange={(e) => setPains(e.target.value)} placeholder={t('sv.painsPh')} /></Field>
      <Field label={t('sv.needs')}><textarea rows={3} value={needs} onChange={(e) => setNeeds(e.target.value)} placeholder={t('sv.needsPh')} /></Field>
      <button className="btn primary" onClick={save} disabled={busy}>{busy ? '...' : t('sv.save')}</button>
    </div>
  );
}

/** What senders and recipients said about me (no names; the team can hide an unfair one). */
function MyReviews() {
  const { student } = useAuth();
  const r = useLive(() => api.myReviews(), []);
  return (
    <div className="pad">
      <BackHead to="/s/profile" title={t('rt.mineT')} />
      {student && <div className="card wallet-hero"><span>{t('rt.avg')}</span><b className="num">★ {Number(student.rating_avg).toFixed(1)}</b><small>{t('rt.mineHint')}</small></div>}
      {r.error ? <Empty title={t('c.error')}>{r.error}</Empty> : <ReviewList items={r.data} empty={t('rt.none')} />}
    </div>
  );
}
