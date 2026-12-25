// The Markdown subset of CONTRACT §3 as a flat list of blocks, and back, byte for byte.
// A port of Markdown.swift; docs/fixtures/markdown holds the shared round-trip tests.
import { trim, trimEnd, isBlank, uuid } from './util.js';
import { imageInLine, pdfInLine } from './files.js';
import { widthsInLine } from './table.js';

export const MAX_INDENT = 8;
export const CALLOUTS = ['NOTE', 'TIP', 'IMPORTANT', 'WARNING', 'CAUTION'];

const LIST = new Set(['bullet', 'numbered', 'todo']);
const RAW = new Set(['code', 'divider', 'image', 'pdf', 'table']);
export const isList = (b) => LIST.has(b.type);
/** The block's text is inline Markdown (as opposed to code, a table…). */
export const hasInline = (b) => !RAW.has(b.type);
export const isEmptyParagraph = (b) => b.type === 'paragraph' && isBlank(b.text);

/**
 * type: paragraph heading bullet numbered todo quote callout code divider image pdf table.
 * Extra fields: level (heading), checked (todo), tone (callout), lang (code), indent and
 * blankBefore (list items: the source had a blank line between this item and the one above).
 */
export function block(type = 'paragraph', text = '', extra = {}) {
  const b = { id: uuid(), type, text, ...extra };
  if (LIST.has(type)) { b.indent ??= 0; b.blankBefore ??= false; }
  return b;
}

export function parse(source) {
  const s = source.replace(/\r\n?/g, '\n');
  if (!s) return [];
  const lines = s.split('\n');
  if (lines.at(-1) === '') lines.pop();

  const blocks = [];
  let stack = []; // leading spaces of each open list item
  let sawBlank = false;
  let i = 0;
  const blank = (l) => /^[ \t]*$/.test(l);

  while (i < lines.length) {
    const line = lines[i];
    if (blank(line)) { sawBlank = true; i += 1; continue; }
    const gap = sawBlank;
    const afterList = blocks.length > 0 && isList(blocks.at(-1));
    sawBlank = false;

    const fence = fenceOpen(line);
    if (fence) {
      stack = [];
      const body = [];
      i += 1;
      while (i < lines.length) {
        if (isFenceClose(lines[i], fence.count)) { i += 1; break; }
        body.push(lines[i]);
        i += 1;
      }
      blocks.push(block('code', body.join('\n'), { lang: fence.lang }));
      continue;
    }

    const h = heading(line);
    if (h) { stack = []; blocks.push(block('heading', h.text, { level: h.level })); i += 1; continue; }
    if (isDivider(line)) { stack = []; blocks.push(block('divider')); i += 1; continue; }

    const item = listItem(line);
    if (item) {
      while (stack.length && item.spaces <= stack.at(-1)) stack.pop();
      const indent = Math.min(stack.length, MAX_INDENT);
      stack.push(item.spaces);
      const text = [item.text];
      i += 1;
      while (i < lines.length) { // indented continuation lines
        const l = lines[i];
        if (blank(l) || startsBlock(l, false)) break;
        const lead = leadingSpaces(l);
        if (lead <= item.spaces) break;
        const own = item.spaces + (item.number === null ? 2 : String(item.number).length + 2);
        text.push(dropColumns(l, Math.min(lead, own)));
        i += 1;
      }
      const b = block(item.type, text.join('\n'), { indent, blankBefore: gap && afterList });
      if (item.type === 'todo') b.checked = item.checked;
      blocks.push(b);
      continue;
    }
    stack = [];

    if (line.startsWith('>')) {
      const q = [];
      while (i < lines.length && lines[i].startsWith('>')) { q.push(lines[i].slice(1).replace(/^ /, '')); i += 1; }
      const tone = calloutTone(q[0]);
      blocks.push(tone ? block('callout', q.slice(1).join('\n'), { tone }) : block('quote', q.join('\n')));
      continue;
    }

    if (imageInLine(line)) { blocks.push(block('image', trimEnd(line))); i += 1; continue; }
    if (pdfInLine(line) && (i + 1 >= lines.length || blank(lines[i + 1]))) {
      blocks.push(block('pdf', trimEnd(line)));
      i += 1;
      continue;
    }

    if (line.startsWith('|')) {
      const rows = [];
      while (i < lines.length && lines[i].startsWith('|')) { rows.push(trimEnd(lines[i])); i += 1; }
      if (i < lines.length && widthsInLine(lines[i])) { rows.push(trimEnd(lines[i])); i += 1; }
      blocks.push(block('table', rows.join('\n')));
      continue;
    }

    const p = [line];
    i += 1;
    while (i < lines.length && !blank(lines[i]) && !startsBlock(lines[i], true)) { p.push(lines[i]); i += 1; }
    blocks.push(block('paragraph', p.join('\n')));
  }
  return blocks;
}

