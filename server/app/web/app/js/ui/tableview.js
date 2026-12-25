// A table as a grid you edit in place: typing, checkboxes, rows and columns, widths, cell ranges.
import { h, icon, menu, contextMenu } from './dom.js';
import { paint, select, selectionIn, editable, onEdgeLine, enterFrom, renderInline } from './richtext.js';
import { Table, parseCheckbox, checkboxText, gridFromText } from '../core/table.js';
import { COLORS, setColor, toggleStyle, toggleHighlight } from '../core/inline.js';

export class TableView {
  /** `host` gives change(text, key, caret), leave(direction) and rich(el) for the shared text engine. */
  constructor(host) {
    this.host = host;
    this.grid = h('table.grid');
    this.scroll = h('div.table-scroll', this.grid);
    this.el = h('div.table-box', this.scroll,
      h('button.add-col', { title: 'Add a column', 'aria-label': 'Add a column', tabIndex: -1, onclick: () => this.edit((t) => t.insertColumn(t.columns)) }, icon('plus', 14)),
      h('button.add-row', { title: 'Add a row', 'aria-label': 'Add a row', tabIndex: -1, onclick: () => this.edit((t) => t.insertRow(t.rows.length)) }, icon('plus', 14)));
    this.el.addEventListener('pointerdown', (e) => this.#press(e));
    this.el.addEventListener('keydown', (e) => this.#key(e));
    this.el.addEventListener('focusout', (e) => { if (!this.el.contains(e.relatedTarget)) this.#mark(null); });
    contextMenu(this.grid, (e) => { const c = this.#at(e.target); return c && this.#cellMenu(...c); });
  }

  // --- drawing ---------------------------------------------------------------------------------

  sync(text) {
    if (text === this.text) return;
    const next = Table.parse(text);
    // Compare with what is drawn: an edit has already changed `this.table`.
    const same = this.table && next && next.columns === this.cols.childElementCount && next.rows.length === this.grid.rows.length - 1;
    this.table = next;
    this.text = text;
    if (!same) { this.#build(); return; }
    this.#eachCell((cell, r, c) => this.#fill(cell, r, c));
    this.#widths();
    this.#align();
  }

  #build() {
    const t = this.table;
    this.range = null;
    this.cols = h('colgroup', t.header.map(() => h('col')));
    const row = (r) => h('tr', t.header.map((_, c) => {
      const cell = h(r < 0 ? 'th' : 'td', { data: { r, c } });
      this.#fill(cell, r, c);
      if (r < 0) {
        cell.append(h('button.col-menu', { title: 'Column options', 'aria-label': `Column ${c + 1} options`, tabIndex: -1, onclick: (e) => menu(e.currentTarget, this.#columnMenu(c)) }, icon('more', 14)), h('span.col-size', { title: 'Drag to resize, double-click to fit', data: { size: c } }));
      } else if (c === 0) cell.append(h('button.row-menu', { title: 'Row options', 'aria-label': `Row ${r + 1} options`, tabIndex: -1, onclick: (e) => menu(e.currentTarget, this.#rowMenu(r)) }, icon('drag', 14)));
      return cell;
    }));
    this.grid.replaceChildren(this.cols, h('thead', row(-1)), h('tbody', t.rows.map((_, r) => row(r))));
    this.#widths();
    this.#align();
  }

  #fill(cell, r, c) {
    const text = this.table.cell(r, c);
    if (cell.shown === text) return;
    cell.shown = text;
    const box = r >= 0 ? parseCheckbox(text) : null;
    let el = cell.querySelector('.cell');
    if (!el) { el = h('div.cell'); el.field = this.#field(cell); editable(el); cell.prepend(el); }
    const old = cell.querySelector('.box');
    if (box) {
      if (!old) cell.prepend(h('button.box', { role: 'checkbox', tabIndex: -1, onclick: () => { const [y, x] = pos(cell); this.edit((t) => t.toggleCheckbox(y, x)); } }));
      const b = cell.querySelector('.box');
      b.setAttribute('aria-checked', box.checked);
      b.setAttribute('aria-label', box.label || 'Done');
    } else old?.remove();
    cell.classList.toggle('has-box', Boolean(box));
    paint(el, box ? box.label : text);
  }

  #widths() {
    this.table.widths.forEach((w, i) => { this.cols.children[i].style.width = w ? `${w}px` : ''; });
    this.#eachCell((cell, r, c) => { const w = this.table.widths[c]; cell.classList.toggle('fixed', w !== null); cell.style.setProperty('--w', w ? `${w}px` : ''); });
  }

  #align() { this.#eachCell((cell, r, c) => { const a = this.table.align[c]; cell.style.textAlign = a === 'none' ? '' : a; }); }

  #eachCell(fn) { for (const cell of this.grid.querySelectorAll('th,td')) fn(cell, ...pos(cell)); }
  cellEl(r, c) { return this.grid.querySelector(`[data-r="${r}"][data-c="${c}"] .cell`); }
  #at(target) { const cell = target.closest?.('th,td'); return cell && this.grid.contains(cell) ? pos(cell) : null; }

  // --- editing ---------------------------------------------------------------------------------

  /** Changes the table as one undoable step. */
  edit(fn, focus) {
    const at = focus ?? this.caret();
    fn(this.table);
    const t = this.table;
    this.text = null;
    this.host.change(t.serialize(), null, at && { row: Math.min(at.row, t.rows.length - 1), col: Math.min(at.col, t.columns - 1), offset: at.offset });
  }

  caret() {
    const cell = document.activeElement?.closest?.('th,td');
    if (!cell || !this.grid.contains(cell)) return null;
    const [row, col] = pos(cell);
    return { row, col, offset: selectionIn(document.activeElement)?.[1] ?? 0 };
  }

  /** What the shared text engine needs to edit one cell. */
  #field(cell) {
    const view = this;
    return {
      multiline: false,
      get text() { const [r, c] = pos(cell); const s = view.table.cell(r, c); return parseCheckbox(s) && r >= 0 ? parseCheckbox(s).label : s; },
      set(text, sel, how) {
        const [r, c] = pos(cell);
        const el = cell.querySelector('.cell');
        const box = r >= 0 ? parseCheckbox(view.table.cell(r, c)) : null;
        const full = box ? checkboxText(box.checked, text) : text;
        view.table.setCell(r, c, full);
        const becameBox = !box && r >= 0 && parseCheckbox(full) && how === 'type';
        if (becameBox) { cell.shown = null; view.#fill(cell, r, c); sel = [0, 0]; } else { cell.shown = view.table.cell(r, c); if (how !== 'native') paint(el, text); }
        if (how !== 'native' || becameBox) select(el, sel);
        view.text = view.table.serialize();
        view.host.change(view.text, `cell:${r}:${c}`, { row: r, col: c, offset: sel[1] }, true);
      },
    };
  }

  focus({ row, col, offset }) {
    const el = this.cellEl(row, col);
    if (el) { select(el, [Math.min(offset, el.textContent.length)]); el.scrollIntoView({ block: 'nearest', inline: 'nearest' }); }
  }

  enter(up, x) {
    const r = up ? this.table.rows.length - 1 : -1;
    const row = [...this.grid.rows][r + 1];
    const cell = [...row.cells].find((c) => c.getBoundingClientRect().right > (x ?? 0)) ?? row.cells[0];
    enterFrom(cell.querySelector('.cell'), x ?? 0, !up);
  }

  #go(r, c, how = 'end') {
    if (c >= this.table.columns) { c = 0; r += 1; }
    if (c < 0) { c = this.table.columns - 1; r -= 1; }
    if (r < -1) { this.host.leave(-1); return; }
    if (r >= this.table.rows.length) { this.edit((t) => t.insertRow(t.rows.length), { row: r, col: c, offset: 0 }); return; }
    const el = this.cellEl(r, c);
    if (how === 'all') select(el, [0, el.textContent.length]); else select(el, [how === 'start' ? 0 : el.textContent.length]);
    el.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  }

  #key(e) {
    if (this.range && this.#rangeKey(e)) return;
    const el = e.target.closest('.cell');
    if (!el || e.defaultPrevented || e.isComposing) return;
    const [r, c] = pos(el.parentElement);
    const sel = selectionIn(el) ?? [0, 0];
    const flat = sel[0] === sel[1];
    const done = () => { e.preventDefault(); e.stopPropagation(); };
    if (e.key === 'Tab') { done(); this.#go(r, c + (e.shiftKey ? -1 : 1), 'all'); return; }
    if (e.key === 'Enter' && !e.metaKey && !e.ctrlKey) { done(); this.#go(r + 1, c); return; }
    if (e.key === 'Backspace' && flat && sel[0] === 0 && this.table.checkbox(r, c)) { done(); this.edit((t) => t.setHasCheckbox(r, c, false), { row: r, col: c, offset: 0 }); return; }
    if (e.shiftKey || e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.key === 'ArrowLeft' && flat && sel[0] === 0 && c > 0) { done(); this.#go(r, c - 1); }
    if (e.key === 'ArrowRight' && flat && sel[0] === el.textContent.length && c < this.table.columns - 1) { done(); this.#go(r, c + 1, 'start'); }
    if ((e.key === 'ArrowUp' || e.key === 'ArrowDown') && onEdgeLine(el, e.key === 'ArrowUp')) {
      done();
      const to = r + (e.key === 'ArrowUp' ? -1 : 1);
      const x = getSelection().rangeCount ? getSelection().getRangeAt(0).getBoundingClientRect().left || el.getBoundingClientRect().left : 0;
      if (to < -1) this.host.leave(-1, x);
      else if (to >= this.table.rows.length) this.host.leave(1, x);
      else enterFrom(this.cellEl(to, c), x, e.key === 'ArrowDown');
    }
  }

  /** Text pasted into a cell: a copied grid fills cells, anything else is left to the text engine. */
  paste(text) {
    const at = this.range ? { row: this.range.r0, col: this.range.c0 } : this.caret();
    const grid = gridFromText(text);
    if (!grid || !at) return false;
    this.edit((t) => t.paste(grid, at.row, at.col), { ...at, offset: 0 });
    return true;
  }

  // --- a range of cells ------------------------------------------------------------------------

  #press(e) {
    const size = e.target.closest('[data-size]');
    if (size) { this.#resize(e, Number(size.dataset.size)); return; }
    const from = this.#at(e.target);
    if (!from || e.button !== 0) return;
    this.#mark(null);
    if (e.pointerType !== 'mouse') return;
    const move = (m) => {
      const to = this.#at(document.elementFromPoint(m.clientX, m.clientY) ?? this.el);
      if (!to || (!this.range && to[0] === from[0] && to[1] === from[1])) return;
      m.preventDefault();
      getSelection().removeAllRanges();
      this.#mark({ r0: Math.min(from[0], to[0]), r1: Math.max(from[0], to[0]), c0: Math.min(from[1], to[1]), c1: Math.max(from[1], to[1]) });
    };
    const up = () => { removeEventListener('pointermove', move); removeEventListener('pointerup', up); };
    addEventListener('pointermove', move);
    addEventListener('pointerup', up);
  }

  #mark(range) {
    if (!range && !this.range) return;
    this.range = range;
    this.#eachCell((cell, r, c) => cell.classList.toggle('picked', Boolean(range) && r >= range.r0 && r <= range.r1 && c >= range.c0 && c <= range.c1));
    if (range) { this.scroll.tabIndex = -1; this.scroll.focus({ preventScroll: true }); }
  }

  #picked() {
    const { r0, r1, c0, c1 } = this.range;
    const out = [];
    for (let r = r0; r <= r1; r += 1) for (let c = c0; c <= c1; c += 1) out.push([r, c]);
    return out;
  }

  rangeText() {
    if (!this.range) return null;
    const { r0, r1, c0, c1 } = this.range;
    const rows = [];
    for (let r = r0; r <= r1; r += 1) rows.push(Array.from({ length: c1 - c0 + 1 }, (_, i) => this.table.cell(r, c0 + i)));
    const html = `<table>${rows.map((r) => `<tr>${r.map((x) => { const td = h('td', renderInline(x)); return td.outerHTML; }).join('')}</tr>`).join('')}</table>`;
    return { text: rows.map((r) => r.join('\t')).join('\n'), html };
  }

  clearRange() { const cells = this.#picked(); this.edit((t) => cells.forEach(([r, c]) => t.setCell(r, c, ''))); }

  #rangeKey(e) {
    if (e.key === 'Backspace' || e.key === 'Delete') { e.preventDefault(); e.stopPropagation(); this.clearRange(); return true; }
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); this.#mark(null); return true; }
    return false;
  }

  #resize(e, col) {
    e.preventDefault();
    const start = e.clientX;
    const from = this.grid.rows[0].cells[col].offsetWidth;
    if (e.detail === 2) { this.edit((t) => t.setWidth(col, null)); return; }
    let width = null;
    const move = (m) => { width = from + m.clientX - start; this.table.setWidth(col, width); this.#widths(); };
    const up = () => {
      removeEventListener('pointermove', move);
      removeEventListener('pointerup', up);
      if (width !== null) this.edit(() => {});
    };
    addEventListener('pointermove', move);
    addEventListener('pointerup', up);
  }

  // --- menus -----------------------------------------------------------------------------------

  #rowMenu(r) {
    const n = this.table.rows.length;
    const f = (row) => ({ row, col: 0, offset: 0 });
    return [
      { label: 'Insert above', icon: 'up', run: () => this.edit((t) => t.insertRow(r), f(r)) },
      { label: 'Insert below', icon: 'dn', run: () => this.edit((t) => t.insertRow(r + 1), f(r + 1)) },
      { label: 'Duplicate', icon: 'copy', run: () => this.edit((t) => t.rows.splice(r + 1, 0, [...t.rows[r]]), f(r + 1)) },
      { label: 'Move up', disabled: r === 0, run: () => this.edit((t) => t.moveRow(r, r - 1), f(r - 1)) },
      { label: 'Move down', disabled: r === n - 1, run: () => this.edit((t) => t.moveRow(r, r + 1), f(r + 1)) },
      '-', { label: 'Delete row', icon: 'trash', danger: true, run: () => this.edit((t) => t.removeRow(r), n > 1 ? f(Math.min(r, n - 2)) : null) },
    ];
  }

  #columnMenu(c) {
    const t = this.table;
    const boxes = t.rows.length > 0 && t.rows.every((_, r) => t.checkbox(r, c));
    const align = (a, label, i) => ({ label, icon: i, checked: t.align[c] === a, run: () => this.edit((x) => { x.align[c] = t.align[c] === a ? 'none' : a; }) });
    return [
      { label: 'Insert left', icon: 'left', run: () => this.edit((x) => x.insertColumn(c), { row: -1, col: c, offset: 0 }) },
      { label: 'Insert right', icon: 'right', run: () => this.edit((x) => x.insertColumn(c + 1), { row: -1, col: c + 1, offset: 0 }) },
      { label: 'Move left', disabled: c === 0, run: () => this.edit((x) => x.moveColumn(c, c - 1)) },
      { label: 'Move right', disabled: c === t.columns - 1, run: () => this.edit((x) => x.moveColumn(c, c + 1)) },
      '-', align('left', 'Align left', 'alignL'), align('center', 'Align center', 'alignC'), align('right', 'Align right', 'alignR'),
      '-', { label: boxes ? 'Remove checkboxes' : 'Make checkbox column', icon: 'todo', run: () => this.edit((x) => x.rows.forEach((_, r) => x.setHasCheckbox(r, c, !boxes))) },
      { label: 'Fit width to text', icon: 'fit', disabled: t.widths[c] === null, run: () => this.edit((x) => x.setWidth(c, null)) },
      '-', { label: 'Delete column', icon: 'trash', danger: true, disabled: t.columns < 2, run: () => this.edit((x) => x.removeColumn(c)) },
    ];
  }

  #cellMenu(r, c) {
    const cells = this.range && this.#picked().some(([y, x]) => y === r && x === c) ? this.#picked() : [[r, c]];
    const each = (fn) => () => this.edit((t) => cells.forEach(([y, x]) => {
      const s = t.cell(y, x);
      const box = y >= 0 ? parseCheckbox(s) : null;
      const label = box ? box.label : s;
      if (!label.trim()) return;
      const out = fn(label, [0, label.length]).text;
      t.setCell(y, x, box ? checkboxText(box.checked, out) : out);
    }));
    const body = cells.filter(([y]) => y >= 0);
    const all = body.length > 0 && body.every(([y, x]) => this.table.checkbox(y, x));
    return [
      { label: 'Bold', icon: 'bold', run: each((s, sel) => toggleStyle(s, sel, 'bold')) },
      { label: 'Highlight', icon: 'mark', run: each(toggleHighlight) },
      { label: 'Text color', icon: 'color', items: colorItems((col) => each((s, sel) => setColor(s, sel, col, false))(), false) },
      { label: 'Background', icon: 'cover', items: colorItems((col) => each((s, sel) => setColor(s, sel, col, true))(), true) },
      body.length ? { label: all ? 'Remove checkbox' : 'Add checkbox', icon: 'todo', run: () => this.edit((t) => body.forEach(([y, x]) => t.setHasCheckbox(y, x, !all))) } : null,
      '-', { label: 'Column', icon: 'table', items: this.#columnMenu(c) },
      r >= 0 ? { label: 'Row', icon: 'menu', items: this.#rowMenu(r) } : null,
      '-', { label: cells.length > 1 ? 'Clear cells' : 'Clear cell', icon: 'x', run: () => this.edit((t) => cells.forEach(([y, x]) => t.setCell(y, x, ''))) },
    ];
  }
}

const pos = (cell) => [Number(cell.dataset.r), Number(cell.dataset.c)];

export function colorItems(run, background) {
  return [{ label: 'Default', icon: 'x', run: () => run(null) }, ...COLORS.map((c) => ({
    label: c[0].toUpperCase() + c.slice(1), emoji: h('span.swatch', { class: background ? `bg-${c}` : `c-${c}` }, 'A'), run: () => run(c),
  }))];
}
