// Small helpers shared by the core. Nothing here touches the page.

/** A UUID v4. `crypto.randomUUID` needs HTTPS, and Paperloft is usually plain HTTP on a private network. */
export function uuid() {
  const b = crypto.getRandomValues(new Uint8Array(16));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = [...b].map((x) => x.toString(16).padStart(2, '0')).join('');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

export const now = () => new Date().toISOString();
export const trimEnd = (s) => s.replace(/[ \t]+$/, '');
export const trim = (s) => s.replace(/^[ \t]+|[ \t]+$/g, '');
export const clamp = (v, lo, hi) => Math.min(Math.max(v, lo), hi);
export const isBlank = (s) => /^[ \t\n]*$/.test(s);
