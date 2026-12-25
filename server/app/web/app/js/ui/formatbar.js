// The bar over selected text.
import { h, icon, menu, keys, popover } from './dom.js';
import { colorItems } from './tableview.js';
import { selectionIn, select } from './richtext.js';
import { TURN_INTO } from './slash.js';
import { activeStyles, linkAtSelection, setColor, setLink, toggleHighlight, toggleStyle } from '../core/inline.js';

export class FormatBar {
  constructor(editor) {
    this.ed = editor;
    const b = (name, ic, label, run) => h('button.ib', { title: label, 'aria-label': label, data: { on: name }, onpointerdown: (e) => { e.preventDefault(); run(e.currentTarget); } }, icon(ic));
    const style = (k) => () => editor.apply((t, s) => toggleStyle(t, s, k));
    this.turn = h('button.turn', { title: 'Turn into', onpointerdown: (e) => { e.preventDefault(); this.#menu(e.currentTarget, this.#turnItems()); } }, h('span'), icon('down', 14));
    this.el = h('div.format', { role: 'toolbar', 'aria-label': 'Text style', hidden: true }, this.turn,
      b('bold', 'bold', `Bold ${keys('mod', 'B')}`, style('bold')),
      b('italic', 'italic', `Italic ${keys('mod', 'I')}`, style('italic')),
      b('strike', 'strike', `Strikethrough ${keys('shift', 'mod', 'X')}`, style('strike')),
      b('code', 'code', `Code ${keys('mod', 'E')}`, style('code')),
      b('highlight', 'mark', `Highlight ${keys('shift', 'mod', 'H')}`, () => editor.apply(toggleHighlight)),
      b('color', 'color', 'Color', (el) => this.#menu(el, [{ head: 'Text' }, ...colorItems((c) => this.#color(c, false), false), { head: 'Background' }, ...colorItems((c) => this.#color(c, true), true)])),
      b('link', 'link', `Link ${keys('mod', 'K')}`, () => this.editLink()),
      b('ai', 'spark', 'Edit with AI', () => editor.app.transform(editor.aiTarget())));
    document.body.append(this.el);
  }

  show(el, sel) {
    if (this.busy) return;
    this.target = { el, sel };
    const { on } = activeStyles(el.field.text, sel);
    for (const b of this.el.querySelectorAll('[data-on]')) b.setAttribute('aria-pressed', String(on.has(b.dataset.on)));
    const block = this.ed.blocks.find((b) => b.id === el.closest('.b')?.dataset.id);
    this.turn.hidden = !el.field.multiline;
    if (block) this.turn.firstChild.textContent = TURN_INTO.find((t) => t.type === block.type && (t.extra?.level ?? null) === (block.level ?? null))?.title ?? 'Text';
    const r = getSelection().getRangeAt(0).getBoundingClientRect();
    if (!r.width && !r.height) return;
    this.el.hidden = false;
    const w = this.el.offsetWidth;
    const above = r.top - this.el.offsetHeight - 8;
    this.el.style.left = `${Math.max(8, Math.min(r.left + r.width / 2 - w / 2, innerWidth - w - 8))}px`;
    this.el.style.top = `${above > 60 ? above : Math.min(r.bottom + 8, innerHeight - 50)}px`;
  }

  hide() { this.el.hidden = true; }

  #back() { if (this.target?.el.isConnected) select(this.target.el, this.target.sel); }

  /** A menu takes the focus, so keep the selection and give it back before the change. */
  #menu(anchor, items) {
    const { el } = this.target;
    this.target.sel = selectionIn(el) ?? this.target.sel;
    this.busy = true;
    const wrap = (it) => (it.run ? { ...it, run: () => { this.busy = false; this.#back(); it.run(); } } : it);
    menu(anchor, items.map(wrap), { onclose: () => { this.busy = false; this.#back(); } });
  }

  #color(c, background) { this.ed.apply((t, s) => setColor(t, s, c, background)); }

  #turnItems() {
    const index = this.ed.blocks.findIndex((b) => b.id === this.target.el.closest('.b').dataset.id);
    return TURN_INTO.map((t) => ({ label: t.title, icon: t.icon, run: () => this.ed.turnInto(index, t.type, t.extra) }));
  }

  editLink() {
    const el = this.ed.active();
    const sel = selectionIn(el);
    const { field } = el;
    const now = linkAtSelection(field.text, sel);
    const rect = getSelection().getRangeAt(0).getBoundingClientRect();
    this.busy = true;
    this.hide();
    const put = (url) => { const r = setLink(field.text, sel, url); pop.close(); field.set(r.text, url ? [r.end, r.end] : r.sel, 'edit'); };
    const input = h('input', { value: now?.url ?? '', placeholder: 'Paste a link', 'aria-label': 'Link address', size: 34 });
    const save = () => { const u = input.value.trim(); if (u) put(/^[a-z][a-z0-9+.-]*:/i.test(u) || u.startsWith('/') ? u : `https://${u}`); else put(''); };
    const form = h('form.link-form', { onsubmit: (e) => { e.preventDefault(); save(); } }, input,
      h('button.btn.small.primary', { type: 'submit' }, 'Save'),
      h('button.btn.small', { onclick: () => { pop.close(); select(el, sel); this.ed.app.pickPage((p) => { select(el, sel); put2(p); }); } }, 'Page…'),
      now ? h('button.btn.small', { onclick: () => put('') }, 'Remove') : null);
    const put2 = (p) => { const r = setLink(field.text, sel, `page://${p.id}`); field.set(r.text, [r.end, r.end], 'edit'); };
    const pop = popover(rect, form, { modal: false, onclose: () => { this.busy = false; select(el, sel); } });
    input.focus();
    input.select();
  }
}
