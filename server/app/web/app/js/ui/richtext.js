// Inline Markdown on screen. `paint` fills an editable element whose text stays exactly the source:
// the markers (`**`, `](url)`…) are there but hidden, and show while the caret touches their span.
// `renderInline` draws the same text read-only, with real links.
import { h } from './dom.js';
import { spans, pageIdFromUrl } from '../core/inline.js';
import { fileId } from '../core/files.js';

function classFor(s) {
  switch (s.kind) {
    case 'link': return pageIdFromUrl(s.url) ? 'ln pg' : 'ln';
    case 'color': return [s.text && `c-${s.text}`, s.bg && `bg-${s.bg}`].filter(Boolean).join(' ');
    default: return `s-${s.kind}`;
  }
}

/** Cuts the text at every span edge: [{ from, to, cls, marker: span index or -1, url }]. */
function pieces(text, all) {
  const cuts = new Set([0, text.length]);
  for (const s of all) for (const n of [...s.open, ...s.close]) cuts.add(n);
  const at = [...cuts].sort((a, b) => a - b);
  const out = [];
  for (let i = 0; i + 1 < at.length; i += 1) {
    const [from, to] = [at[i], at[i + 1]];
    const cls = [];
    let marker = -1;
    let url = null;
    all.forEach((s, n) => {
      if (from >= s.open[1] && to <= s.close[0]) { cls.push(classFor(s)); if (s.kind === 'link') url = s.url; } else if ((from >= s.open[0] && to <= s.open[1]) || (from >= s.close[0] && to <= s.close[1])) marker = n;
    });
    out.push({ from, to, cls: cls.join(' '), marker, url });
  }
  return out;
}

export function paint(el, text, { plain = false } = {}) {
  const all = plain ? [] : spans(text);
  el.spanList = all;
  if (!all.length) {
    if (el.childNodes.length !== 1 || el.firstChild.nodeType !== 3 || el.firstChild.data !== text) el.textContent = text;
  } else {
    el.replaceChildren(...pieces(text, all).map((p) => {
      const t = text.slice(p.from, p.to);
      if (p.marker >= 0) return h('span.mk', { data: { s: p.marker } }, t);
      return p.cls ? h('span', { class: p.cls, data: p.url ? { url: p.url } : {} }, t) : document.createTextNode(t);
    }));
  }
  if (text.endsWith('\n')) el.append(document.createElement('br')); // gives the last empty line a height
  el.classList.toggle('empty', text === '');
}

/** Shows the markers of the spans the selection touches and hides the rest. */
export function reveal(el, sel) {
  if (!el.spanList?.length) return;
  for (const m of el.querySelectorAll('.mk')) {
    const s = el.spanList[m.dataset.s];
    m.classList.toggle('on', Boolean(sel && s && sel[1] >= s.open[0] && sel[0] <= s.close[1]));
  }
}

export const hasMarkup = (el) => Boolean(el.spanList?.length);

/** Read-only inline Markdown: plain nodes and safe links. */
export function renderInline(text) {
  const all = spans(text);
  return pieces(text, all).filter((p) => p.marker < 0 && p.to > p.from).map((p) => {
    const t = text.slice(p.from, p.to);
    if (p.url) return linkNode(p.url, t, p.cls);
    return p.cls ? h('span', { class: p.cls }, t) : document.createTextNode(t);
  });
}

function linkNode(url, text, cls) {
  const page = pageIdFromUrl(url);
  if (page) return h('a', { class: cls, href: `#/p/${page}` }, text);
  const file = fileId(url);
  const href = file ? `/api/v1/files/${file}` : /^(https?:|mailto:|tel:)/i.test(url) ? url : null;
  return href ? h('a', { class: cls, href, target: '_blank', rel: 'noopener noreferrer' }, text) : h('span', { class: cls }, text);
}

// --- caret <-> source offsets ----------------------------------------------------------------

function offsetOf(el, node, off) {
  const r = document.createRange();
  r.selectNodeContents(el);
  r.setEnd(node, off);
  return r.toString().length;
}

