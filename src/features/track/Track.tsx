import { useMemo, useState } from 'react';
import { useParams } from 'react-router-dom';
import { api } from '../../lib/api';
import { useLive } from '../../lib/hooks';
import { time, when } from '../../lib/format';
import { Chips, Empty, Field, Logo, RouteLine, Sheet, Spinner, Stepper, Verified, useToast } from '../../components/ui';
import { RouteMap } from '../../components/Maps';
import { RatingBox, ReviewList } from '../../components/Rating';
import { LangToggle, levelFor, t, useTabTitle, type Key } from '../../i18n';
import type { IssueCategory } from '../../lib/types';

const RCV_CATS: IssueCategory[] = ['late', 'damaged', 'behavior', 'other'];

/** Public page the recipient opens from WhatsApp. No account, no app install. */
export default function Track() {
  const { token = '' } = useParams();
  const toast = useToast();
  useTabTitle('tab.track');
  const tr = useLive(() => api.tracking(token), [token], { every: 12000 });
  const moving = tr.data?.status === 'picked_up';
  const trail = useLive(() => (moving ? api.trackingTrail(token) : Promise.resolve([])), [token, moving], { every: moving ? 12000 : undefined });
  const pts = useMemo(() => (trail.data ?? []).slice().reverse(), [trail.data]);
  const [busy, setBusy] = useState(false);
  const [issue, setIssue] = useState(false);
  const [cat, setCat] = useState<IssueCategory>('late');
  const [note, setNote] = useState('');

  if (tr.loading) return <Spinner />;
  // no network ≠ bad link: offer a retry instead of saying the link is wrong
  if (tr.error && !tr.data) return <div className="pad"><Empty title={t('c.error')}>{t('e.network')}<button className="btn ghost small" onClick={tr.reload}>{t('ae.retry')}</button></Empty></div>;
  const o = tr.data;
  if (!o) return <div className="pad"><Empty title={t('tr.badT')}>{t('tr.bad')}</Empty></div>;

  const head = o.status === 'delivered' ? t('tr.delivered') : o.status === 'picked_up' ? t('tr.onWay')
    : o.status === 'cancelled' ? t('tr.cancelled') : o.status === 'expired' ? t('tr.expired') : t('tr.preparing');
  const cur = { awaiting_payment: 0, waiting: 1, requested: 1, accepted: 2, picked_up: 3, delivered: 5, cancelled: 0, expired: 0 }[o.status];
  const live = o.hero_lat && o.hero_lng ? { lat: o.hero_lat, lng: o.hero_lng } : null;
  const lvl = o.student_deliveries !== null ? levelFor(o.student_deliveries) : null;

  const report = async () => {
    setBusy(true);
    try { await api.reportIssueByToken(token, cat, note); toast(t('is.sent')); setIssue(false); setNote(''); tr.reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };

  return (
    <div className="track">
      <header className="track-head">
        <div className="row gap"><Logo kind="lockup" tone="white" h={28} /><span className="hint light grow">{t('tr.eyebrow', { no: o.order_no })}</span><LangToggle light /></div>
        <h1>{head}</h1>
        <RouteLine from={o.pickup_label} to={o.dropoff_label} light />
      </header>
      <div className="pad">
        {o.delivery_code && (
          <div className="card center">
            <p className="sub">{t('tr.code')}</p>
            <div className="bigcode num">{o.delivery_code.split('').map((c, i) => <span key={i}>{c}</span>)}</div>
          </div>
        )}
        {o.status === 'delivered' && (
          <RatingBox title={t('tr.rate', { name: o.student_first_name })} load={() => api.ratingByToken(token)} save={(r) => api.rateByToken(token, r)} />
        )}
        {o.student_first_name && (
          <div className="card row gap"><div className="av">{o.student_first_name.slice(0, 1)}</div>
            <div className="grow"><b>{o.student_first_name}</b>
              <div className="hint">{[lvl ? `${lvl.icon} ${lvl.name}` : '', o.student_faculty].filter(Boolean).join(' • ') || t('tr.verified')}</div></div><Verified /></div>
        )}
        {o.student_first_name && <HeroReviews token={token} />}
        <RouteMap a={{ lat: o.pickup_lat, lng: o.pickup_lng }} b={{ lat: o.dropoff_lat, lng: o.dropoff_lng }} height={200}
          live={live} trail={pts.map((p) => [p.lat, p.lng] as [number, number])} />
        {moving && <p className="hint live-cap on">{live && o.hero_seen_at ? <><span className="dot-live" />{t('loc.seen', { t: time(o.hero_seen_at) })}</> : t('loc.waiting')}</p>}
        <div className="card">
          <Stepper current={cur} steps={[
            { title: t('tr.s1'), sub: t('tr.s1s', { sender: o.sender_name }) },
            { title: t('tr.s2'), sub: t('tr.s2s', { when: when(o.pickup_at) }) },
            { title: t('tr.s3'), sub: o.accepted_at ? time(o.accepted_at) : undefined },
            { title: t('tr.s4'), sub: o.picked_up_at ? time(o.picked_up_at) : undefined },
            { title: t('tr.s5'), sub: o.delivered_at ? time(o.delivered_at) : undefined },
          ]} />
        </div>
        <p className="hint">{t('tr.late')}</p>
        {o.open_issue ? <p className="hint">{t('is.rcvOpen')}</p>
          : !['cancelled', 'expired', 'awaiting_payment'].includes(o.status) && <button className="btn ghost" onClick={() => setIssue(true)}>{t('is.rcvBtn')}</button>}
        {issue && (
          <Sheet onClose={() => setIssue(false)} title={t('is.rcvBtn')}>
            <Chips<IssueCategory> value={cat} onChange={setCat} options={RCV_CATS.map((v) => ({ v, t: t(`is.cat.${v}` as Key) }))} />
            <Field label={t('is.note')}><input value={note} onChange={(e) => setNote(e.target.value)} placeholder={t('is.notePh')} /></Field>
            <button className="btn primary" disabled={busy} onClick={report}>{t('is.send')}</button>
          </Sheet>
        )}
      </div>
    </div>
  );
}

/** What earlier customers said about this hero (no names). */
function HeroReviews({ token }: { token: string }) {
  const r = useLive(() => api.heroReviewsByToken(token), [token]);
  if (!r.data?.length) return null;
  return <details className="card more reviews-card"><summary>{t('rt.others', { n: r.data.length })}</summary><ReviewList items={r.data} /></details>;
}
