import { useEffect, useState } from 'react';
import { useLive } from '../lib/hooks';
import { when } from '../lib/format';
import { t, type Key } from '../i18n';
import { RATING_TAGS, type MyRating, type RatingInput, type Review } from '../lib/types';
import { Spinner, Stars, useToast } from './ui';

export const tagLabel = (k: string) => { const key = `rt.tag.${k}` as Key; const v = t(key); return v === key ? k : v; };

/**
 * Rate the hero: stars + quick good/bad picks + an optional comment.
 * Shows what was already sent (no more "back to zero"), and can be edited for 24 hours after delivery.
 */
export function RatingBox({ title, load, save }: { title: string; load: () => Promise<MyRating | null>; save: (r: RatingInput) => Promise<void> }) {
  const toast = useToast();
  const cur = useLive(load, []);
  const [stars, setStars] = useState(0);
  const [tags, setTags] = useState<string[]>([]);
  const [comment, setComment] = useState('');
  const [busy, setBusy] = useState(false);
  const [editing, setEditing] = useState(false);

  useEffect(() => {
    const r = cur.data;
    if (r) { setStars(r.stars); setTags(r.tags ?? []); setComment(r.comment ?? ''); }
  }, [cur.data]);

  if (cur.loading) return <div className="card"><Spinner /></div>;
  const saved = cur.data;
  const locked = !!saved && !saved.editable;
  const open = !saved || editing;
  const flip = (k: string) => setTags((x) => (x.includes(k) ? x.filter((y) => y !== k) : [...x, k]));
  const send = async () => {
    if (!stars || busy) return;
    setBusy(true);
    try { await save({ stars, comment: comment.trim(), tags }); toast(t('rt.saved')); setEditing(false); cur.reload(); }
    catch (e) { toast((e as Error).message, 'bad'); }
    finally { setBusy(false); }
  };

  if (!open) {
    return (
      <div className="card rating-box">
        <b>{t('rt.yours')}</b>
        <Stars value={saved!.stars} />
        {!!saved!.tags?.length && <div className="chips small">{saved!.tags!.map((k) => <span key={k} className="chip static">{tagLabel(k)}</span>)}</div>}
        {saved!.comment && <p className="review-text">“{saved!.comment}”</p>}
        {locked ? <p className="hint">{t('rt.locked')}</p>
          : <button className="btn ghost small" onClick={() => setEditing(true)}>{t('rt.edit')}</button>}
      </div>
    );
  }
  const goodSide = stars >= 4 || stars === 0;
  return (
    <div className="card rating-box">
      <b>{title}</b>
      <Stars value={stars} onChange={setStars} />
      {stars > 0 && (
        <>
          <p className="hint">{goodSide ? t('rt.goodQ') : t('rt.badQ')}</p>
          <div className="chips small">
            {(goodSide ? RATING_TAGS.good : RATING_TAGS.bad).map((k) => (
              <button type="button" key={k} className="chip" aria-pressed={tags.includes(k)} onClick={() => flip(k)}>{tagLabel(k)}</button>
            ))}
          </div>
          <textarea className="inline-input" rows={2} maxLength={300} value={comment} onChange={(e) => setComment(e.target.value)} placeholder={t('rt.commentPh')} />
          <p className="hint">{t('rt.note')}</p>
        </>
      )}
      <div className="row gap">
        <button className="btn primary" disabled={!stars || busy} onClick={send}>{busy ? '...' : saved ? t('rt.update') : t('rt.send')}</button>
        {saved && <button className="btn ghost" onClick={() => setEditing(false)}>{t('c.cancel')}</button>}
      </div>
    </div>
  );
}

/** What people said about a hero, without names. */
export function ReviewList({ items, empty }: { items: Review[] | null | undefined; empty?: string }) {
  if (!items) return <Spinner />;
  if (!items.length) return empty ? <p className="hint">{empty}</p> : null;
  return (
    <div className="reviews">
      {items.map((r, i) => (
        <div className="review" key={i}>
          <div className="row between"><Stars value={r.stars} /><span className="hint">{when(r.created_at)}</span></div>
          {!!r.tags?.length && <div className="chips small">{r.tags.map((k) => <span key={k} className="chip static">{tagLabel(k)}</span>)}</div>}
          {r.comment && <p className="review-text">“{r.comment}”</p>}
        </div>
      ))}
    </div>
  );
}
