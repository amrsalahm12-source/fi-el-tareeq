import { useEffect, useMemo, useState } from 'react';
import { Link, Route, Routes, useLocation, useNavigate, useParams } from 'react-router-dom';
import { api, humanError, signedUrl } from '../../lib/api';
import { useAuth } from '../../lib/auth';
import { useLive } from '../../lib/hooks';
import { supabase } from '../../lib/supabase';
import { egp, eventText, firstName, km, sizeLabel, statusLabel, time, waLink, when } from '../../lib/format';
import { levelFor, t, useT, useTabTitle, type Key } from '../../i18n';
import type { PayMethod, Hero, Issue, IssueCategory, Order, OrderEvent, ParcelSize, Point, Quote, SavedPlace, SavedRecipient, Settings } from '../../lib/types';
import { BackHead, Chips, Empty, Field, MenuRow, MobileShell, RouteLine, Sheet, Spinner, StatusPill, Verified, useToast } from '../../components/ui';
import { useTeamWa } from '../../components/Team';
import { RatingBox, ReviewList } from '../../components/Rating';
import { Avatar } from '../../components/Avatar';
import { DualMapPicker, MapPicker, RouteMap } from '../../components/Maps';

/** Shared app for merchants (/m) and customers (/c). */
export default function SenderApp({ base }: { base: '/m' | '/c' }) {
  useTabTitle(base === '/m' ? 'tab.merchant' : 'tab.customer');
  return (
    <MobileShell nav={[
      { to: base, label: t('x.nav.orders'), icon: 'box', end: true },
      { to: `${base}/new`, label: t('x.nav.new'), icon: 'plus' },
      { to: `${base}/account`, label: base === '/m' ? t('x.nav.store') : t('x.nav.me'), icon: 'user' },
    ]}>
      <Routes>
        <Route index element={<Home base={base} />} />
        <Route path="new" element={<NewOrder base={base} />} />
        <Route path="o/:id" element={<OrderDetail base={base} />} />
        <Route path="account" element={<Account base={base} />} />
        <Route path="saved" element={<Saved base={base} />} />
      </Routes>
    </MobileShell>
  );
}

/** The message a merchant sends to the ops WhatsApp number; the team creates the order from it. */
function waOrderText(store: string, from: string) {
  return t('wa.template', { store, from });
}
const DONE: Order['status'][] = ['delivered', 'cancelled', 'expired'];

function Home({ base }: { base: string }) {
  const { profile, merchant } = useAuth();
  const nav = useNavigate();
  const settings = useLive(() => api.settings(), [], { every: 60000 });
  const orders = useLive(async () => {
    if (!profile?.id) return [] as Order[];
    await api.housekeepingSoon();   // late orders expire and get refunded even if nobody opened the dashboard
    const { data, error } = await supabase.from('orders').select('*').eq('creator_id', profile.id).order('created_at', { ascending: false }).limit(60);
    if (error) throw error;
    return data as Order[];
  }, [profile?.id], { tables: ['orders'] });
  const live = orders.data?.filter((o) => !DONE.includes(o.status)) ?? [];
  const past = orders.data?.filter((o) => DONE.includes(o.status)) ?? [];
  const [tab, setTab] = useState<'live' | 'past' | null>(null);
  const shown = tab ?? (live.length || !past.length ? 'live' : 'past');
  const isMerchant = profile?.role === 'merchant';
  const s = settings.data;
  const list = shown === 'live' ? live : past;

  return (
    <div className="pad">
      <p className="sub">{isMerchant ? merchant?.store_name : t('x.hiSub')}</p>
      <h1 className="h1">{t('x.hi', { name: firstName(profile?.full_name) })}</h1>
      {s?.weather_alert && <div className="card banner-storm"><b>{t('wx.bannerT')}</b><p>{s.weather_note || t('wx.senderDef', { km: s.alert_max_km, n: egp(s.alert_surcharge) })}</p></div>}
      {isMerchant && !merchant?.store_lat && (
        <div className="card banner-warn"><b>{t('m.setLocT')}</b><p>{t('m.setLoc')}</p><Link className="btn sun small" to={`${base}/account`}>{t('m.setLocBtn')}</Link></div>
      )}
      <Link to={`${base}/new`} className="btn sun big">{isMerchant ? t('m.new') : t('c.new')}</Link>
      {isMerchant && s?.ops_whatsapp && (
        <p className="center hint"><a target="_blank" rel="noreferrer"
          href={waLink(s.ops_whatsapp, waOrderText(merchant?.store_name || profile?.full_name || '', merchant?.store_label || ''))}>{t('x.waSmall')}</a></p>
      )}

      {orders.loading ? <Spinner /> : !orders.data?.length ? (
        <Empty title={isMerchant ? t('m.emptyT') : t('c.emptyT')}>{isMerchant ? t('m.empty') : t('c.empty')}</Empty>
      ) : (
        <>
          <div className="seg seg-full tabs2">
            <button type="button" aria-pressed={shown === 'live'} onClick={() => setTab('live')}>{t('x.tabLive', { n: live.length })}</button>
            <button type="button" aria-pressed={shown === 'past'} onClick={() => setTab('past')}>{t('x.tabPast', { n: past.length })}</button>
          </div>
          {!list.length ? <Empty title={shown === 'live' ? t('x.noLiveT') : t('x.noPastT')}>{shown === 'live' ? t('x.noLive') : ''}</Empty>
            : list.map((o) => (
              <div key={o.id} className="card order-row">
                <Link to={`${base}/o/${o.id}`} className="or-main">
                  <div className="row between"><b className="or-who">{o.recipient_name}</b><StatusPill status={o.status} /></div>
                  <RouteLine from={o.pickup_label} to={o.dropoff_label} />
                  <span className="meta"><span>{when(o.pickup_at)}</span><span className="num">{egp(o.price)}</span></span>
                </Link>
                {shown === 'past' && <button className="btn ghost small again" onClick={() => nav(`${base}/new`, { state: { again: o } })}>↻ {t('x.again')}</button>}
              </div>
            ))}
        </>
      )}
      <p className="hint">{isMerchant ? t('m.foot') : t('c.foot')}</p>
    </div>
  );
}

