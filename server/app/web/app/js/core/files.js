// Links to uploaded files: nsfile://<id> (CONTRACT §3, §6.6).
import { trim, trimEnd } from './util.js';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export function fileId(url) {
  const t = trim(url);
  if (!t.toLowerCase().startsWith('nsfile://')) return null;
  const id = t.slice(9).toLowerCase();
  return UUID.test(id) ? id : null;
}

/** The PDF in a line that is nothing but `[📄 name.pdf](nsfile://<id>)`. */
export function pdfInLine(line) {
  if (!line.startsWith('[')) return null;
  const t = trimEnd(line);
  const mid = t.indexOf('](');
  if (!t.endsWith(')') || mid < 0) return null;
  const label = t.slice(1, mid);
  const id = fileId(t.slice(mid + 2, -1));
  if (!id || label.includes(']')) return null;
  return { name: trim(label.replaceAll('📄', '')) || 'PDF', id };
}

/** `![alt](url)` on its own line. */
export function imageInLine(line) {
  const t = trimEnd(line);
  const mid = t.indexOf('](');
  if (!t.startsWith('![') || !t.endsWith(')') || mid < 0) return null;
  const alt = t.slice(2, mid);
  const url = t.slice(mid + 2, -1);
  if (alt.includes(']') || !url || /[) ]/.test(url)) return null;
  return { alt, url };
}

/** The address the browser can load for an image or file link, or null when it is not a safe one. */
export function mediaSrc(url) {
  const id = fileId(url);
  if (id) return `/api/v1/files/${id}`;
  return /^https?:\/\/[^\s/]/i.test(url) ? url : null;
}
