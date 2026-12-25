// What the editor's keys do to the list of blocks: no drawing here. A port of BlockOps.swift.
// Each returns a caret { index, offset }, or null when there is nothing to do.
import { block, isList, isEmptyParagraph, parse, MAX_INDENT } from './markdown.js';
import { splitText } from './inline.js';
import { Table } from './table.js';

const at = (index, offset = 0) => ({ index, offset });
const RAW = new Set(['code', 'image', 'pdf', 'table']);

/** Changes a block's type in place, keeping its id and text. */
export function retype(b, type, extra = {}) {
  for (const k of ['level', 'checked', 'tone', 'lang', 'indent', 'blankBefore']) if (!(k === 'indent' || k === 'blankBefore') || !isList({ type })) delete b[k];
  b.type = type;
  Object.assign(b, extra);
  if (isList(b)) { b.indent ??= 0; b.blankBefore ??= false; }
  if (type === 'todo') b.checked ??= false;
  return b;
}

/** Enter. Returns 'newline' when the text should just get a line break. */
export function returnKey(blocks, index, [from, to]) {
  const b = blocks[index];
  const text = b.text.slice(0, from) + b.text.slice(to);
  b.text = text;
  const before = text.slice(0, from);
  const after = text.slice(from);
  switch (b.type) {
    case 'code': return 'newline';
    case 'quote':
    case 'callout':
      if (from === text.length && text.endsWith('\n')) {
        b.text = text.slice(0, -1);
        blocks.splice(index + 1, 0, block());
        return at(index + 1);
      }
      return 'newline';
    case 'divider': case 'image': case 'pdf': case 'table':
      blocks.splice(index + 1, 0, block());
      return at(index + 1);
    case 'paragraph': {
      const m = /^```([^`]*)$/.exec(before);
      if (m && !after) { retype(b, 'code', { lang: m[1].trim() }).text = ''; return at(index); }
      break;
    }
    case 'heading': break;
    default: // a list item
      if (!text) {
        if (b.indent > 0) shift(blocks, index, -1); else retype(b, 'paragraph');
        return at(index);
      }
  }
  const [head, tail] = splitText(text, from);
  b.text = head;
  const next = isList(b) ? block(b.type, tail, { indent: b.indent }) : block('paragraph', tail);
  if (b.type === 'todo') next.checked = false;
  blocks.splice(index + 1, 0, next);
  return at(index + 1);
}

export function backspaceAtStart(blocks, index) {
  const b = blocks[index];
  if (isList(b) && b.indent > 0) { shift(blocks, index, -1); return at(index); }
  if (RAW.has(b.type) || b.type === 'divider') {
    if (b.text && b.type !== 'divider') return null;
    blocks.splice(index, 1);
    if (!blocks.length) blocks.push(block());
    const t = Math.max(0, index - 1);
    return at(t, blocks[t].text.length);
  }
  if (b.type !== 'paragraph') { retype(b, 'paragraph'); return at(index); }
  if (index === 0) return null;
  const prev = blocks[index - 1];
  if (prev.type === 'divider') { blocks.splice(index - 1, 1); return at(index - 1); }
  if (RAW.has(prev.type)) {
    if (!b.text) blocks.splice(index, 1);
    return at(index - 1, prev.text.length);
  }
  const join = prev.text.length;
  prev.text += b.text;
  blocks.splice(index, 1);
  return at(index - 1, join);
}

export function deleteAtEnd(blocks, index) {
  const b = blocks[index];
  const next = blocks[index + 1];
  if (!next) return null;
  const end = b.text.length;
  if (next.type === 'divider' || (RAW.has(next.type) && !next.text)) { blocks.splice(index + 1, 1); return at(index, end); }
  if (RAW.has(next.type) || RAW.has(b.type) || b.type === 'divider') return null;
  b.text += next.text;
  blocks.splice(index + 1, 1);
  return at(index, end);
}