/* ============ طلب جديد (3 خطوات) ============ */
const quickTimes = () => {
  const now = new Date();
  const at = (h: number, m = 0, addDay = 0) => { const d = new Date(now); d.setDate(d.getDate() + addDay); d.setHours(h, m, 0, 0); return d; };
  const inH = (h: number) => { const d = new Date(now.getTime() + h * 3600e3); d.setMinutes(d.getMinutes() < 30 ? 30 : 60, 0, 0); return d; };
  return [
    { t: t('n.q1'), d: inH(1) }, { t: t('n.q2'), d: inH(2) },
    { t: t('n.q3'), d: at(18) }, { t: t('n.q4'), d: at(10, 0, 1) }, { t: t('n.q5'), d: at(14, 0, 1) },
  ].filter((x) => x.d.getTime() > now.getTime() + 20 * 60e3);
};
const toLocalInput = (d: Date) => new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 16);

function useSaved(ownerId?: string) {
  return useLive(async () => {
    if (!ownerId) return { recipients: [] as SavedRecipient[], places: [] as SavedPlace[] };
    const [r, p] = await Promise.all([
      supabase.from('saved_recipients').select('*').order('last_used_at', { ascending: false }).limit(60),
      supabase.from('saved_places').select('*').order('last_used_at', { ascending: false }).limit(20),
    ]);
    return { recipients: (r.data ?? []) as SavedRecipient[], places: (p.data ?? []) as SavedPlace[] };
  }, [ownerId]);
}