export function serialize(blocks) {
  let out = '';
  let prevList = false;
  let prevDepth = -1;
  let counters = [];
  let widths = []; // child offset contributed by each open ancestor
  let first = true;
  for (const b of blocks) {
    if (isEmptyParagraph(b)) continue;
    const list = isList(b);
    if (!first) out += prevList && list && !b.blankBefore ? '\n' : '\n\n';
    first = false;
    if (list) {
      const depth = Math.max(0, Math.min(b.indent, prevList ? prevDepth + 1 : 0, MAX_INDENT));
      counters.length = Math.min(counters.length, depth + 1);
      widths.length = Math.min(widths.length, depth);
      while (counters.length <= depth) counters.push(0);
      const pad = ' '.repeat(widths.reduce((a, w) => a + w, 0));
      prevDepth = depth;
      let marker = '-';
      let child = 2;
      if (b.type === 'numbered') {
        if (b.blankBefore && prevList) counters[depth] = 0;
        counters[depth] += 1;
        marker = `${counters[depth]}.`;
        child = marker.length + 1;
      } else {
        counters[depth] = 0;
        if (b.type === 'todo') marker = b.checked ? '- [x]' : '- [ ]';
      }
      widths.push(child);
      const [head, ...rest] = b.text.split('\n');
      out += pad + marker + trimEnd(head ? ` ${head}` : '');
      for (const l of rest) out += `\n${trimEnd(l ? pad + ' '.repeat(child) + l : '')}`;
    } else {
      counters = [];
      widths = [];
      prevDepth = -1;
      out += render(b);
    }
    prevList = list;
  }
  return out ? `${out}\n` : '';
}

const quoted = (text) => text.split('\n').map((l) => (l ? trimEnd(`> ${l}`) : '>')).join('\n');

function render(b) {
  switch (b.type) {
    case 'heading': {
      const hashes = '#'.repeat(Math.max(1, Math.min(3, b.level)));
      const t = trimEnd(b.text.replaceAll('\n', ' '));
      return t ? `${hashes} ${t}` : hashes;
    }
    case 'quote': return quoted(b.text);
    case 'callout': return `> [!${b.tone}]${isBlank(b.text) ? '' : `\n${quoted(b.text)}`}`;
    case 'code': {
      let longest = 0;
      for (const l of b.text.split('\n')) {
        const n = /^`*/.exec(l)[0].length;
        if (n >= 3) longest = Math.max(longest, n);
      }
      const fence = '`'.repeat(Math.max(3, longest + 1));
      return `${fence}${b.lang ?? ''}\n${b.text ? `${b.text}\n` : ''}${fence}`;
    }
    case 'divider': return '---';
    default: return b.text.split('\n').map(trimEnd).join('\n');
  }
}

/** The number shown beside each numbered item (null for other blocks), by the serializer's rule. */
export function numberLabels(blocks) {
  let counters = [];
  let prevList = false;
  let prevDepth = -1;
  return blocks.map((b) => {
    if (isEmptyParagraph(b)) return null; // not written, so it does not break the numbering
    if (!isList(b)) { counters = []; prevList = false; prevDepth = -1; return null; }
    const depth = Math.max(0, Math.min(b.indent, prevList ? prevDepth + 1 : 0, MAX_INDENT));
    counters.length = Math.min(counters.length, depth + 1);
    while (counters.length <= depth) counters.push(0);
    let label = null;
    if (b.type === 'numbered') {
      if (b.blankBefore && prevList) counters[depth] = 0;
      counters[depth] += 1;
      label = counters[depth];
    } else counters[depth] = 0;
    prevList = true;
    prevDepth = depth;
    return label;
  });
}

// --- line classification ---------------------------------------------------------------------

function fenceOpen(line) {
  const m = /^(`{3,})([^`]*)$/.exec(line);
  return m ? { count: m[1].length, lang: trim(m[2]) } : null;
}

const isFenceClose = (line, count) => {
  const t = trimEnd(line);
  return t.length >= count && /^`+$/.test(t);
};

function heading(line) {
  const m = /^(#{1,3})(?: (.*))?$/.exec(line);
  return m ? { level: m[1].length, text: m[2] ?? '' } : null;
}

const isDivider = (line) => trimEnd(line) === '---';

function leadingSpaces(line) {
  let n = 0;
  for (const ch of line) {
    if (ch === ' ') n += 1; else if (ch === '\t') n += 4; else break;
  }
  return n;
}

function dropColumns(line, columns) {
  let cols = 0;
  let i = 0;
  while (i < line.length && cols < columns) {
    if (line[i] === ' ') cols += 1; else if (line[i] === '\t') cols += 4; else break;
    i += 1;
  }
  return line.slice(i);
}

function listItem(line) {
  const spaces = leadingSpaces(line);
  const rest = line.replace(/^[ \t]+/, '');
  let m = /^- \[([ xX])\](?: (.*)|)$/.exec(rest);
  if (m) return { spaces, type: 'todo', checked: m[1] !== ' ', text: m[2] ?? '', number: null };
  m = /^-(?: (.*)|)$/.exec(rest);
  if (m) return { spaces, type: 'bullet', text: m[1] ?? '', number: null };
  m = /^(\d{1,9})\.(?: (.*)|)$/.exec(rest);
  if (m) return { spaces, type: 'numbered', text: m[2] ?? '', number: Number(m[1]) };
  return null;
}

function calloutTone(line) {
  const m = /^\[!(.*)\]$/.exec(trim(line));
  const name = m?.[1].toUpperCase();
  return CALLOUTS.includes(name) ? name : null;
}

/** Does `line` begin a new block? `interrupting` = in the middle of a paragraph (stricter). */
function startsBlock(line, interrupting) {
  if (fenceOpen(line) || heading(line) || isDivider(line) || line.startsWith('>')) return true;
  const item = listItem(line);
  if (item) {
    if (!interrupting) return true;
    return item.spaces < 4 && (item.type !== 'numbered' || item.number === 1);
  }
  return !interrupting && (imageInLine(line) !== null || line.startsWith('|'));
}
