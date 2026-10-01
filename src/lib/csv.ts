/** Download rows as a CSV that Excel opens correctly (UTF-8 with BOM, so Arabic shows right). */
export function downloadCsv(name: string, rows: Record<string, unknown>[], headers?: Record<string, string>) {
  const keys = rows.length ? Array.from(rows.reduce((s, r) => { Object.keys(r).forEach((k) => s.add(k)); return s; }, new Set<string>())) : Object.keys(headers ?? {});
  const cell = (v: unknown) => {
    if (v === null || v === undefined) return '';
    const s = Array.isArray(v) ? v.join(' | ') : typeof v === 'object' ? JSON.stringify(v) : String(v);
    // guard against spreadsheet formulas in user-written text
    const safe = /^[=+\-@]/.test(s) && !/^-?\d/.test(s) ? `'${s}` : s;
    return /[",\n\r]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe;
  };
  const head = keys.map((k) => cell(headers?.[k] ?? k)).join(',');
  const body = rows.map((r) => keys.map((k) => cell(r[k])).join(',')).join('\r\n');
  const blob = new Blob(['﻿' + head + '\r\n' + body], { type: 'text/csv;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url; a.download = name.endsWith('.csv') ? name : `${name}.csv`;
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}