/** The selection inside `el` as [start, end] in its text, or null when it is elsewhere. */
export function selectionIn(el) {
  const s = getSelection();
  if (!s.rangeCount || !el.contains(s.anchorNode) || !el.contains(s.focusNode)) return null;
  const a = offsetOf(el, s.anchorNode, s.anchorOffset);
  const b = s.isCollapsed ? a : offsetOf(el, s.focusNode, s.focusOffset);
  return a <= b ? [a, b] : [b, a];
}

function nodeAt(el, offset) {
  const walk = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  let left = offset;
  let last = null;
  for (let n = walk.nextNode(); n; n = walk.nextNode()) {
    if (left <= n.length) {
      // At an edge, stay out of a hidden marker when the next node can hold the caret instead.
      const hidden = n.parentElement.classList.contains('mk') && !n.parentElement.classList.contains('on');
      if (!(hidden && left === n.length && walk.nextNode())) return [n, left];
      return [walk.currentNode, 0];
    }
    left -= n.length;
    last = n;
  }
  return last ? [last, last.length] : [el, 0];
}

export function select(el, [from, to = from]) {
  if (document.activeElement !== el) el.focus({ preventScroll: true });
  reveal(el, [from, to]);
  const s = getSelection();
  const [a, ao] = nodeAt(el, from);
  const [b, bo] = from === to ? [a, ao] : nodeAt(el, to);
  s.setBaseAndExtent(a, ao, b, bo);
}

const letters = new Intl.Segmenter();
/** The place one written character before or after `at`: an emoji or an accented letter is one step. */
export function step(text, at, dir) {
  if (dir > 0) { const [next] = letters.segment(text.slice(at, at + 40)); return at + (next?.segment.length ?? 0); }
  const from = Math.max(0, at - 40);
  return at - ([...letters.segment(text.slice(from, at))].at(-1)?.segment.length ?? 0);
}

/** Where the caret (or the selection's end) is on screen. */
export function caretRect(el) {
  const s = getSelection();
  if (s.rangeCount && el.contains(s.focusNode)) {
    const r = document.createRange();
    r.setStart(s.focusNode, s.focusOffset);
    const rects = r.getClientRects();
    if (rects.length) return rects[rects.length - 1];
  }
  const box = el.getBoundingClientRect();
  const style = getComputedStyle(el);
  const line = parseFloat(style.lineHeight) || 24;
  const last = el.textContent.endsWith('\n') || !el.textContent;
  const top = last ? box.bottom - parseFloat(style.paddingBottom) - line : box.top + parseFloat(style.paddingTop);
  return new DOMRect(box.left + parseFloat(style.paddingLeft), top, 0, line);
}

/** Is the caret on the element's first or last line? */
export function onEdgeLine(el, up) {
  const c = caretRect(el);
  const box = el.getBoundingClientRect();
  const style = getComputedStyle(el);
  const half = (parseFloat(style.lineHeight) || 24) * 0.7;
  return up ? c.top - box.top - parseFloat(style.paddingTop) < half : box.bottom - parseFloat(style.paddingBottom) - c.bottom < half;
}

/** Puts the caret in `el` at the horizontal place `x`, on its first or last line. */
export function enterFrom(el, x, top) {
  el.focus({ preventScroll: true });
  const box = el.getBoundingClientRect();
  const style = getComputedStyle(el);
  const line = parseFloat(style.lineHeight) || 24;
  const y = top ? box.top + parseFloat(style.paddingTop) + line / 2 : box.bottom - parseFloat(style.paddingBottom) - line / 2;
  const n = el.textContent.length;
  const hit = document.caretPositionFromPoint?.(x, y) ?? rangePoint(document.caretRangeFromPoint?.(x, y));
  if (hit && el.contains(hit.offsetNode)) select(el, [offsetOf(el, hit.offsetNode, hit.offset)]);
  else select(el, [top ? 0 : n]);
}

const rangePoint = (r) => (r ? { offsetNode: r.startContainer, offset: r.startOffset } : null);

export function editable(el, on = true) {
  if (!on) { el.removeAttribute('contenteditable'); return; }
  el.setAttribute('contenteditable', 'plaintext-only');
  if (el.contentEditable !== 'plaintext-only') el.setAttribute('contenteditable', 'true');
}
