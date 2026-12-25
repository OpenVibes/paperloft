// A GFM pipe table (CONTRACT §3). Same rules and the same bytes as Table.swift, MarkdownTable.kt and
// tables.py: an untouched table keeps its text, an edited one is written in the canonical form.
import { clamp, trim, trimEnd } from './util.js';

const WIDTH_MIN = 40;
const WIDTH_MAX = 2000;
const scalars = (s) => [...s].length;

export class Table {
  constructor(header, { align = [], rows = [], widths = [] } = {}) {
    const n = Math.max(1, header.length, ...rows.map((r) => r.length));
    const pad = (a, fill) => [...a, ...Array(Math.max(0, n - a.length)).fill(fill)];
    this.header = pad(header, '');
    this.align = pad(align, 'none');
    this.rows = rows.map((r) => pad(r, ''));
    this.widths = pad(widths, null).slice(0, n);
  }

  static blank(columns = 3, rows = 2) {
    return new Table(
      Array.from({ length: columns }, (_, i) => `Column ${i + 1}`),
      { rows: Array.from({ length: rows }, () => Array(columns).fill('')) },
    );
  }

  /** null when the text has no delimiter row under the header. */
  static parse(text) {
    const lines = text.split('\n').map(trim).filter(Boolean);
    const align = lines.length >= 2 ? delimiter(lines[1]) : null;
    if (!align) return null;
    const body = lines.slice(2);
    const widths = body.length ? widthsInLine(body.at(-1)) : null;
    if (widths) body.pop();
    return new Table(splitRow(lines[0]), { align, rows: body.map(splitRow), widths: widths ?? [] });
  }

  get columns() { return this.header.length; }

  serialize() {
    const esc = (c) => escapeLoneBackticks(c.replaceAll('\n', ' ')).replaceAll('|', '\\|');
    const head = this.header.map(esc);
    const body = this.rows.map((r) => r.map(esc));
    const width = head.map((h, c) => body.reduce((w, r) => Math.max(w, scalars(r[c])), Math.max(3, scalars(h))));
    const line = (cells) => `| ${cells.map((c, i) => c + ' '.repeat(width[i] - scalars(c))).join(' | ')} |`;
    const rule = width.map((w, i) => {
      switch (this.align[i]) {
        case 'left': return `:${'-'.repeat(w - 1)}`;
        case 'right': return `${'-'.repeat(w - 1)}:`;
        case 'center': return `:${'-'.repeat(w - 2)}:`;
        default: return '-'.repeat(w);
      }
    });
    const out = [line(head), `| ${rule.join(' | ')} |`, ...body.map(line)];
    if (this.widths.some((w) => w !== null)) out.push(`<!-- widths: ${this.widths.map((w) => w ?? '-').join(' ')} -->`);
    return out.join('\n');
  }

  // Row -1 is the header.
  cell(row, col) { return (row < 0 ? this.header : this.rows[row])?.[col] ?? ''; }

  setCell(row, col, text) {
    const r = row < 0 ? this.header : this.rows[row];
    if (r && col >= 0 && col < this.columns) r[col] = text.replaceAll('\n', ' ');
  }

  checkbox(row, col) { return row < 0 ? null : parseCheckbox(this.cell(row, col)); }

  toggleCheckbox(row, col) {
    const box = this.checkbox(row, col);
    if (box) this.setCell(row, col, checkboxText(!box.checked, box.label));
  }

  setHasCheckbox(row, col, on) {
    if (row < 0) return;
    const box = this.checkbox(row, col);
    if (on && !box) this.setCell(row, col, checkboxText(false, this.cell(row, col)));
    else if (!on && box) this.setCell(row, col, box.label);
  }

  insertRow(at) { this.rows.splice(clamp(at, 0, this.rows.length), 0, Array(this.columns).fill('')); }
  removeRow(at) { if (this.rows[at]) this.rows.splice(at, 1); }
  moveRow(from, to) { if (this.rows[from] && this.rows[to]) this.rows.splice(to, 0, ...this.rows.splice(from, 1)); }

  insertColumn(at) {
    const i = clamp(at, 0, this.columns);
    this.header.splice(i, 0, '');
    this.align.splice(i, 0, 'none');
    this.widths.splice(i, 0, null);
    for (const r of this.rows) r.splice(i, 0, '');
  }

  removeColumn(at) {
    if (this.columns < 2 || at < 0 || at >= this.columns) return;
    for (const a of [this.header, this.align, this.widths, ...this.rows]) a.splice(at, 1);
  }

  moveColumn(from, to) {
    if (from < 0 || to < 0 || from >= this.columns || to >= this.columns) return;
    for (const a of [this.header, this.align, this.widths, ...this.rows]) a.splice(to, 0, ...a.splice(from, 1));
  }

