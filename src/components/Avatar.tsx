import { useEffect, useState } from 'react';
import { signedUrl } from '../lib/api';

/** Round profile photo from the private "avatars" bucket; falls back to the first letter of the name. */
export function Avatar({ path, name, size = 42, className = '' }: { path?: string | null; name?: string | null; size?: number; className?: string }) {
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => {
    let alive = true;
    setUrl(null);
    if (path) signedUrl('avatars', path, 3600).then((u) => { if (alive) setUrl(u); });
    return () => { alive = false; };
  }, [path]);
  const style = { width: size, height: size, fontSize: Math.round(size * 0.4) };
  return url
    ? <img className={`av av-img ${className}`} src={url} alt={name ?? ''} style={style} />
    : <div className={`av ${className}`} style={style}>{(name || '').trim().slice(0, 1)}</div>;
}