const TRIGGERS = [
  ['### ', 'heading', { level: 3 }], ['## ', 'heading', { level: 2 }], ['# ', 'heading', { level: 1 }],
  ['- [ ] ', 'todo', { checked: false }], ['- [x] ', 'todo', { checked: true }],
  ['[] ', 'todo', { checked: false }], ['[ ] ', 'todo', { checked: false }], ['[x] ', 'todo', { checked: true }],
  ['- ', 'bullet'], ['* ', 'bullet'], ['> ', 'quote'],
];

/** Turns `# `, `- `, `1. `, `[] `, `> `, ``` and --- into blocks as they are typed. */
export function applyShortcut(blocks, index, caret) {
  const b = blocks[index];
  if (b.type !== 'paragraph' && b.type !== 'bullet') return null;
  if (b.type === 'paragraph') {
    if (b.text === '---' && caret === 3) return convert(blocks, index, 'divider');
    if (b.text === '```' && caret === 3) { retype(b, 'code', { lang: '' }).text = ''; return at(index); }
    const m = /^\d{1,4}\. /.exec(b.text);
    if (m && caret === m[0].length) { b.text = b.text.slice(caret); retype(b, 'numbered'); return at(index); }
  }
  for (const [prefix, type, extra] of TRIGGERS) {
    if (b.type === 'bullet' && !prefix.startsWith('[')) continue;
    if (b.text.startsWith(prefix) && caret === prefix.length) {
      b.text = b.text.slice(prefix.length);
      retype(b, type, extra);
      return at(index);
    }
  }
  return null;
}

/** "Turn into" and the slash menu. */
export function convert(blocks, index, type, extra = {}, text) {
  const b = blocks[index];
  if (text !== undefined) b.text = text;
  if (type === 'divider') {
    const rest = b.text === '---' ? '' : b.text;
    retype(b, 'divider').text = '';
    if (rest || blocks[index + 1]?.type !== 'paragraph') blocks.splice(index + 1, 0, block('paragraph', rest));
    return at(index + 1);
  }
  if (type === 'table' && !Table.parse(b.text)) {
    const t = Table.blank();
    if (b.text.trim()) t.setCell(-1, 0, b.text.trim());
    b.text = t.serialize();
  }
  retype(b, type, extra);
  return at(index, b.text.length);
}

export function indent(blocks, index) {
  const b = blocks[index];
  let p = index - 1;
  while (p >= 0 && isEmptyParagraph(blocks[p])) p -= 1;
  if (!isList(b) || p < 0 || !isList(blocks[p]) || b.indent > blocks[p].indent || b.indent >= MAX_INDENT) return false;
  shift(blocks, index, 1);
  return true;
}

export function outdent(blocks, index) {
  if (!isList(blocks[index]) || !blocks[index].indent) return false;
  shift(blocks, index, -1);
  return true;
}

/** Index after a list item and the deeper items under it: they move together. */
export function subtreeEnd(blocks, index) {
  let j = index + 1;
  if (isList(blocks[index])) while (j < blocks.length && isList(blocks[j]) && blocks[j].indent > blocks[index].indent) j += 1;
  return j;
}

function shift(blocks, index, delta) {
  const end = subtreeEnd(blocks, index);
  for (let j = index; j < end; j += 1) blocks[j].indent = Math.max(0, Math.min(MAX_INDENT, blocks[j].indent + delta));
}

/** Moves blocks [from, to) so they land before the block now at `target`. Returns their new index. */
export function move(blocks, from, to, target) {
  if (target >= from && target <= to) return from;
  const taken = blocks.splice(from, to - from);
  const dest = target > from ? target - taken.length : target;
  blocks.splice(dest, 0, ...taken);
  return dest;
}

/** There is always an empty paragraph at the end to click into. */
export function ensureTail(blocks) { if (blocks.at(-1)?.type !== 'paragraph') blocks.push(block()); }

/** Puts parsed Markdown after `index` (or in place of an empty paragraph there). */
export function insertMarkdown(blocks, index, markdown) {
  const fresh = parse(markdown);
  if (!fresh.length) return null;
  const replace = blocks[index] && isEmptyParagraph(blocks[index]);
  const start = replace ? index : index + 1;
  blocks.splice(start, replace ? 1 : 0, ...fresh);
  ensureTail(blocks);
  return at(start + fresh.length - 1, blocks[start + fresh.length - 1].text.length);
}