function NewOrder({ base }: { base: string }) {
  const { profile, merchant } = useAuth();
  const toast = useToast();
  const nav = useNavigate();
  const again = (useLocation().state as { again?: Order } | null)?.again;
  const isMerchant = profile?.role === 'merchant';
  const store: Point | null = merchant?.store_lat ? { lat: merchant.store_lat, lng: merchant.store_lng!, label: merchant.store_label || merchant.store_name || t('n.store') } : null;
  const saved = useSaved(profile?.id);

  const [step, setStep] = useState(0);
  const [pickup, setPickup] = useState<Point | null>(again ? { lat: again.pickup_lat, lng: again.pickup_lng, label: again.pickup_label } : isMerchant ? store : null);
  const [dropoff, setDropoff] = useState<Point | null>(again ? { lat: again.dropoff_lat, lng: again.dropoff_lng, label: again.dropoff_label } : null);
  const [rcv, setRcv] = useState({ name: again?.recipient_name ?? '', phone: again?.recipient_phone ?? '' });
  const [size, setSize] = useState<ParcelSize>(again?.size ?? 'small');
  const [contents, setContents] = useState(again?.contents ?? '');
  const [notes, setNotes] = useState(again?.notes ?? '');
  const [declared, setDeclared] = useState(again?.declared_value ? String(again.declared_value) : '');
  const [pickupAt, setPickupAt] = useState<Date | null>(null);
  const [exact, setExact] = useState(false);
  const [ok, setOk] = useState(false);
  const [ref, setRef] = useState('');
  const [method, setMethod] = useState<PayMethod>('instapay');
  const [quote, setQuote] = useState<Quote | null>(null);
  const [settings, setSettings] = useState<Settings | null>(null);
  const [busy, setBusy] = useState(false);
  const [filter, setFilter] = useState('');
  const times = useMemo(quickTimes, [step]); // eslint-disable-line react-hooks/exhaustive-deps
  const [quoteErr, setQuoteErr] = useState<string | null>(null);

  useEffect(() => { api.settings().then(setSettings).catch(() => {}); }, []);
  // the price always belongs to the CURRENT two points: cleared on every change, and a late answer for old points is ignored
  useEffect(() => {
    let alive = true;
    setQuote(null); setQuoteErr(null);
    if (pickup && dropoff) {
      api.quote(pickup, dropoff)
        .then((q) => { if (alive) setQuote(q); })
        .catch((e) => { if (alive) setQuoteErr((e as Error).message); });
    }
    return () => { alive = false; };
  }, [pickup?.lat, pickup?.lng, dropoff?.lat, dropoff?.lng]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { window.scrollTo({ top: 0 }); }, [step]);

  const phoneOk = /^01[0-9]{9}$/.test(rcv.phone);
  // same limits as the server (15 minutes to 7 days ahead), checked BEFORE the sender pays
  const timeProblem = (d: Date | null) => !d ? null
    : d.getTime() < Date.now() + 15 * 60e3 ? t('e.PICKUP_TOO_SOON')
    : d.getTime() > Date.now() + 7 * 864e5 ? t('e.PICKUP_TOO_FAR') : null;
  const valid = [
    !!pickup && !!dropoff && !!quote,
    rcv.name.trim().length > 1 && phoneOk && contents.trim().length > 1 && !!pickupAt && !timeProblem(pickupAt) && ok,
    !!quote && !(settings?.require_payment_confirmation && !ref.trim()),
  ];
  const submit = async () => {
    if (!pickup || !dropoff || !pickupAt || !quote) return;
    const late = timeProblem(pickupAt);
    if (late) { toast(late, 'bad'); setStep(1); return; }
    setBusy(true);
    try {
      const r = await api.createOrder({ pickup, dropoff, recipientName: rcv.name, recipientPhone: rcv.phone, size, contents, notes, pickupAt,
        paymentRef: ref, declaredValue: +declared || 0, paymentMethod: method });
      toast(t('n.created', { no: r.order_no }));
      nav(`${base}/o/${r.order_id}`, { replace: true });
    } catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  const pickRecipient = (r: SavedRecipient) => {
    setRcv({ name: r.name, phone: r.phone });
    if (r.lat && r.lng) setDropoff({ lat: r.lat, lng: r.lng, label: r.label || r.name });
  };
  const copyHandle = async () => {
    try { await navigator.clipboard.writeText((method === 'wallet' ? settings?.wallet_number : settings?.instapay_handle) ?? ''); toast(t('d.copied')); } catch { toast(t('d.copyFail'), 'bad'); }
  };
  const recips = (saved.data?.recipients ?? []).filter((r) => !filter || `${r.name} ${r.phone} ${r.label}`.includes(filter)).slice(0, 10);
  const places = (saved.data?.places ?? []).filter((p) => !pickup || p.label !== pickup.label).slice(0, 6);
  const cover = settings ? Math.min(settings.fund_max_cover, +declared > 0 ? +declared : settings.fund_undeclared_cover) : 0;

  const titles = [t('n2.t1'), t('n2.t2'), t('n2.t3')];
  return (
    <div className="pad wizard">
      <div className="wz-steps" aria-label={t('n2.step', { n: step + 1 })}>
        {titles.map((x, i) => <span key={i} className={i < step ? 'done' : i === step ? 'now' : ''}><i className="num">{i < step ? '✓' : i + 1}</i>{x}</span>)}
      </div>
      <h1 className="h1">{titles[step]}</h1>

      {step === 0 && (
        <>
          {!!recips.length && (
            <div className="saved">
              <span className="field-l">{isMerchant ? t('n2.savedM') : t('n2.savedC')}</span>
              {(saved.data!.recipients.length > 8) && <input className="inline-input" value={filter} onChange={(e) => setFilter(e.target.value)} placeholder={t('sv.search')} />}
              <div className="chips scroll">{recips.map((r) => (
                <button type="button" key={r.id} className="chip" aria-pressed={rcv.phone === r.phone} onClick={() => pickRecipient(r)}>{r.name}{r.label ? ` • ${r.label}` : ''}</button>
              ))}</div>
            </div>
          )}
          {places.length > 0 && (
            <div className="saved">
              <span className="field-l">{t('sv.places')}</span>
              <div className="chips scroll">{places.map((p) => (
                <button type="button" key={p.id} className="chip" onClick={() => setPickup({ lat: p.lat, lng: p.lng, label: p.label })}>{p.label}</button>
              ))}</div>
            </div>
          )}
          <DualMapPicker a={pickup} b={dropoff} onA={setPickup} onB={setDropoff} height={330}
            labelA={isMerchant && store ? t('n2.fromStore') : t('n2.from')} labelB={isMerchant ? t('n2.toM') : t('n2.to')}
            start={pickup && !dropoff ? 'b' : 'a'} />
          {isMerchant && store && <p className="hint">{t('n.storeHint')}</p>}
        </>
      )}

      {step === 1 && (
        <>
          <div className="two">
            <Field label={t('n.rcvName')}><input value={rcv.name} onChange={(e) => setRcv({ ...rcv, name: e.target.value })} autoComplete="off" /></Field>
            <Field label={t('n.rcvPhone')}><input inputMode="tel" dir="ltr" placeholder="01xxxxxxxxx" value={rcv.phone} onChange={(e) => setRcv({ ...rcv, phone: e.target.value.replace(/\D/g, '').slice(0, 11) })} /></Field>
          </div>
          {rcv.phone.length === 11 && !phoneOk && <p className="hint bad">{t('e.BAD_PHONE')}</p>}
          <p className="hint">{t('n.rcvHint')}</p>
          <Field label={t('n.contents')}><input value={contents} onChange={(e) => setContents(e.target.value)} placeholder={t('n.contentsPh')} /></Field>
          <div className="field"><span className="field-l">{t('n2.size')}</span>
            <Chips<ParcelSize> value={size} onChange={setSize} options={(['small', 'medium', 'large'] as ParcelSize[]).map((v) => ({ v, t: sizeLabel(v) }))} />
          </div>
          <div className="field"><span className="field-l">{t('n.when')}</span>
            <div className="chips">
              {times.map((x) => (
                <button type="button" key={x.t} className="chip" aria-pressed={!exact && pickupAt?.getTime() === x.d.getTime()} onClick={() => { setExact(false); setPickupAt(x.d); }}>{x.t}</button>
              ))}
              <button type="button" className="chip" aria-pressed={exact} onClick={() => { setExact(true); setPickupAt(null); }}>{t('n2.other')}</button>
            </div>
            {pickupAt && timeProblem(pickupAt) && <p className="hint bad">{timeProblem(pickupAt)}</p>}
            {exact && <input className="mt" type="datetime-local" value={pickupAt ? toLocalInput(pickupAt) : ''} min={toLocalInput(new Date(Date.now() + 20 * 60e3))}
              onChange={(e) => setPickupAt(e.target.value ? new Date(e.target.value) : null)} />}
          </div>
          <details className="more">
            <summary>{t('n2.extra')}</summary>
            <Field label={t('n.notes')}><input value={notes} onChange={(e) => setNotes(e.target.value)} placeholder={t('n.notesPh')} /></Field>
            <Field label={t('n.declared')} hint={settings ? t('n.declaredHint', { n: egp(cover), max: egp(settings.fund_max_cover) }) : undefined}>
              <input type="number" inputMode="numeric" min={0} value={declared} onChange={(e) => setDeclared(e.target.value)} placeholder="0" />
            </Field>
          </details>
          <label className="check"><input type="checkbox" checked={ok} onChange={(e) => setOk(e.target.checked)} />{t('n.check')}</label>
        </>
      )}

      {step === 2 && pickup && dropoff && pickupAt && (
        <>
          <div className="card summary">
            <RouteLine from={pickup.label} to={dropoff.label} />
            <p className="hint">{rcv.name} • <span dir="ltr">{rcv.phone}</span> • {contents} ({sizeLabel(size)}) • {when(pickupAt.toISOString())}</p>
            <button type="button" className="linkbtn" onClick={() => setStep(0)}>{t('n2.edit')}</button>
          </div>
          {settings?.weather_alert && <div className="card banner-storm"><b>{t('wx.bannerT')}</b><p>{t('wx.priceNote', { n: egp(settings.alert_surcharge) })}</p></div>}
          {settings && (
            <div className="card paybox">
              <span className="sub">{t('n2.fee')}</span>
              <b className="num pay-amt">{quote ? egp(quote.price) : '...'}</b>
              {quote && <span className="hint">{t('n.price', { d: km(quote.distance_km) })}</span>}
              {settings.wallet_number && (
                <div className="seg seg-full pay-methods">
                  <button type="button" aria-pressed={method === 'instapay'} onClick={() => setMethod('instapay')}>InstaPay</button>
                  <button type="button" aria-pressed={method === 'wallet'} onClick={() => setMethod('wallet')}>{t('pm.wallet')}</button>
                </div>
              )}
              <p className="sub">{method === 'wallet' ? t('pm.payWallet') : t('n2.payT')}</p>
              <div className="pay-handle"><code dir="ltr">{method === 'wallet' ? settings.wallet_number : settings.instapay_handle}</code><button type="button" className="btn ghost small" onClick={copyHandle}>{t('n2.copy')}</button></div>
              <Field label={settings.require_payment_confirmation ? t('n.ref') : t('n2.refOpt')} hint={method === 'wallet' ? t('pm.refWallet') : t('n.refHint')}>
                <input value={ref} onChange={(e) => setRef(e.target.value)} dir="ltr" />
              </Field>
            </div>
          )}
        </>
      )}

      <div className="wz-bar">
        <div className="wz-price">{quote ? <><small>{t('n2.fee')}</small><b className="num">{egp(quote.price)}</b></>
          : quoteErr ? <small className="bad">{quoteErr}</small>
          : pickup && dropoff ? <small>{t('n2.pricing')}</small> : <small>{t('n2.noPrice')}</small>}</div>
        {step > 0 && <button className="btn ghost" onClick={() => setStep(step - 1)}>{t('c.back')}</button>}
        {step < 2 ? <button className="btn primary" disabled={!valid[step]} onClick={() => setStep(step + 1)}>{t('c.next')}</button>
          : <button className="btn primary" disabled={busy || !valid[2]} onClick={submit}>{busy ? '...' : t('n.submit')}</button>}
      </div>
    </div>
  );
}

/* ============ تفاصيل طلب ============ */

function OrderDetail({ base }: { base: string }) {
  const { id = '' } = useParams();
  const toast = useToast();
  const nav = useNavigate();
  const d = useLive(async () => {
    const { data: o, error } = await supabase.from('orders').select('*').eq('id', id).maybeSingle();
    if (error) throw error;
    if (!o) throw new Error(t('d.notFound'));
    const order = o as Order;
    const [secret, events, photo] = await Promise.all([
      api.orderSecret(id).catch(() => null),
      api.events(id),
      signedUrl('parcels', order.pickup_photo_path),
    ]);
    return { order, secret, events: events as OrderEvent[], photo };
  }, [id], { tables: ['orders', 'order_events'] });
  const [busyCancel, setBusyCancel] = useState(false);

  if (d.loading) return <Spinner />;
  if (!d.data) return <div className="pad"><Empty title={t('d.notFound')}>{d.error}</Empty></div>;
  const { order: o, secret, events, photo } = d.data;
  const trackUrl = secret ? `${window.location.origin}/t/${secret.tracking_token}` : '';
  const closed = ['cancelled', 'expired'].includes(o.status);
  const moving = ['accepted', 'picked_up'].includes(o.status);

  const cancel = async () => {
    if (busyCancel || !window.confirm(t('d.cancelQ'))) return;
    setBusyCancel(true);
    try { await api.cancelOrder(o.id, t('d.cancelReason')); toast(t('d.cancelled')); d.reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusyCancel(false); }
  };
  const copy = async () => {
    try { await navigator.clipboard.writeText(trackUrl); toast(t('d.copied')); } catch { toast(t('d.copyFail'), 'bad'); }
  };

  return (
    <div className="pad">
      <BackHead to={base} title={statusLabel(o.status)} />
      <p className="status-line">{t(`d.now.${o.status}` as Key, { when: when(o.pickup_at) })}</p>
      <p className="sub num">{t('d.meta', { no: o.order_no, when: when(o.created_at) })}</p>

      {o.student_id && ['accepted', 'picked_up', 'delivered'].includes(o.status) && <HeroCard o={o} />}

      {secret && !closed && o.status !== 'delivered' && (
        <div className="card share">
          <b>{t('d.shareT')}</b>
          <p className="hint">{t('d.shareHint', { code: secret.delivery_code })}</p>
          <div className="row gap wrap">
            <a className="btn primary small" target="_blank" rel="noreferrer" href={waLink(o.recipient_phone, t('d.waMsg', { name: o.recipient_name, sender: o.sender_name, url: trackUrl }))}>{t('d.wa')}</a>
            <button className="btn ghost small" onClick={copy}>{t('d.copy')}</button>
          </div>
        </div>
      )}
      {o.status === 'accepted' && <p className="hint">{t('d.handover')}</p>}

      {o.student_id && (moving || o.status === 'delivered')
        ? <LiveTrip o={o} />
        : <RouteMap a={{ lat: o.pickup_lat, lng: o.pickup_lng }} b={{ lat: o.dropoff_lat, lng: o.dropoff_lng }} height={180} />}
      <RouteLine from={o.pickup_label} to={o.dropoff_label} />

      {o.status === 'delivered' && (
        <RatingBox title={t('d.rate')} load={() => api.myRating(o.id)} save={(r) => api.rateAsSender(o.id, r)} />
      )}

      <div className="card kvs">
        <div><span>{t('d.price')}</span><b className="num">{egp(o.price)}</b></div>
        {o.surcharge > 0 && <div><span>{t('wx.surcharge')}</span><b className="num">{egp(o.surcharge)}</b></div>}
        <div><span>{t('n.rcv')}</span><b>{o.recipient_name} • <span dir="ltr">{o.recipient_phone}</span></b></div>
        <div><span>{t('n.parcel')}</span><b>{o.contents} • {sizeLabel(o.size)}</b></div>
        <div><span>{t('n.when')}</span><b>{when(o.pickup_at)}</b></div>
        {o.declared_value > 0 && <div><span>{t('n.declaredShort')}</span><b className="num">{egp(o.declared_value)}</b></div>}
      </div>

      {photo && <details className="more"><summary>{t('d.photo')}</summary><img src={photo} alt={t('d.photo')} className="parcel-photo" /></details>}

      <OrderIssues o={o} />

      <details className="more">
        <summary>{t('d.log')} ({events.length})</summary>
        <div className="card feed">{events.map((e) => <div key={e.id}><time className="num">{time(e.created_at)}</time><span>{eventText(e, o.price)}</span></div>)}</div>
      </details>

      {DONE.includes(o.status) && <button className="btn ghost" onClick={() => nav(`${base}/new`, { state: { again: o } })}>↻ {t('x.again')}</button>}
      {['awaiting_payment', 'waiting', 'requested'].includes(o.status) && <button className="btn ghost danger" onClick={cancel} disabled={busyCancel}>{t('d.cancel')}</button>}
    </div>
  );
}

/** Pickup → dropoff on the streets + where the hero is now + the trip so far. */
function LiveTrip({ o }: { o: Order }) {
  const active = ['accepted', 'picked_up'].includes(o.status);
  const tr = useLive(() => api.trail(o.id), [o.id, o.status], { every: active ? 20000 : undefined, tables: active ? ['order_tracks'] : [] });
  const pts = useMemo(() => (tr.data ?? []).slice().reverse(), [tr.data]);
  const last = active ? pts[pts.length - 1] : undefined;
  const fresh = last && Date.now() - new Date(last.created_at).getTime() < 5 * 60e3;
  return (
    <>
      <RouteMap a={{ lat: o.pickup_lat, lng: o.pickup_lng }} b={{ lat: o.dropoff_lat, lng: o.dropoff_lng }} height={210}
        live={last ? { lat: last.lat, lng: last.lng } : null} trail={pts.map((p) => [p.lat, p.lng] as [number, number])} />
      {active && (
        <p className={`hint live-cap ${fresh ? 'on' : ''}`}>
          {last ? <>{fresh && <span className="dot-live" />}{t('loc.seen', { t: time(last.created_at) })}</> : t('loc.waiting')}
        </p>
      )}
    </>
  );
}

/** Who is carrying the parcel: photo, name, level, faculty and year, and a phone number while the order is running. */
function HeroCard({ o }: { o: Order }) {
  const h = useLive(() => api.hero(o.id), [o.id, o.status, o.student_id]);
  if (!h.data) return null;
  const x: Hero = h.data;
  const lvl = levelFor(x.deliveries_count);
  return (
    <div className="card hero-card">
      <div className="row gap">
        <Avatar path={x.avatar_path} name={x.full_name} size={60} />
        <div className="grow">
          <b>{x.full_name}</b> {x.verified && <Verified />}
          <div className="hint">{lvl.icon} {lvl.name} • ★ {Number(x.rating_avg).toFixed(1)} • {t('hc.deliveries', { n: x.deliveries_count })}</div>
          <div className="hint">{[x.faculty, x.study_year, x.university].filter(Boolean).join(' • ')}</div>
        </div>
      </div>
      {o.status === 'accepted' && <p className="hint">{t('d.coming', { when: when(o.pickup_at) })}</p>}
      {x.phone && (
        <div className="row gap wrap">
          <a className="btn primary small" href={`tel:${x.phone}`}>{t('hc.call')}</a>
          <a className="btn ghost small" target="_blank" rel="noreferrer" href={waLink(x.phone, t('hc.waMsg', { name: firstName(x.full_name), no: o.order_no }))}>{t('hc.wa')}</a>
          <span className="hint num" dir="ltr">{x.phone}</span>
        </div>
      )}
      <HeroReviewsBox orderId={o.id} />
    </div>
  );
}

/** What earlier customers said about this hero (no names). */
function HeroReviewsBox({ orderId }: { orderId: string }) {
  const r = useLive(() => api.heroReviews(orderId), [orderId]);
  if (!r.data?.length) return null;
  return <details className="more"><summary>{t('rt.others', { n: r.data.length })}</summary><ReviewList items={r.data} /></details>;
}

const SENDER_CATS: IssueCategory[] = ['late', 'damaged', 'lost', 'behavior', 'payment', 'other'];

function OrderIssues({ o }: { o: Order }) {
  const toast = useToast();
  const list = useLive(async () => {
    const { data, error } = await supabase.from('issues').select('*').eq('order_id', o.id).order('created_at', { ascending: false });
    if (error) throw error;
    return data as Issue[];
  }, [o.id], { tables: ['issues'] });
  const [open, setOpen] = useState(false);
  const [cat, setCat] = useState<IssueCategory>('late');
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  if (['awaiting_payment', 'cancelled', 'expired'].includes(o.status) && !list.data?.length) return null;
  const send = async () => {
    setBusy(true);
    try { await api.reportIssue(o.id, note, cat); toast(t('is.sent')); setOpen(false); setNote(''); list.reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };
  return (
    <>
      {!!list.data?.length && (
        <div className="card">
          <b>{t('is.mine')}</b>
          {list.data.map((i) => (
            <div className="kv" key={i.id}>
              <span>{t(`is.cat.${i.category}` as Key)}{i.note ? `: ${i.note}` : ''}{i.resolution ? <><br /><small>{t('is.reply', { r: i.resolution })}</small></> : null}</span>
              <span className={`pill tone-${i.status === 'resolved' ? 'done' : i.status === 'rejected' ? 'off' : 'wait'}`}>{t(`is.st.${i.status}` as Key)}</span>
            </div>
          ))}
        </div>
      )}
      <button className="btn ghost" onClick={() => setOpen(true)}>{t('is.report')}</button>
      {open && (
        <Sheet onClose={() => setOpen(false)} title={t('is.report')}>
          <Chips<IssueCategory> value={cat} onChange={setCat} options={SENDER_CATS.map((v) => ({ v, t: t(`is.cat.${v}` as Key) }))} />
          <Field label={t('is.note')}><input value={note} onChange={(e) => setNote(e.target.value)} placeholder={t('is.notePh')} /></Field>
          <p className="hint">{t('is.fundHint')}</p>
          <button className="btn primary" disabled={busy} onClick={send}>{t('is.send')}</button>
        </Sheet>
      )}
    </>
  );
}

/* ============ الحساب / المحل ============ */
function Account({ base }: { base: string }) {
  const { profile, merchant, refresh, signOut } = useAuth();
  const toast = useToast();
  const wa = useTeamWa();
  const { lang, setLang } = useT();
  const [name, setName] = useState(merchant?.store_name ?? '');
  const [loc, setLoc] = useState<Point | null>(merchant?.store_lat ? { lat: merchant.store_lat, lng: merchant.store_lng!, label: merchant.store_label || '' } : null);
  const [busy, setBusy] = useState(false);
  const saved = useSaved(profile?.id);
  const save = async () => {
    if (!merchant) return;
    setBusy(true);
    const { error } = await supabase.from('merchant_profiles').update({ store_name: name, store_label: loc?.label, store_lat: loc?.lat, store_lng: loc?.lng }).eq('id', merchant.id);
    setBusy(false);
    if (error) return toast(humanError(error), 'bad');
    toast(t('c.saved')); refresh();
  };
  const n = (saved.data?.recipients.length ?? 0) + (saved.data?.places.length ?? 0);
  return (
    <div className="pad">
      <h1 className="h1">{merchant ? t('a.store') : t('a.me')}</h1>
      <div className="card row gap"><div className="av">{firstName(profile?.full_name).slice(0, 1)}</div>
        <div className="grow"><b>{profile?.full_name}</b><div className="hint" dir="ltr">{profile?.phone}</div></div></div>
      {merchant && (
        <section className="card">
          <Field label={t('a.storeName')}><input value={name} onChange={(e) => setName(e.target.value)} /></Field>
          <p className="field-l">{t('a.storeLoc')}</p>
          <MapPicker value={loc} onChange={setLoc} kind="start" height={220} />
          <button className="btn primary" onClick={save} disabled={busy}>{t('c.save')}</button>
        </section>
      )}
      <div className="menu card">
        <MenuRow to={`${base}/saved`} icon="📇" title={merchant ? t('a.savedM') : t('a.savedC')} sub={n ? t('a.savedN', { n }) : t('a.savedNone')} />
        <MenuRow onClick={() => setLang(lang === 'ar' ? 'en' : 'ar')} icon="🌐" title={t('s.st.lang')} sub={lang === 'ar' ? 'English' : 'العربية'} />
        {wa && <MenuRow href={waLink(wa, t('team.waMsg'))} icon="💬" title={t('team.wa')} sub={t('team.waSub')} />}
      </div>
      <button className="btn ghost" onClick={signOut}>{t('c.logout')}</button>
    </div>
  );
}

/** My saved customers and pickup places (they fill in by themselves from past orders). */
function Saved({ base }: { base: string }) {
  const { profile, merchant } = useAuth();
  const toast = useToast();
  const saved = useSaved(profile?.id);
  const [q, setQ] = useState('');
  const remove = async (table: 'saved_recipients' | 'saved_places', id: number) => {
    const { error } = await supabase.from(table).delete().eq('id', id);
    if (error) return toast(humanError(error), 'bad');
    saved.reload();
  };
  const recips = (saved.data?.recipients ?? []).filter((r) => !q || `${r.name} ${r.phone} ${r.label ?? ''}`.includes(q));
  return (
    <div className="pad">
      <BackHead to={`${base}/account`} title={merchant ? t('a.savedM') : t('a.savedC')} />
      <p className="hint">{t('a.savedHint')}</p>
      {saved.loading ? <Spinner /> : (
        <>
          <div className="sect"><h2>{t('sv.recipients')}</h2><span>{saved.data?.recipients.length ?? 0}</span></div>
          {(saved.data?.recipients.length ?? 0) > 6 && <input className="inline-input full" value={q} onChange={(e) => setQ(e.target.value)} placeholder={t('sv.search')} />}
          {!recips.length ? <Empty title={t('a.savedNone')} /> : (
            <div className="card">{recips.map((r) => (
              <div className="kv" key={r.id}><span><b>{r.name}</b> • <span dir="ltr">{r.phone}</span>{r.label ? ` • ${r.label}` : ''}</span>
                <button className="linkbtn" onClick={() => remove('saved_recipients', r.id)}>{t('sv.del')}</button></div>
            ))}</div>
          )}
          {!!saved.data?.places.length && (
            <>
              <div className="sect"><h2>{t('sv.places')}</h2><span>{saved.data.places.length}</span></div>
              <div className="card">{saved.data.places.map((p) => (
                <div className="kv" key={p.id}><span>{p.label}</span><button className="linkbtn" onClick={() => remove('saved_places', p.id)}>{t('sv.del')}</button></div>
              ))}</div>
            </>
          )}
        </>
      )}
    </div>
  );
}
