// The block editor. Each block has its own editable element whose text is the block's Markdown;
// the list of blocks is the truth and the page is drawn from it.
import { h, icon, iconButton, menu, mod, keys, contextMenu, copyText, toast, pickFiles, popoverOpen } from './dom.js';
import { paint, reveal, hasMarkup, selectionIn, select, caretRect, onEdgeLine, enterFrom, editable, renderInline, step } from './richtext.js';
import { TableView, colorItems } from './tableview.js';
import { htmlToMarkdown, blocksToHtml } from './convert.js';
import { FormatBar } from './formatbar.js';
import { SlashMenu, TURN_INTO } from './slash.js';
import { block, parse, serialize, numberLabels, isList, hasInline, isEmptyParagraph, CALLOUTS } from '../core/markdown.js';
import { spans, toggleStyle, toggleHighlight, setColor, setLink, pageIdFromUrl, pageLink } from '../core/inline.js';
import { isTable, withoutWidths } from '../core/table.js';
import { imageInLine, mediaSrc, pdfInLine } from '../core/files.js';
import * as ops from '../core/blockops.js';
import { importText, upload } from '../api.js';

const SAVE_MS = 350;
const FAMILY = { code: 'code', divider: 'divider', image: 'image', pdf: 'pdf', table: 'table' };
const familyOf = (b) => (b.type === 'table' && !b.isGrid ? 'raw' : FAMILY[b.type] ?? 'text');
const same = (a, b) => { for (const k in b) if (a[k] !== b[k]) return false; for (const k in a) if (!(k in b)) return false; return true; };

