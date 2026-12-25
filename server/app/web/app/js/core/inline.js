// Inline Markdown: finds the styled spans in a block's text and never changes the text itself, so
// what the user typed always round-trips. A port of InlineMarkdown.swift; offsets are UTF-16.

export const COLORS = ['gray', 'brown', 'orange', 'yellow', 'green', 'blue', 'purple', 'pink', 'red'];
const MAX_DEPTH = 6;
const isSpace = (c) => c === ' ' || c === '\t' || c === '\n' || c === '\r';

/** `.red .bg-yellow` → { text, bg }, or null when any part is unknown. */
export function parseClasses(inner) {
  const tokens = inner.split(' ').filter(Boolean);
  if (!tokens.length || tokens.length > 2) return null;
  let text = null;
  let bg = null;
  for (const t of tokens) {
    const m = /^\.(bg-)?([a-z]+)$/.exec(t);
    if (!m || !COLORS.includes(m[2])) return null;
    if (m[1]) { if (bg) return null; bg = m[2]; } else { if (text) return null; text = m[2]; }
  }
  return { text, bg };
}

const classes = (text, bg) => [text && `.${text}`, bg && `.bg-${bg}`].filter(Boolean).join(' ');

export function pageIdFromUrl(url) {
  const m = /^page:\/\/(.*?)\/*$/i.exec(url);
  return m && m[1] ? m[1].toLowerCase() : null;
}

export const pageLink = (title, id) => `[${title.replaceAll('[', '(').replaceAll(']', ')') || 'Untitled'}](page://${id})`;

/**
 * Every styled span, outer before inner: { kind, open: [a, b], close: [a, b], url?, text?, bg? }.
 * kind: bold italic strike code link color. `[open[1], close[0])` is the content.
 */
export function spans(s) {
  const out = [];

  const run = (ch, i, hi) => { let n = 0; while (i + n < hi && s[i + n] === ch) n += 1; return n; };

  const codeEnd = (i, hi) => {
    const n = run('`', i, hi);
    for (let j = i + n; j < hi;) {
      if (s[j] !== '`') { j += 1; continue; }
      const m = run('`', j, hi);
      if (m === n) return { open: n, closeStart: j, end: j + n };
      j += m;
    }
    return null;
  };

  const closingBracket = (i, hi) => {
    let depth = 1;
    for (let j = i + 1; j < hi;) {
      const c = s[j];
      if (c === '\\') { j += 2; continue; }
      if (c === '`') { const code = codeEnd(j, hi); if (code) { j = code.end; continue; } }
      if (c === '[') depth += 1;
      if (c === ']') { depth -= 1; if (!depth) return j; }
      j += 1;
    }
    return -1;
  };

  const linkAt = (i, rb, hi) => {
    if (rb < 0 || s[rb + 1] !== '(' || rb + 1 >= hi) return null;
    let depth = 1;
    let k = rb + 2;
    for (; k < hi; k += 1) {
      if (s[k] === '\n') return null;
      if (s[k] === '(') depth += 1;
      if (s[k] === ')') { depth -= 1; if (!depth) break; }
    }
    if (k >= hi || depth) return null;
    const url = s.slice(rb + 2, k).trim().split(' ')[0];
    return url ? { end: k + 1, url } : null;
  };

  const colorAt = (i, rb, hi) => {
    if (rb <= i + 1 || rb + 1 >= hi || s[rb + 1] !== '{') return null;
    let k = rb + 2;
    while (k < hi && s[k] !== '}' && s[k] !== '\n' && k - rb < 40) k += 1;
    if (k >= hi || s[k] !== '}') return null;
    const c = parseClasses(s.slice(rb + 2, k));
    return c && { end: k + 1, ...c };
  };

  const closer = (ch, length, from, hi) => {
    for (let j = from; j < hi;) {
      const c = s[j];
      if (c === '\\') { j += 2; continue; }
      if (c === '`') { const code = codeEnd(j, hi); if (code) { j = code.end; continue; } }
      if (c !== ch) { j += 1; continue; }
      const m = run(ch, j, hi);
      if (j > from && !isSpace(s[j - 1])) {
        if (length === 1) {
          if (m % 2 === 1) return [j + m - 1, j + m];
        } else if (m >= length) return [j + m - length, j + m];
      }
      j += m;
    }
    return null;
  };

  const emit = (kind, open, close, extra) => out.push({ kind, open, close, ...extra });

  const walk = (lo, hi, depth) => {
    if (depth > MAX_DEPTH) return;
    for (let i = lo; i < hi;) {
      const c = s[i];
      if (c === '\\') { i += 2; continue; }
      if (c === '`') {
        const code = codeEnd(i, hi);
        if (code) { emit('code', [i, i + code.open], [code.closeStart, code.end]); i = code.end; } else i += run('`', i, hi);
        continue;
      }
      if (c === '[') {
        const rb = closingBracket(i, hi);
        const link = linkAt(i, rb, hi);
        const color = link ? null : colorAt(i, rb, hi);
        const hit = link ?? color;
        if (!hit) { i += 1; continue; }
        if (link) emit('link', [i, i + 1], [rb, link.end], { url: link.url });
        else emit('color', [i, i + 1], [rb, color.end], { text: color.text, bg: color.bg });
        walk(i + 1, rb, depth + 1);
        i = hit.end;
        continue;
      }
      if (c === '=' || c === '~') {
        const n = run(c, i, hi);
        const opens = (c === '=' ? n === 2 : n >= 2) && i + 2 < hi && !isSpace(s[i + 2]);
        const cl = opens ? closer(c, 2, i + 2, hi) : null;
        if (!cl) { i += n; continue; }
        if (c === '=') emit('color', [i, i + 2], cl, { text: null, bg: 'yellow' }); else emit('strike', [i, i + 2], cl);
        walk(i + 2, cl[0], depth + 1);
        i = cl[1];
        continue;
      }
      if (c === '*') {
        const n = run('*', i, hi);
        if (i + n >= hi || isSpace(s[i + n])) { i += n; continue; }
        let cl = n >= 3 ? closer('*', 3, i + 3, hi) : null;
        if (cl) { // ***text***: italic around bold
          emit('italic', [i, i + 1], [cl[1] - 1, cl[1]]);
          emit('bold', [i + 1, i + 3], [cl[0], cl[0] + 2]);
          walk(i + 3, cl[0], depth + 1);
          i = cl[1];
          continue;
        }
        cl = n >= 2 ? closer('*', 2, i + 2, hi) : null;
        if (cl) { emit('bold', [i, i + 2], cl); walk(i + 2, cl[0], depth + 1); i = cl[1]; continue; }
        cl = closer('*', 1, i + 1, hi);
        if (cl) { emit('italic', [i, i + 1], cl); walk(i + 1, cl[0], depth + 1); i = cl[1]; continue; }
        i += n;
        continue;
      }
      i += 1;
    }
  };
  walk(0, s.length, 0);
  return out;
}

/** The text as it is read, without markers. */
export function plainText(s) {
  const cut = spans(s).flatMap((x) => [x.open, x.close]).sort((a, b) => b[0] - a[0]);
  for (const [a, b] of cut) s = s.slice(0, a) + s.slice(b);
  return s;
}

// --- formatting a selection: all return { text, sel: [start, end] } ---------------------------

const MARKER = { bold: '**', italic: '*', code: '`', strike: '~~' };

function trimmed(text, [a, b]) {
  let x = a;
  let y = b;
  while (x < y && isSpace(text[x])) x += 1;
  while (y > x && isSpace(text[y - 1])) y -= 1;
  return [x, y];
}

/** The innermost span `match` accepts that holds the caret, or the whole selection. */
function spanAt(text, [a, b], match) {
  return spans(text).filter(match).findLast(({ open, close }) => (a === b
    ? close[0] > open[1] && a >= open[1] && a <= close[0]
    : a >= open[0] && b <= close[1]));
}

export const activeStyles = (text, sel) => {
  const on = new Set();
  for (const kind of ['bold', 'italic', 'strike', 'code', 'link']) if (spanAt(text, sel, (x) => x.kind === kind)) on.add(kind);
  const color = spanAt(text, sel, (x) => x.kind === 'color');
  if (color?.bg) on.add('highlight');
  return { on, color };
};

export function toggleStyle(text, sel, kind) {
  const [a, b] = sel;
  const hit = spanAt(text, sel, (x) => x.kind === kind);
  if (hit) {
    const inner = text.slice(hit.open[1], hit.close[0]);
    const out = text.slice(0, hit.open[0]) + inner + text.slice(hit.close[1]);
    const at = hit.open[0];
    return { text: out, sel: a === b ? [at + Math.max(0, a - hit.open[1]), at + Math.max(0, a - hit.open[1])] : [at, at + inner.length] };
  }
  const m = MARKER[kind];
  if (a === b) return { text: text.slice(0, a) + m + m + text.slice(a), sel: [a + m.length, a + m.length] };
  let [x, y] = trimmed(text, sel); // spaces stay outside: `** a **` would not render
  if (x === y) [x, y] = sel;
  return { text: text.slice(0, x) + m + text.slice(x, y) + m + text.slice(y), sel: [x + m.length, y + m.length] };
}

/** Sets, changes or (url === '') removes the link on the selection. */
export function setLink(text, sel, url, label) {
  const hit = spanAt(text, sel, (x) => x.kind === 'link');
  const [a, b] = hit ? [hit.open[0], hit.close[1]] : sel;
  const inner = label ?? (hit ? text.slice(hit.open[1], hit.close[0]) : text.slice(a, b));
  const shown = inner || url;
  const put = url ? `[${shown}](${url.replaceAll(' ', '%20')})` : inner;
  const start = a + (url ? 1 : 0);
  return { text: text.slice(0, a) + put + text.slice(b), sel: [start, start + (url ? shown : inner).length], end: a + put.length };
}

export const linkAtSelection = (text, sel) => spanAt(text, sel, (x) => x.kind === 'link') ?? null;

/** Colors the selection's text or background; null removes that color. */
export function setColor(text, sel, color, background) {
  const hit = spanAt(text, sel, (x) => x.kind === 'color');
  if (hit) {
    const t = background ? hit.text : color;
    const bg = background ? color : hit.bg;
    const inner = text.slice(hit.open[1], hit.close[0]);
    let put = `[${inner}]{${classes(t, bg)}}`;
    let lead = 1;
    if (!t && !bg) { put = inner; lead = 0; } else if (!t && bg === 'yellow' && text.slice(...hit.open) === '==') { put = `==${inner}==`; lead = 2; }
    const at = hit.open[0] + lead;
    return { text: text.slice(0, hit.open[0]) + put + text.slice(hit.close[1]), sel: [at, at + inner.length] };
  }
  const [x, y] = trimmed(text, sel);
  if (!color || x === y) return { text, sel };
  const cls = background ? classes(null, color) : classes(color, null);
  return { text: `${text.slice(0, x)}[${text.slice(x, y)}]{${cls}}${text.slice(y)}`, sel: [x + 1, y + 1] };
}

export function toggleHighlight(text, sel) {
  if (spanAt(text, sel, (x) => x.kind === 'color' && x.bg)) return setColor(text, sel, null, true);
  const [a, b] = sel;
  if (a === b) return { text: `${text.slice(0, a)}====${text.slice(a)}`, sel: [a + 2, a + 2] };
  let [x, y] = trimmed(text, sel);
  if (x === y) [x, y] = sel;
  return { text: `${text.slice(0, x)}==${text.slice(x, y)}==${text.slice(y)}`, sel: [x + 2, y + 2] };
}

/** Splits at a caret: spans it falls inside are closed in the first half and reopened in the second. */
export function splitText(text, offset) {
  let at = Math.max(0, Math.min(offset, text.length));
  const all = spans(text);
  for (let moved = true, n = 0; moved && n < 16; n += 1) { // keep out of the markers themselves
    moved = false;
    for (const { open, close } of all) {
      if (at > open[0] && at <= open[1]) { at = open[0]; moved = true; } else if (at >= close[0] && at < close[1]) { at = close[1]; moved = true; }
    }
  }
  const around = all.filter(({ open, close }) => at > open[1] && at < close[0]);
  const head = text.slice(0, at);
  const tail = text.slice(at);
  if (!around.length) return [head, tail];
  const [, h, trailing] = /^([\s\S]*?)([ \t]*)$/.exec(head);
  const [, leading, t] = /^([ \t]*)([\s\S]*)$/.exec(tail);
  return [
    h + around.toReversed().map((x) => text.slice(...x.close)).join('') + trailing,
    leading + around.map((x) => text.slice(...x.open)).join('') + t,
  ];
}