  setWidth(col, width) {
    if (col in this.widths) this.widths[col] = width === null ? null : clamp(Math.round(width), WIDTH_MIN, WIDTH_MAX);
  }

  paste(grid, row, col) {
    const widest = Math.max(...grid.map((r) => r.length));
    while (this.columns < col + widest) this.insertColumn(this.columns);
    while (this.rows.length < row + grid.length) this.insertRow(this.rows.length);
    grid.forEach((cells, r) => cells.forEach((t, c) => this.setCell(row + r, col + c, t)));
  }
}

export const isTable = (text) => {
  const lines = text.split('\n').filter((l) => trim(l)).slice(0, 2);
  return lines.length === 2 && delimiter(trim(lines[1])) !== null;
};

/** Cells copied from a spreadsheet (tabs) or a Markdown table; null for ordinary text. */
export function gridFromText(text) {
  const t = Table.parse(text);
  if (t) return [t.header, ...t.rows];
  if (!text.includes('\t')) return null;
  const lines = text.replaceAll('\r\n', '\n').split('\n');
  while (lines.length > 1 && lines.at(-1) === '') lines.pop();
  return lines.map((l) => l.split('\t'));
}

/** `<!-- widths: 120 - 340 -->`: a number or null (automatic) per column; null for any other line. */
export function widthsInLine(line) {
  const m = /^<!-- widths:(.*)-->$/.exec(trimEnd(line));
  const parts = m ? m[1].split(' ').filter(Boolean) : [];
  if (!parts.length || !parts.every((p) => p === '-' || /^\d{1,5}$/.test(p))) return null;
  return parts.map((p) => (p === '-' ? null : clamp(Number(p), WIDTH_MIN, WIDTH_MAX)));
}

export const withoutWidths = (text) => text.split('\n').filter((l) => !widthsInLine(l)).join('\n');

/** A body cell that starts with `[ ]` or `[x]`: the box and its label. */
export function parseCheckbox(cell) {
  const m = /^[ \t]*\[([ xX])\](?:$|(?=[ \t]))[ \t]*([\s\S]*)$/.exec(cell);
  return m ? { checked: m[1] !== ' ', label: m[2] } : null;
}

export const checkboxText = (checked, label) => (checked ? '[x]' : '[ ]') + (label ? ` ${label}` : '');

function delimiter(line) {
  const cells = splitRow(line);
  const out = [];
  for (const c of cells) {
    const m = /^(:*)-+(:*)$/.exec(c);
    if (!m) return null;
    out.push(m[1] && m[2] ? 'center' : m[1] ? 'left' : m[2] ? 'right' : 'none');
  }
  return out;
}

/** `| a | b \| c |` → ["a", "b | c"]. Pipes inside code spans do not split. */
export function splitRow(line) {
  let s = trim(line);
  if (s.startsWith('|')) s = s.slice(1);
  if (s.endsWith('|') && !s.endsWith('\\|')) s = s.slice(0, -1);
  const cells = [];
  let cur = '';
  let inCode = 0;
  for (let i = 0; i < s.length;) {
    const ch = s[i];
    if (ch === '\\' && s[i + 1] === '|') { cur += '|'; i += 2; continue; }
    if (ch === '\\' && !inCode && s[i + 1] === '`') { cur += '\\`'; i += 2; continue; }
    if (ch === '`') {
      const n = runAt(s, i);
      cur += '`'.repeat(n);
      i += n;
      if (!inCode) inCode = n; else if (inCode === n) inCode = 0;
      continue;
    }
    if (ch === '|' && !inCode) { cells.push(trim(cur)); cur = ''; } else cur += ch;
    i += 1;
  }
  cells.push(trim(cur));
  return cells;
}

function runAt(s, i) {
  let n = 0;
  while (s[i + n] === '`') n += 1;
  return n;
}

/** Backticks that open no code span become `` \` ``, or they would swallow the cells after them. */
function escapeLoneBackticks(cell) {
  if (!cell.includes('`')) return cell;
  const closing = (n, from) => {
    for (let j = from; j < cell.length;) {
      const m = runAt(cell, j);
      if (m === n) return j;
      j += Math.max(1, m);
    }
    return -1;
  };
  let out = '';
  for (let i = 0; i < cell.length;) {
    if (cell[i] === '\\' && cell[i + 1] === '`') { out += '\\`'; i += 2; continue; }
    const n = runAt(cell, i);
    if (!n) { out += cell[i]; i += 1; continue; }
    const end = closing(n, i + n);
    if (end >= 0) { out += cell.slice(i, end + n); i = end + n; } else { out += '\\`'.repeat(n); i += n; }
  }
  return out;
}