export class Editor {
  constructor(app) {
    this.app = app;
    this.blocks = [];
    this.views = new Map();
    this.picked = null; // [from, to] of selected blocks
    this.list = h('div.blocks', { tabIndex: -1, role: 'group', 'aria-label': 'Page text' });
    this.gutter = h('div.gutter',
      iconButton('plus', 'Add a block below', () => this.#addBelow(this.hovered)),
      h('button.ib.grip', { title: 'Drag to move, click for options', 'aria-label': 'Block options', onpointerdown: (e) => this.#grip(e) }, icon('drag')));
    this.line = h('div.drop-line', { hidden: true });
    this.el = h('div.editor', this.gutter, this.list, this.line, h('div.tail', { onpointerdown: (e) => { e.preventDefault(); this.focusEnd(); } }));
    this.format = new FormatBar(this);
    this.slash = new SlashMenu(this);

    const on = (type, fn) => this.list.addEventListener(type, fn);
    on('beforeinput', (e) => this.#beforeInput(e));
    on('input', (e) => this.#input(e));
    on('compositionend', (e) => { const f = e.target.field; if (f) f.set(e.target.textContent, selectionIn(e.target) ?? [0, 0], 'type'); });
    on('keydown', (e) => this.#key(e));
    on('paste', (e) => this.#paste(e));
    on('copy', (e) => this.#copy(e, false));
    on('cut', (e) => this.#copy(e, true));
    on('dragover', (e) => { if (e.dataTransfer.types.includes('Files')) { e.preventDefault(); this.#showLine(this.#dropIndex(e.clientY)); } });
    on('dragleave', () => { this.line.hidden = true; });
    on('drop', (e) => this.#drop(e));
    on('pointerdown', (e) => this.#press(e));
    on('click', (e) => this.#click(e));
    on('focusout', () => { setTimeout(() => this.#afterBlur()); });
    this.el.addEventListener('pointermove', (e) => { if (e.pointerType === 'mouse') this.#hover(e); });
    this.el.addEventListener('pointerleave', () => { if (!popoverOpen()) this.gutter.classList.remove('on'); });
    contextMenu(this.list, (e) => { const i = this.#indexOf(e.target); return this.picked && i >= this.picked[0] && i < this.picked[1] ? this.blockMenu(i) : null; });
    this.onSelection = () => this.#selection();
    document.addEventListener('selectionchange', this.onSelection);
  }

  // --- the page --------------------------------------------------------------------------------

  load(page) {
    this.flush();
    this.pageId = page.id;
    this.content = page.content;
    this.blocks = parse(page.content);
    ops.ensureTail(this.blocks);
    this.picked = null;
    this.views.clear();
    this.list.replaceChildren();
    this.list.classList.toggle('long', this.blocks.length > 150);
    this.gutter.classList.remove('on');
    this.format.hide();
    this.slash.hide();
    this.render();
    this.snap = this.#snapshot(null);
  }

  unload() { this.flush(); this.pageId = null; this.blocks = []; this.views.clear(); this.list.replaceChildren(); this.format.hide(); this.slash.hide(); }

  /** Writes unsaved typing to the store now. */
  flush() {
    if (!this.timer) return;
    clearTimeout(this.timer);
    this.timer = null;
    const content = serialize(this.blocks);
    if (content === this.content) return;
    this.content = content;
    this.app.store.edit(this.pageId, { content });
  }

  /** The page's text changed on another device or through an AI: keep what is equal and the caret. */
  adopt(content) {
    if (content === this.content) return;
    const caret = this.#caret();
    this.content = content;
    const fresh = parse(content);
    const old = this.blocks;
    const eq = (a, b) => a && b && same({ ...a, id: 0 }, { ...b, id: 0 });
    let a = 0;
    while (a < fresh.length && eq(fresh[a], old[a])) { fresh[a].id = old[a].id; a += 1; }
    let z = 1;
    while (z <= fresh.length - a && z <= old.length - a && eq(fresh.at(-z), old.at(-z))) { fresh.at(-z).id = old.at(-z).id; z += 1; }
    for (let i = a; i <= fresh.length - z && i <= old.length - z; i += 1) if (fresh[i].type === old[i].type) fresh[i].id = old[i].id;
    this.blocks = fresh;
    ops.ensureTail(this.blocks);
    this.app.history.dropText(this.pageId);
    this.#pick(null);
    this.render();
    if (caret) this.setCaret(caret);
    this.snap = this.#snapshot(caret);
  }

  // --- changes ---------------------------------------------------------------------------------

  /** Runs a change to the blocks as one undo step. `fn` returns { index, offset } or nothing. */
  change(fn, key = null) {
    const before = this.snap;
    before.caret = this.#caret() ?? before.caret;
    const at = fn(this.blocks);
    if (!this.blocks.length) this.blocks.push(block());
    ops.ensureTail(this.blocks);
    this.render();
    const caret = at ? { id: this.blocks[at.index].id, offset: at.offset, end: at.end, cell: at.cell } : null;
    if (caret) this.setCaret(caret);
    this.#record(before, caret, key);
  }

  #record(before, caret, key) {
    const after = this.#snapshot(caret);
    this.snap = after;
    const page = this.pageId;
    const put = async (snap) => { if (this.pageId !== page) await this.app.open(page); this.#restore(snap); };
    this.app.history.push({
      page, key: key && `${page}:${key}`, after,
      undo() { return put(before); },
      redo() { return put(this.after); },
    });
    this.#saveSoon();
  }

  #restore(snap) {
    this.blocks = snap.blocks.map((b) => ({ ...b }));
    this.#pick(null);
    this.render();
    if (snap.caret) this.setCaret(snap.caret);
    this.snap = snap;
    this.#saveSoon();
  }

  #snapshot(caret) {
    const prev = this.snap?.byId;
    const blocks = this.blocks.map((b) => { const p = prev?.get(b.id); return p && same(p, b) ? p : { ...b }; });
    return { blocks, byId: new Map(blocks.map((b) => [b.id, b])), caret };
  }

  #saveSoon() { this.timer ??= setTimeout(() => this.flush(), SAVE_MS); this.app.edited?.(); }

  // --- caret -----------------------------------------------------------------------------------

  #indexOf(node) { const el = node?.closest?.('.b'); return el ? this.blocks.findIndex((b) => b.id === el.dataset.id) : -1; }
  fieldEl(index) { return this.views.get(this.blocks[index]?.id)?.text ?? null; }

  /** The editable element with the caret: a block's text or a table cell. */
  active() { const el = document.activeElement; return el?.field && this.list.contains(el) ? el : null; }

  #caret() {
    const el = this.active();
    const index = this.#indexOf(el);
    if (index < 0) return null;
    const id = this.blocks[index].id;
    const table = this.views.get(id).table;
    if (table) { const c = table.caret(); return c && { id, offset: c.offset, cell: c }; }
    const sel = selectionIn(el) ?? [0, 0];
    return { id, offset: sel[0], end: sel[1] };
  }

  setCaret({ id, offset, end = offset, cell }) {
    const v = this.views.get(id);
    if (!v) return;
    if (v.table) { if (cell) v.table.focus(cell); else if (offset !== undefined) v.table.enter(offset > 0, 0); return; }
    if (!v.text) { this.#pick([this.blocks.findIndex((b) => b.id === id)]); return; }
    const n = v.text.textContent.length;
    select(v.text, [Math.min(offset, n), Math.min(end, n)]);
    const r = caretRect(v.text);
    if (r.top < 110 || r.bottom > innerHeight - 40) v.el.scrollIntoView({ block: 'nearest' });
  }

  focusStart() { this.#enter(0, 1); }
  focusEnd() {
    if (!isEmptyParagraph(this.blocks.at(-1))) { this.change((b) => { b.push(block()); return { index: b.length - 1, offset: 0 }; }); return; }
    this.setCaret({ id: this.blocks.at(-1).id, offset: 0 });
  }

  /** Moves the caret into block `index`, coming from above (1) or below (-1). */
  #enter(index, dir, x = 0) {
    const b = this.blocks[index];
    if (!b) { if (dir < 0) this.app.focusTitle(); return; }
    const v = this.views.get(b.id);
    if (v.table) v.table.enter(dir < 0, x);
    else if (v.text) enterFrom(v.text, x, dir > 0);
    else this.#pick([index, index + 1]);
    v.el.scrollIntoView({ block: 'nearest' });
  }

  // --- drawing ---------------------------------------------------------------------------------

  render() {
    const labels = numberLabels(this.blocks);
    const keep = new Set();
    let at = this.list.firstChild;
    this.blocks.forEach((b, i) => {
      keep.add(b.id);
      let v = this.views.get(b.id);
      if (b.type === 'table') b.isGrid = this.#isGrid(b); else delete b.isGrid;
      const family = familyOf(b);
      if (v && v.family !== family) { if (at === v.el) at = at.nextSibling; v.el.remove(); v = null; }
      if (!v) { v = this.#view(b, family); this.views.set(b.id, v); }
      v.sync(b, labels[i]);
      if (v.el === at) at = at.nextSibling; else this.list.insertBefore(v.el, at);
    });
    for (const [id, v] of this.views) if (!keep.has(id)) { v.el.remove(); this.views.delete(id); }
    this.list.classList.toggle('blank', this.blocks.length === 1 && isEmptyParagraph(this.blocks[0]));
    this.app.outlineChanged?.();
  }

  #isGrid(b) { return Boolean(this.views.get(b.id)?.table?.text === b.text || isTable(b.text)); }

  #view(b, family) {
    const el = h('div.b', { data: { id: b.id } });
    const make = { text: textView, raw: rawView, code: codeView, divider: dividerView, image: imageView, pdf: pdfView, table: gridView }[family];
    return Object.assign(make(this, b, el), { el, family }); // the same object: typing records what is shown on it
  }

  /** What the shared text handlers need to edit a block's text. */
  field(el, id, plain = false) {
    const ed = this;
    return {
      multiline: true,
      plain,
      get text() { return ed.blocks.find((b) => b.id === id)?.text ?? ''; },
      set(text, sel, how) {
        const index = ed.blocks.findIndex((b) => b.id === id);
        const b = ed.blocks[index];
        if (!b) return;
        const before = ed.snap;
        const wasBare = b.text.length < text.length;
        b.text = text;
        if (how === 'type' || how === 'native') {
          const hit = wasBare && ops.applyShortcut(ed.blocks, index, sel[1]);
          if (hit) { ops.ensureTail(ed.blocks); ed.render(); const c = { id: ed.blocks[hit.index].id, offset: hit.offset }; ed.setCaret(c); ed.#record(before, c, null); return; }
        }
        if (how !== 'native') { paint(el, text, { plain }); select(el, sel); }
        ed.views.get(id).shown = text;
        ed.#record(before, { id, offset: sel[0], end: sel[1] }, how === 'type' || how === 'native' ? `type:${id}` : null);
        if (ed.blocks.at(-1) === b && b.type !== 'paragraph') { ops.ensureTail(ed.blocks); ed.render(); }
        ed.slash.track(el, text, sel);
      },
    };
  }

  tableHost(id) {
    const ed = this;
    const index = () => ed.blocks.findIndex((b) => b.id === id);
    return {
      change(text, key, caret, live) {
        const before = ed.snap;
        ed.blocks[index()].text = text;
        if (!live) ed.render();
        if (caret && !live) ed.setCaret({ id, offset: 0, cell: caret });
        ed.#record(before, { id, offset: 0, cell: caret }, key && `${id}:${key}`);
      },
      leave(dir, x) { ed.#enter(index() + dir, dir, x); },
    };
  }

  // --- typing ----------------------------------------------------------------------------------

  #beforeInput(e) {
    const el = e.target;
    const f = el.field;
    if (!f || e.isComposing) return;
    const type = e.inputType;
    if (type === 'historyUndo' || type === 'historyRedo') { e.preventDefault(); this.app[type === 'historyUndo' ? 'undo' : 'redo'](); return; }
    if (type.startsWith('format')) { e.preventDefault(); return; }
    const sel = selectionIn(el) ?? [0, 0];
    if (type === 'insertParagraph' || type === 'insertLineBreak') {
      e.preventDefault();
      if (this.slash.commit()) return;
      this.#enterKey(el, sel, type === 'insertLineBreak');
      return;
    }
    if (type.startsWith('delete') && sel[0] === sel[1]) {
      if (type.endsWith('Backward') && sel[0] === 0) { e.preventDefault(); this.#joinBack(el); return; }
      if (type.endsWith('Forward') && sel[0] === f.text.length) { e.preventDefault(); this.#joinNext(el); return; }
    }
    // With hidden markers around, or a selection, make the edit on the source ourselves.
    if (!hasMarkup(el) || !e.cancelable) return;
    let range = sel;
    if (type === 'deleteContentBackward' || type === 'deleteContentForward') {
      if (sel[0] === sel[1]) range = type.endsWith('Backward') ? [step(f.text, sel[0], -1), sel[0]] : [sel[0], step(f.text, sel[0], 1)];
    } else if (type.startsWith('delete') || type === 'insertReplacementText') {
      const t = e.getTargetRanges()[0];
      if (t) {
        const r = document.createRange();
        r.setStart(t.startContainer, t.startOffset);
        r.setEnd(t.endContainer, t.endOffset);
        const len = r.toString().length;
        const lead = document.createRange();
        lead.selectNodeContents(el);
        lead.setEnd(t.startContainer, t.startOffset);
        range = [lead.toString().length, lead.toString().length + len];
      }
    }
    const data = type.startsWith('delete') ? '' : e.data ?? e.dataTransfer?.getData('text/plain');
    if (data === null || data === undefined) return;
    e.preventDefault();
    const text = f.text;
    const at = range[0] + data.length;
    f.set(text.slice(0, range[0]) + data + text.slice(range[1]), [at, at], 'type');
  }

  #input(e) {
    const el = e.target;
    const f = el.field;
    if (!f || e.isComposing) return;
    const text = el.textContent;
    const sel = selectionIn(el) ?? [text.length, text.length];
    const simple = f.plain || (!hasMarkup(el) && !spans(text).length);
    if (simple) { el.spanList = []; el.classList.toggle('empty', !text); }
    f.set(text, sel, simple && !text.endsWith('\n') ? 'native' : 'type');
  }

  #enterKey(el, sel, soft) {
    const index = this.#indexOf(el);
    const f = el.field;
    if (!f.multiline) return;
    if (!soft) {
      let hit = null;
      const b = this.blocks[index];
      if (!['code', 'quote', 'callout'].includes(b.type) || (sel[0] === b.text.length && b.text.endsWith('\n') && b.type !== 'code')) {
        this.change((bl) => { hit = ops.returnKey(bl, index, sel); return hit; });
        if (hit !== 'newline') return;
      }
    }
    const text = f.text;
    f.set(`${text.slice(0, sel[0])}\n${text.slice(sel[1])}`, [sel[0] + 1, sel[0] + 1], 'edit');
  }

  #joinBack(el) {
    const index = this.#indexOf(el);
    if (!el.field.multiline) return;
    const trial = structuredClone(this.blocks);
    if (ops.backspaceAtStart(trial, index)) this.change((b) => ops.backspaceAtStart(b, index));
  }

  #joinNext(el) {
    const index = this.#indexOf(el);
    if (!el.field.multiline) return;
    const trial = structuredClone(this.blocks);
    if (ops.deleteAtEnd(trial, index)) this.change((b) => ops.deleteAtEnd(b, index));
  }

  /** Changes the selected text: fn(text, sel) → { text, sel }. */
  apply(fn) {
    const el = this.active();
    const sel = el && (selectionIn(el) ?? [0, 0]);
    if (!el || el.field.plain) return;
    const out = fn(el.field.text, sel);
    if (out) el.field.set(out.text, out.sel, 'edit');
  }

  #key(e) {
    if (e.isComposing || e.defaultPrevented) return;
    if (this.slash.key(e)) return;
    if (this.picked && this.#pickedKey(e)) return;
    const el = e.target;
    const f = el.field;
    if (!f) return;
    const index = this.#indexOf(el);
    const b = this.blocks[index];
    const sel = selectionIn(el) ?? [0, 0];
    const flat = sel[0] === sel[1];
    const stop = () => { e.preventDefault(); e.stopPropagation(); };
    const letter = e.key.toLowerCase();
    if (/^(Arrow|Home$|End$|Page)/.test(e.key)) this.app.history.seal();

    if (mod(e) && !e.altKey) {
      if (!f.plain) {
        const style = !e.shiftKey ? { b: 'bold', i: 'italic', e: 'code' }[letter] : { x: 'strike', s: 'strike' }[letter];
        if (style) { stop(); this.apply((t, s) => toggleStyle(t, s, style)); return; }
        if (e.shiftKey && letter === 'h') { stop(); this.apply(toggleHighlight); return; }
        if (letter === 'k' && !e.shiftKey && !flat) { stop(); this.format.editLink(); return; }
      }
      if (letter === 'a' && (sel[0] > 0 || sel[1] < f.text.length) && f.text) { stop(); select(el, [0, f.text.length]); return; }
      if (letter === 'a') { stop(); this.#pick([0, this.blocks.length]); return; }
      if (e.key === 'Enter' && b.type === 'todo') { stop(); this.#toggle(index); return; }
      if (e.shiftKey && (e.key === 'ArrowUp' || e.key === 'ArrowDown') && f.multiline) { stop(); this.moveBy(index, e.key === 'ArrowUp' ? -1 : 1); return; }
      return;
    }
    // Around hidden markers the browser would jump over them: walk the source one character at a time.
    if (flat && hasMarkup(el) && !e.shiftKey && !e.altKey && !e.ctrlKey && (e.key === 'ArrowLeft' ? sel[0] > 0 : e.key === 'ArrowRight' && sel[0] < f.text.length)) {
      stop();
      const at = step(f.text, sel[0], e.key === 'ArrowLeft' ? -1 : 1);
      select(el, [at, at]);
      return;
    }
    if (!f.multiline) return; // table cells handle the rest themselves
    if (e.key === 'Enter') { stop(); this.#enterKey(el, sel, e.shiftKey); return; }
    if (e.key === 'Backspace' && flat && sel[0] === 0 && !e.altKey) { stop(); this.#joinBack(el); return; }
    if (e.key === 'Delete' && flat && sel[0] === f.text.length) { stop(); this.#joinNext(el); return; }
    if (e.key === 'Escape') { stop(); this.#pick([index, index + 1]); return; }
    if (e.key === 'Tab') {
      if (b.type === 'code') { stop(); if (!e.shiftKey) f.set(`${f.text.slice(0, sel[0])}  ${f.text.slice(sel[1])}`, [sel[0] + 2, sel[0] + 2], 'edit'); return; }
      stop();
      if (isList(b)) { const trial = structuredClone(this.blocks); const go = e.shiftKey ? ops.outdent : ops.indent; if (go(trial, index)) this.change((bl) => { go(bl, index); return { index, offset: sel[0] }; }); }
      return;
    }
    if (e.altKey || e.ctrlKey || e.metaKey) return;
    if (e.shiftKey) {
      if (e.key === 'ArrowDown' && sel[1] === f.text.length && onEdgeLine(el, false)) { stop(); this.#pick([index, index + 2], index); }
      if (e.key === 'ArrowUp' && sel[0] === 0 && index > 0 && onEdgeLine(el, true)) { stop(); this.#pick([index - 1, index + 1], index); }
      return;
    }
    if (e.key === 'ArrowUp' && onEdgeLine(el, true)) { stop(); this.#enter(index - 1, -1, caretRect(el).left); }
    if (e.key === 'ArrowDown' && onEdgeLine(el, false) && index + 1 < this.blocks.length) { stop(); this.#enter(index + 1, 1, caretRect(el).left); }
    if (e.key === 'ArrowLeft' && flat && sel[0] === 0) { stop(); this.#enter(index - 1, -1, 1e5); }
    if (e.key === 'ArrowRight' && flat && sel[0] === f.text.length && index + 1 < this.blocks.length) { stop(); this.#enter(index + 1, 1, 0); }
  }

  #selection() {
    const el = this.active();
    if (this.shownIn && this.shownIn !== el) { reveal(this.shownIn, null); this.shownIn = null; }
    if (!el) { this.format.hide(); return; }
    const sel = selectionIn(el);
    if (!sel) return;
    reveal(el, sel);
    this.shownIn = el;
    if (this.pressing) return;
    if (sel[0] !== sel[1] && !el.field.plain) this.format.show(el, sel); else this.format.hide();
    this.slash.moved(el, sel);
  }

  #afterBlur() { if (!this.active()) { if (this.shownIn) reveal(this.shownIn, null); this.shownIn = null; if (!this.format.busy) this.format.hide(); } }

  // --- whole blocks ----------------------------------------------------------------------------

  #pick(range, anchor) {
    if (range) range = [Math.max(0, range[0]), Math.min(this.blocks.length, range[1] ?? range[0] + 1)];
    this.picked = range;
    this.anchor = range ? anchor ?? range[0] : null;
    this.blocks.forEach((b, i) => this.views.get(b.id)?.el.classList.toggle('sel', Boolean(range) && i >= range[0] && i < range[1]));
    if (range) { getSelection().removeAllRanges(); this.list.focus({ preventScroll: true }); this.format.hide(); this.slash.hide(); }
  }

  #pickedKey(e) {
    const [from, to] = this.picked;
    const stop = () => { e.preventDefault(); e.stopPropagation(); };
    if (mod(e)) {
      if (e.key.toLowerCase() === 'a') { stop(); this.#pick([0, this.blocks.length]); return true; }
      if (e.shiftKey && e.key.startsWith('Arrow')) { stop(); this.moveBy(from, e.key === 'ArrowUp' ? -1 : 1, to); return true; }
      return false;
    }
    if (e.key === 'Escape') { stop(); this.#pick(null); this.list.blur(); return true; }
    if (e.key === 'Backspace' || e.key === 'Delete') { stop(); this.remove(from, to); return true; }
    if (e.key === 'Enter') { stop(); this.#pick(null); this.#enter(to - 1, -1, 1e5); return true; }
    if (e.key === 'Tab') { stop(); this.change((b) => { for (let i = from; i < to; i += 1) if (i === from || b[i].indent === b[from].indent) (e.shiftKey ? ops.outdent : ops.indent)(b, i); }); this.#pick([from, to]); return true; }
    if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
      stop();
      const d = e.key === 'ArrowUp' ? -1 : 1;
      if (e.shiftKey) {
        const a = this.anchor;
        let head = from < a ? from : to - 1;
        head = Math.max(0, Math.min(this.blocks.length - 1, head + d));
        this.#pick([Math.min(a, head), Math.max(a, head) + 1], a);
      } else { const i = Math.max(0, Math.min(this.blocks.length - 1, d < 0 ? from - 1 : to)); this.#pick([i, i + 1]); }
      this.views.get(this.blocks[d < 0 ? this.picked[0] : this.picked[1] - 1].id).el.scrollIntoView({ block: 'nearest' });
      return true;
    }
    return false;
  }

  remove(from, to) {
    this.#pick(null);
    this.change((b) => { b.splice(from, to - from); const i = Math.max(0, from - 1); if (!b.length) b.push(block()); return { index: i, offset: hasInline(b[i]) ? b[i].text.length : 0 }; });
  }

  moveBy(index, dir, end = ops.subtreeEnd(this.blocks, index)) {
    const target = dir < 0 ? index - 1 : end + 1;
    if (target < 0 || target > this.blocks.length) return;
    const was = this.picked;
    const caret = this.#caret();
    let at;
    this.change((b) => { at = ops.move(b, index, end, target); });
    if (was) this.#pick([at, at + end - index]); else if (caret) this.setCaret(caret);
  }

  #range(index) { return this.picked && index >= this.picked[0] && index < this.picked[1] ? this.picked : [index, ops.subtreeEnd(this.blocks, index)]; }

  turnInto(index, type, extra = {}) {
    const [from, to] = this.picked && index >= this.picked[0] && index < this.picked[1] ? this.picked : [index, index + 1];
    this.change((b) => {
      let at;
      for (let i = to - 1; i >= from; i -= 1) at = ops.convert(b, i, type, { ...extra });
      return at;
    });
  }

  blockMenu(index) {
    const [from, to] = this.#range(index);
    const b = this.blocks[index];
    const many = this.picked && to - from > 1;
    const textual = this.blocks.slice(from, to).some(hasInline);
    const recolor = (background) => (color) => this.change((bl) => { for (let i = from; i < to; i += 1) if (hasInline(bl[i]) && bl[i].text) bl[i].text = setColor(bl[i].text, [0, bl[i].text.length], color, background).text; });
    return [
      b.type !== 'image' && b.type !== 'pdf' && b.type !== 'table' ? { label: 'Turn into', icon: 'text', items: TURN_INTO.map((t) => ({ label: t.title, icon: t.icon, run: () => this.turnInto(index, t.type, t.extra) })) } : null,
      textual ? { label: 'Text color', icon: 'color', items: colorItems(recolor(false), false) } : null,
      textual ? { label: 'Background', icon: 'cover', items: colorItems(recolor(true), true) } : null,
      { label: 'Duplicate', icon: 'copy', run: () => this.change((bl) => { bl.splice(to, 0, ...structuredClone(bl.slice(from, to)).map((x) => ({ ...x, id: block().id }))); }) },
      { label: 'Copy as Markdown', icon: 'code', run: () => copyText(this.#markdown(from, to)) },
      { label: 'Move up', icon: 'up', key: keys('shift', 'mod', '↑'), disabled: from === 0, run: () => this.moveBy(from, -1, to) },
      { label: 'Move down', icon: 'dn', key: keys('shift', 'mod', '↓'), disabled: to >= this.blocks.length, run: () => this.moveBy(from, 1, to) },
      textual ? { label: 'Edit with AI', icon: 'spark', run: () => this.app.transform({ text: this.#markdown(from, to), replace: (md) => this.replaceBlocks(from, to, md), insert: (md) => this.insertAfter(to - 1, md) }) } : null,
      '-', { label: many ? 'Delete blocks' : 'Delete', icon: 'trash', danger: true, run: () => this.remove(from, to) },
    ];
  }

  #markdown(from, to) { return serialize(this.blocks.slice(from, to).map((b) => (b.type === 'table' ? { ...b, text: withoutWidths(b.text) } : b))); }

  // --- inserting -------------------------------------------------------------------------------

  /** Puts Markdown after a block, or in place of it when it is an empty paragraph. */
  insertAfter(index, markdown) { this.change((b) => ops.insertMarkdown(b, Math.min(index, b.length - 1), markdown)); }
  insertAtEnd(markdown) { this.insertAfter(this.blocks.length - 1, markdown); }

  replaceBlocks(from, to, markdown) {
    this.change((b) => { const fresh = parse(markdown); b.splice(from, to - from, ...fresh); return fresh.length ? { index: from + fresh.length - 1, offset: fresh.at(-1).text.length } : null; });
  }

  currentIndex() { const i = this.#indexOf(document.activeElement); return i >= 0 ? i : this.picked ? this.picked[1] - 1 : this.lastIndex ?? this.blocks.length - 1; }

  async addFiles(files, index = this.currentIndex()) {
    const id = this.blocks[Math.max(0, Math.min(index, this.blocks.length - 1))]?.id;
    const page = this.pageId;
    for (const file of files) {
      toast(`Uploading ${file.name || 'picture'}…`, { stay: 60000 });
      try {
        const f = await upload(file);
        const md = f.mime_type === 'application/pdf' ? f.markdown.replace(/^!?\[(?:📄 )?/, '[📄 ') : f.markdown;
        if (this.pageId !== page) { toast('The upload finished, but this page is no longer open.', { error: true }); return; }
        const at = this.blocks.findIndex((b) => b.id === id);
        this.insertAfter(at < 0 ? this.blocks.length - 1 : at, md);
        toast('Added to the page');
      } catch (e) { toast(e.message, { error: true }); }
    }
  }

  async pickAndAdd(accept, index = this.currentIndex()) { this.addFiles(await pickFiles(accept), index); }

  async readText(index = this.currentIndex()) {
    const [file] = await pickFiles('image/*,application/pdf', false);
    if (!file) return;
    const page = this.pageId;
    toast(`Reading the text in ${file.name}…`, { stay: 120000 });
    try {
      const r = await importText(file);
      if (!r.text.trim()) { toast('No text was found in that file.', { error: true }); return; }
      if (this.pageId === page) this.insertAfter(index, r.text);
      toast(`Added ${r.chars.toLocaleString()} characters`);
    } catch (e) { toast(e.message, { error: true }); }
  }

  #addBelow(index) {
    if (index === undefined) return;
    this.change((b) => { if (isEmptyParagraph(b[index])) return { index, offset: 0 }; b.splice(index + 1, 0, block()); return { index: index + 1, offset: 0 }; });
    this.slash.openHere();
  }

  #toggle(index) { this.change((b) => { b[index].checked = !b[index].checked; const c = this.#caret(); return c?.id === b[index].id ? { index, offset: c.offset } : null; }); }

  // --- clipboard -------------------------------------------------------------------------------

  #copy(e, cut) {
    const el = this.active();
    const put = (text, html) => { e.clipboardData.setData('text/plain', text); if (html) e.clipboardData.setData('text/html', html); e.preventDefault(); };
    if (this.picked) {
      const [from, to] = this.picked;
      put(this.#markdown(from, to), blocksToHtml(this.blocks.slice(from, to)));
      if (cut) this.remove(from, to);
      return;
    }
    const table = this.views.get(this.blocks[this.#indexOf(document.activeElement)]?.id)?.table;
    const range = table?.rangeText();
    if (range) { put(range.text, range.html); if (cut) table.clearRange(); return; }
    const sel = el && selectionIn(el);
    if (!sel || sel[0] === sel[1]) return;
    const f = el.field;
    const text = f.text.slice(...sel);
    put(text, f.plain ? null : h('div', renderInline(text)).innerHTML);
    if (cut) f.set(f.text.slice(0, sel[0]) + f.text.slice(sel[1]), [sel[0], sel[0]], 'edit');
  }

  #paste(e) {
    const data = e.clipboardData;
    const files = [...data.files].filter((f) => /^image\/|pdf$/.test(f.type));
    const text = data.getData('text/plain').replace(/\r\n?/g, '\n');
    if (files.length && !text) { e.preventDefault(); this.addFiles(files); return; }
    const el = this.active();
    const table = this.views.get(this.blocks[this.#indexOf(document.activeElement)]?.id)?.table;
    if (table?.paste(text)) { e.preventDefault(); return; }
    if (this.picked) { e.preventDefault(); const [from, to] = this.picked; this.#pick(null); this.replaceBlocks(from, to, text); return; }
    if (!el) return;
    e.preventDefault();
    const f = el.field;
    const sel = selectionIn(el) ?? [0, 0];
    const inline = (t) => f.set(f.text.slice(0, sel[0]) + t + f.text.slice(sel[1]), [sel[0] + t.length, sel[0] + t.length], 'edit');
    if (f.plain) { inline(text); return; }
    if (/^https?:\/\/\S+$/.test(text.trim()) && sel[0] !== sel[1]) { const r = setLink(f.text, sel, text.trim()); f.set(r.text, r.sel, 'edit'); return; }
    if (!f.multiline) { inline(text.replaceAll('\n', ' ').trim()); return; }
    const html = data.getData('text/html');
    // Text copied from Paperloft or a Markdown editor is already Markdown; a web page is converted.
    const markdown = html && !/(^|\n)(#{1,3} |[-*] |\d+\. |> |\||```)|\*\*|\]\(/.test(text) ? htmlToMarkdown(html) ?? text : text;
    const fresh = parse(markdown);
    if (fresh.length < 2 && (!fresh.length || fresh[0].type === 'paragraph')) { inline(fresh[0]?.text ?? text); return; }
    const index = this.#indexOf(el);
    this.change((b) => {
      const cur = b[index];
      const after = cur.text.slice(sel[1]);
      cur.text = cur.text.slice(0, sel[0]);
      if (after.trim()) fresh.push(block('paragraph', after));
      const start = isEmptyParagraph(cur) ? index : index + 1;
      b.splice(start, start === index ? 1 : 0, ...fresh);
      const last = start + fresh.length - 1 - (after.trim() ? 1 : 0);
      return { index: last, offset: hasInline(b[last]) ? b[last].text.length : 0 };
    });
  }

  // --- mouse -----------------------------------------------------------------------------------

  #press(e) {
    this.app.history.seal();
    if (e.button !== 0 || e.pointerType !== 'mouse') { if (this.picked) this.#pick(null); return; }
    const start = this.#indexOf(e.target);
    if (e.shiftKey && this.picked) { e.preventDefault(); this.#pick([Math.min(this.anchor, start), Math.max(this.anchor, start) + 1], this.anchor); return; }
    if (this.picked) this.#pick(null);
    if (e.target.closest('button, input, select, a, iframe')) return;
    this.pressing = true;
    const inTable = Boolean(e.target.closest('.table-box'));
    const move = (m) => {
      if (inTable || start < 0) return;
      const i = this.#rowAt(m.clientY);
      if (!this.picked && i === start) return;
      m.preventDefault();
      this.#pick([Math.min(start, i), Math.max(start, i) + 1], start);
    };
    const up = () => { removeEventListener('pointermove', move); removeEventListener('pointerup', up); this.pressing = false; this.#selection(); };
    addEventListener('pointermove', move);
    addEventListener('pointerup', up);
  }

  #rowAt(y) {
    let lo = 0;
    let hi = this.blocks.length - 1;
    while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (this.views.get(this.blocks[mid].id).el.getBoundingClientRect().top <= y) lo = mid; else hi = mid - 1; }
    return lo;
  }

  #click(e) {
    const i = this.#indexOf(e.target);
    if (i < 0) return;
    this.lastIndex = i;
    const link = e.target.closest('.ln');
    if (link?.dataset.url && getSelection().isCollapsed) {
      const page = pageIdFromUrl(link.dataset.url);
      if (page || mod(e)) { e.preventDefault(); this.app.follow(link.dataset.url, mod(e)); return; }
    }
    if (e.target.closest('.check')) this.#toggle(i);
  }

  #hover(e) {
    if (this.dragging) return;
    const i = this.#rowAt(e.clientY);
    const v = this.views.get(this.blocks[i]?.id);
    if (!v) return;
    this.hovered = i;
    const first = v.text ?? v.el;
    const line = v.text ? parseFloat(getComputedStyle(first).lineHeight) || 26 : 26;
    const box = this.el.getBoundingClientRect();
    const top = first.getBoundingClientRect().top - box.top + (v.text ? parseFloat(getComputedStyle(first).paddingTop) : 0);
    this.gutter.style.transform = `translate(0, ${top + line / 2 - 14}px)`;
    this.gutter.classList.add('on');
  }

  #dropIndex(y) {
    const i = this.#rowAt(y);
    const r = this.views.get(this.blocks[i].id).el.getBoundingClientRect();
    return y > r.top + r.height / 2 ? i + 1 : i;
  }

  #showLine(i) {
    const box = this.el.getBoundingClientRect();
    const v = this.views.get(this.blocks[Math.min(i, this.blocks.length - 1)].id).el.getBoundingClientRect();
    this.line.hidden = false;
    this.line.style.transform = `translateY(${(i < this.blocks.length ? v.top : v.bottom) - box.top - 1}px)`;
  }

  #grip(e) {
    e.preventDefault();
    const index = this.hovered;
    if (index === undefined) return;
    const anchor = e.currentTarget;
    const [from, to] = this.#range(index);
    const y0 = e.clientY;
    let target = null;
    const move = (m) => {
      if (target === null && Math.abs(m.clientY - y0) < 5) return;
      this.dragging = true;
      for (let i = from; i < to; i += 1) this.views.get(this.blocks[i].id).el.classList.add('drag');
      target = this.#dropIndex(m.clientY);
      this.#showLine(target);
      const edge = m.clientY < 120 ? -12 : m.clientY > innerHeight - 60 ? 12 : 0;
      if (edge) this.app.scroller.scrollBy(0, edge);
    };
    const up = () => {
      removeEventListener('pointermove', move);
      removeEventListener('pointerup', up);
      this.dragging = false;
      this.line.hidden = true;
      for (const el of this.list.querySelectorAll('.drag')) el.classList.remove('drag');
      if (target === null) { if (!this.picked) this.#pick([from, to]); menu(anchor, this.blockMenu(index)); return; }
      if (target < from || target > to) { const n = to - from; let at; this.change((b) => { at = ops.move(b, from, to, target); }); if (this.picked) this.#pick([at, at + n]); }
    };
    addEventListener('pointermove', move);
    addEventListener('pointerup', up);
  }

  #drop(e) {
    this.line.hidden = true;
    e.preventDefault(); // text dropped from elsewhere would skip the block list
    const files = [...e.dataTransfer.files].filter((f) => /^image\/|pdf$/.test(f.type));
    if (files.length) this.addFiles(files, Math.max(0, this.#dropIndex(e.clientY) - 1));
    else if (e.dataTransfer.files.length) toast('Only pictures and PDFs can be added.', { error: true });
  }

  // --- for the panel -----------------------------------------------------------------------------

  headings() { return this.blocks.filter((b) => b.type === 'heading' && b.text.trim()).map((b) => ({ id: b.id, level: b.level, text: b.text })); }
  reveal(id) { const el = this.views.get(id)?.el; el?.scrollIntoView({ behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth', block: 'start' }); }
  insertPageLink(page) { const el = this.active(); const link = pageLink(page.title, page.id); if (el) this.apply((t, [a, b]) => ({ text: t.slice(0, a) + link + t.slice(b), sel: [a + link.length, a + link.length] })); else this.insertAtEnd(link); }

  /** The selected text, or the whole page, for an AI action; with ways to put the answer back. */
  aiTarget() {
    if (this.picked) { const [from, to] = this.picked; return { text: this.#markdown(from, to), part: true, replace: (md) => this.replaceBlocks(from, to, md), insert: (md) => this.insertAfter(to - 1, md) }; }
    const el = this.active();
    const sel = el && selectionIn(el);
    if (sel && sel[0] !== sel[1]) {
      const id = this.blocks[this.#indexOf(el)].id;
      const text = el.field.text.slice(...sel);
      return {
        text, part: true,
        replace: (md) => { const t = md.trim().replaceAll(/\n+/g, el.field.multiline ? '\n' : ' '); el.focus(); el.field.set(el.field.text.slice(0, sel[0]) + t + el.field.text.slice(sel[1]), [sel[0], sel[0] + t.length], 'edit'); },
        insert: (md) => this.insertAfter(this.blocks.findIndex((b) => b.id === id), md),
      };
    }
    return { text: serialize(this.blocks), part: false, replace: (md) => this.replaceBlocks(0, this.blocks.length, md), insert: (md) => this.insertAtEnd(md) };
  }
}

// --- one view per kind of block -----------------------------------------------------------------

const PLACEHOLDER = { bullet: 'List', numbered: 'List', todo: 'To-do', quote: 'Quote', callout: 'Callout', paragraph: 'Type / for commands' };

function textView(ed, b, el) {
  const lead = h('div.lead');
  const text = h('div.t', { spellcheck: true });
  text.field = ed.field(text, b.id);
  editable(text);
  el.append(lead, text);
  const v = { text };
  let key = null;
  v.sync = (x, label) => {
    const k = `${x.type}${x.level ?? ''}${x.checked ?? ''}${x.tone ?? ''}${x.indent ?? 0}|${label ?? ''}`;
    if (k !== key) {
      key = k;
      el.className = `b b-${x.type}${x.level ? ` h${x.level}` : ''}${x.checked ? ' done' : ''}${x.tone ? ` tone-${x.tone.toLowerCase()}` : ''}${el.classList.contains('sel') ? ' sel' : ''}`;
      el.style.setProperty('--in', x.indent ?? 0);
      text.dataset.ph = x.type === 'heading' ? `Heading ${x.level}` : PLACEHOLDER[x.type];
      if (x.type === 'heading') { text.setAttribute('role', 'heading'); text.setAttribute('aria-level', x.level + 1); } else { text.setAttribute('role', 'textbox'); text.removeAttribute('aria-level'); }
      lead.replaceChildren(...leadFor(ed, x, label));
    }
    if (v.shown !== x.text) { v.shown = x.text; paint(text, x.text); }
  };
  return v;
}

function leadFor(ed, b, label) {
  if (b.type === 'bullet') return [h('span.dot', { class: `d${b.indent % 3}` })];
  if (b.type === 'numbered') return [h('span.num', `${label}.`)];
  if (b.type === 'todo') return [h('button.check', { role: 'checkbox', 'aria-checked': String(b.checked), 'aria-label': 'Done', tabIndex: -1 }, icon('check', 14))];
  if (b.type === 'callout') {
    return [h('button.tone', { title: 'Change the callout', 'aria-label': `${b.tone.toLowerCase()} callout`, tabIndex: -1, onclick: (e) => menu(e.currentTarget, CALLOUTS.map((t) => ({ label: t[0] + t.slice(1).toLowerCase(), icon: t, checked: t === b.tone, run: () => ed.change((bl) => { bl.find((x) => x.id === b.id).tone = t; }) }))) }, icon(b.tone))];
  }
  return [];
}

function plainText(ed, b, cls) {
  const text = h(`div.t.${cls}`, { spellcheck: false, role: 'textbox', 'aria-multiline': 'true' });
  text.field = ed.field(text, b.id, true);
  editable(text);
  return text;
}

function rawView(ed, b, el) { // pipes that are not a table yet
  el.className = 'b b-raw';
  const text = plainText(ed, b, 'mono');
  el.append(text);
  const v = { text, sync(x) { if (v.shown !== x.text) { v.shown = x.text; paint(text, x.text, { plain: true }); } } };
  return v;
}

function codeView(ed, b, el) {
  el.className = 'b b-code';
  const text = plainText(ed, b, 'mono');
  text.dataset.ph = 'Code';
  const lang = h('input.lang', { placeholder: 'language', 'aria-label': 'Code language', spellcheck: false, size: 10, onchange: () => ed.change((bl) => { bl.find((x) => x.id === b.id).lang = lang.value.replace(/[`\s]/g, ''); }) });
  el.append(h('div.code-bar', lang, iconButton('copy', 'Copy the code', () => copyText(text.field.text, 'Code copied'))), text);
  const v = { text, sync(x) { if (document.activeElement !== lang) lang.value = x.lang ?? ''; if (v.shown !== x.text) { v.shown = x.text; paint(text, x.text, { plain: true }); } } };
  return v;
}

function dividerView(ed, b, el) { el.className = 'b b-divider'; el.append(h('hr')); return { sync() {} }; }

function gridView(ed, b, el) {
  el.className = 'b b-table';
  const table = new TableView(ed.tableHost(b.id));
  el.append(table.el);
  return { table, sync: (x) => table.sync(x.text) };
}

const setText = (ed, id, text) => ed.change((bl) => { bl.find((x) => x.id === id).text = text; });

function imageView(ed, b, el) {
  el.className = 'b b-image';
  let shown = null;
  const swap = async () => {
    const [file] = await pickFiles('image/*', false);
    if (!file) return;
    try { setText(ed, b.id, (await upload(file)).markdown); } catch (e) { toast(e.message, { error: true }); }
  };
  return {
    sync(x) {
      if (shown === x.text) return;
      shown = x.text;
      const img = imageInLine(x.text);
      const src = img && mediaSrc(img.url);
      if (!src) {
        const link = h('input', { placeholder: 'Paste a picture’s link', 'aria-label': 'Picture link', onkeydown: (e) => { if (e.key === 'Enter') { e.preventDefault(); link.onchange(); } }, onchange: () => { const u = link.value.trim(); if (/^https?:\/\/[^\s)]+$/.test(u)) setText(ed, b.id, `![](${u})`); else if (u) toast('That is not a link to a picture.', { error: true }); } });
        el.replaceChildren(h('div.media-empty', icon('image'), h('button.btn.small', { onclick: swap }, 'Choose a picture'), h('span', 'or'), link));
        return;
      }
      const alt = h('input.caption', { value: img.alt, placeholder: 'Add a caption', 'aria-label': 'Caption', onchange: () => setText(ed, b.id, `![${alt.value.replace(/[[\]]/g, '')}](${img.url})`) });
      const pic = h('img', { src, alt: img.alt, loading: 'lazy', onerror: () => { pic.replaceWith(h('div.media-empty', icon('warn'), 'This picture could not be loaded.')); } });
      el.replaceChildren(h('figure', h('div.media-tools', iconButton('image', 'Replace the picture', swap), h('a.ib', { href: src, target: '_blank', rel: 'noopener', title: 'Open the picture', 'aria-label': 'Open the picture' }, icon('open'))), pic, alt));
    },
  };
}

function pdfView(ed, b, el) {
  el.className = 'b b-pdf';
  let shown = null;
  return {
    sync(x) {
      if (shown === x.text) return;
      shown = x.text;
      const pdf = pdfInLine(x.text);
      const src = `/api/v1/files/${pdf.id}`;
      const frame = h('div.pdf-frame');
      const show = h('button.btn.small', { onclick: () => { const open = frame.childElementCount > 0; frame.replaceChildren(...(open ? [] : [h('iframe', { src: `${src}#view=FitH`, title: pdf.name })])); show.textContent = open ? 'Read here' : 'Hide'; } }, 'Read here');
      el.replaceChildren(h('div.pdf-head', icon('pdf'), h('span.name', pdf.name), show, h('a.btn.small', { href: src, target: '_blank', rel: 'noopener' }, 'Open')), frame);
      // On a wide screen the document is simply there; phones get it on a tap.
      if (matchMedia('(min-width: 900px)').matches) show.click();
    },
  };
}
