// One page: cover, icon, title, the text, and the pages inside it.
import { h, icon, pageIcon, mod } from './dom.js';
import { paint, select, selectionIn, editable, caretRect, enterFrom, onEdgeLine } from './richtext.js';
import { Editor } from './editor.js';
import { coverPicker, emojiPicker } from './pickers.js';
import { coverText, parseCover, suggestedCover } from '../core/cover.js';
import { CONFLICT, isConflict, titleOf } from '../store.js';

export class PageView {
  constructor(app) {
    this.app = app;
    this.editor = new Editor(app);
    this.cover = h('div.cover');
    this.iconBtn = h('button.page-icon', { title: 'Change icon', 'aria-label': 'Page icon', onclick: () => this.pickIcon() });
    this.chips = h('div.chips');
    this.title = h('h1.title', { role: 'textbox', 'aria-label': 'Page title', spellcheck: true, data: { ph: 'Untitled' } });
    editable(this.title);
    this.title.addEventListener('beforeinput', (e) => { if (e.inputType === 'insertParagraph' || e.inputType === 'insertLineBreak') { e.preventDefault(); this.editor.focusStart(); } if (e.inputType.startsWith('format')) e.preventDefault(); if (e.inputType.startsWith('history')) { e.preventDefault(); app[e.inputType === 'historyUndo' ? 'undo' : 'redo'](); } });
    this.title.addEventListener('input', () => { this.title.classList.toggle('empty', !this.title.textContent); app.history.act(() => app.store.edit(this.id, { title: this.title.textContent.replaceAll('\n', ' ').slice(0, 500) }), { key: `title:${this.id}` }); });
    this.title.addEventListener('paste', (e) => { e.preventDefault(); const t = e.clipboardData.getData('text/plain').replace(/\s+/g, ' '); const s = selectionIn(this.title) ?? [0, 0]; const x = this.title.textContent; paint(this.title, x.slice(0, s[0]) + t + x.slice(s[1]), { plain: true }); select(this.title, [s[0] + t.length]); this.title.dispatchEvent(new Event('input')); });
    this.title.addEventListener('keydown', (e) => {
      if (e.isComposing) return;
      const s = selectionIn(this.title);
      if (e.key === 'Enter') { e.preventDefault(); this.editor.focusStart(); } else if (e.key === 'ArrowDown' && !mod(e) && !e.shiftKey && onEdgeLine(this.title, false)) { e.preventDefault(); const f = this.editor.fieldEl(0); if (f) enterFrom(f, caretRect(this.title).left, true); else this.editor.focusStart(); } else if (e.key === 'ArrowRight' && s && s[0] === s[1] && s[0] === this.title.textContent.length) { e.preventDefault(); this.editor.focusStart(); }
    });
    this.notes = h('div.page-notes');
    this.subs = h('section.subs');
    this.el = h('article.page', this.cover, h('div.sheet', h('div.head', this.iconBtn, this.chips, this.notes, this.title), this.editor.el, this.subs));
  }

  get page() { return this.app.store.page(this.id); }

  show(id) {
    this.id = id;
    const p = this.page;
    this.editor.load(p);
    this.#draw(true);
    if (!p.title && !p.content && p.rev === 0) this.focusTitle();
  }

  leave() { this.editor.unload(); this.id = null; }

  focusTitle() { select(this.title, [this.title.textContent.length]); }

  /** The store changed: take over what is new. */
  refresh(detail) {
    const p = this.page;
    if (!p || p.purged) { this.app.home(); return; }
    if (!detail.local && !detail.ids.includes(this.id)) { this.#subs(); return; }
    if (!detail.local) this.editor.adopt(p.content);
    if (detail.structure) this.#draw(false);
  }

  #draw(force) {
    const p = this.page;
    const { tree } = this.app.store;
    if (force || (this.title.textContent !== p.title && (document.activeElement !== this.title || p.title !== this.title.textContent))) {
      const s = document.activeElement === this.title ? selectionIn(this.title) : null;
      paint(this.title, p.title, { plain: true });
      if (s) select(this.title, [Math.min(s[0], p.title.length)]);
    }
    if (this.shownIcon !== p.icon || force) { this.shownIcon = p.icon; this.iconBtn.hidden = !p.icon; this.iconBtn.textContent = p.icon ?? ''; }
    this.chips.replaceChildren(...[
      !p.icon && h('button', { onclick: () => this.pickIcon(this.chips) }, icon('smile', 16), 'Add icon'),
      !p.cover && h('button', { onclick: () => this.app.history.act(() => this.app.store.edit(p.id, { cover: suggestedCover() })) }, icon('cover', 16), 'Add cover'),
    ].filter(Boolean));
    if (this.shownCover !== p.cover || force) { this.shownCover = p.cover; this.#cover(p); }
    this.#notes(p, tree);
    this.#subs();
    this.el.classList.toggle('trashed', !tree.isLive(p.id));
  }

  #notes(p, tree) {
    const note = (cls, ic, text, ...actions) => h(`div.note.${cls}`, icon(ic), h('span', text), actions);
    const out = [];
    if (!tree.isLive(p.id)) {
      const top = p.deleted_at ? p : tree.ancestors(p.id).find((a) => a.deleted_at);
      out.push(note('bad', 'trash', p === top ? 'This page is in the Trash.' : `“${titleOf(top)}”, which holds this page, is in the Trash.`,
        h('button.btn.small', { onclick: () => this.app.restore(top.id) }, 'Restore'), p === top ? h('button.btn.small.danger', { onclick: () => this.app.deleteForever(p.id) }, 'Delete forever') : null));
    }
    if (isConflict(p)) {
      const name = p.title.slice(0, -CONFLICT.length);
      const original = tree.recent(Infinity).find((x) => x.title === name && x.parent_id === p.parent_id);
      out.push(note('warn', 'warn', 'This page was edited in two places at once. This copy holds the changes that could not be merged.',
        original ? h('button.btn.small', { onclick: () => this.app.open(original.id) }, 'Open original') : null,
        h('button.btn.small', { onclick: () => this.app.history.act(() => this.app.store.edit(p.id, { title: name })) }, 'Keep as its own page')));
    }
    if (p.error) out.push(note('bad', 'warn', `The server did not accept this page: ${p.error.replace(/^\w+: /, '')}`, h('button.btn.small', { onclick: () => { this.app.store.edit(p.id, { error: null }); this.app.sync.run(); } }, 'Try again')));
    this.notes.replaceChildren(...out);
  }

  #subs() {
    const kids = this.app.store.tree.children(this.id);
    this.subs.replaceChildren(kids.length ? h('h2', 'Sub-pages') : '', ...kids.map((k) => h('a.sub', { href: `#/p/${k.id}` }, pageIcon(k), h('span', titleOf(k)), isConflict(k) ? h('span.badge', 'Conflict') : null)),
      h('button.sub.add', { onclick: () => this.app.newSubPage() }, icon('plus', 16), h('span', 'Add sub-page')));
  }

  pickIcon(anchor = this.iconBtn) { const id = this.id; emojiPicker(anchor, this.page.icon, (e) => this.app.history.act(() => this.app.store.edit(id, { icon: e }))); }

  // --- cover ---------------------------------------------------------------------------------

  setCover(cover) { const { id } = this; this.app.history.act(() => this.app.store.edit(id, { cover })); }

  #cover(p) {
    const c = parseCover(p.cover);
    this.el.classList.toggle('has-cover', Boolean(c));
    if (!c) { this.cover.replaceChildren(); return; }
    const change = h('button', { onclick: (e) => coverPicker(e.currentTarget, this.page.cover, (v) => this.setCover(v)) }, 'Change cover');
    if (!c.src) { this.cover.replaceChildren(h('div.fill', { style: { background: c.css } }), h('div.cover-tools', change)); return; }
    const img = h('img', { src: c.src, alt: '', style: { 'object-position': `50% ${c.y}%` }, draggable: false, onerror: () => img.replaceWith(h('div.fill.broken', icon('image'), 'The cover picture could not be loaded')) });
    this.cover.replaceChildren(img, h('div.cover-tools', change, c.preset ? null : h('button', { onclick: () => this.#reposition(img, c) }, 'Reposition')));
  }

  #reposition(img, c) {
    let y = c.y;
    const tools = this.cover.querySelector('.cover-tools');
    const done = (keep) => { this.cover.classList.remove('moving'); img.onpointerdown = null; if (keep) this.setCover(coverText(c.base, y)); this.shownCover = null; this.#draw(false); };
    this.cover.classList.add('moving');
    tools.replaceChildren(h('span', 'Drag the picture up or down'), h('button', { onclick: () => done(true) }, 'Save position'), h('button', { onclick: () => done(false) }, 'Cancel'));
    img.onpointerdown = (e) => {
      e.preventDefault();
      img.setPointerCapture(e.pointerId);
      const from = y;
      const spare = Math.max(1, (img.naturalHeight * img.clientWidth) / img.naturalWidth - img.clientHeight);
      img.onpointermove = (m) => { y = Math.max(0, Math.min(100, from - ((m.clientY - e.clientY) / spare) * 100)); img.style.objectPosition = `50% ${y}%`; };
      img.onpointerup = () => { img.onpointermove = null; };
    };
  }
}

/** Everything you can do to a page, for the page's own menu and the index. */
export function pageMenu(app, id, { inIndex = false, rename, anchor } = {}) {
  const { store, history } = app;
  const { tree } = store;
  const p = store.page(id);
  const space = tree.spaceOf(id);
  const go = (to) => history.act(() => store.move(id, { space: to }));
  const sibs = tree.siblings(p);
  const i = sibs.findIndex((x) => x.id === id);
  const step = (d) => history.act(() => store.move(id, { parent: p.parent_id && tree.get(p.parent_id) ? p.parent_id : null, space, ...(d < 0 ? { before: sibs[i - 1].id } : { after: sibs[i + 1].id }) }));
  return [
    { label: 'New sub-page', icon: 'plus', run: () => app.newSubPage(id) },
    rename ? { label: 'Rename', icon: 'pen', run: rename } : null,
    inIndex ? { label: 'Change icon…', icon: 'smile', run: () => emojiPicker(anchor, p.icon, (e) => history.act(() => store.edit(id, { icon: e }))) } : null,
    p.cover ? { label: 'Remove cover', icon: 'cover', run: () => history.act(() => store.edit(id, { cover: null })) } : { label: 'Add cover', icon: 'cover', run: () => history.act(() => store.edit(id, { cover: suggestedCover() })) },
    { label: p.is_favorite ? 'Remove from Favorites' : 'Add to Favorites', icon: 'star', run: () => app.toggleFavorite(id) },
    { label: 'Duplicate', icon: 'copy', run: () => app.open(history.act(() => store.duplicate(id)).id) },
    { label: 'Move to', icon: 'move', items: [
      { label: 'Personal', icon: 'user', checked: !space && !p.parent_id, run: () => go(null) },
      ...tree.workspaces.map((w) => ({ label: w.name || 'Untitled', ...(w.icon ? { emoji: w.icon } : { icon: 'space' }), checked: space === w.id && !p.parent_id, run: () => go(w.id) })),
      '-', { label: 'Inside another page…', icon: 'page', run: () => app.moveInto(id) },
    ] },
    inIndex ? { label: 'Move up', icon: 'up', disabled: i <= 0, run: () => step(-1) } : null,
    inIndex ? { label: 'Move down', icon: 'dn', disabled: i < 0 || i >= sibs.length - 1, run: () => step(1) } : null,
    '-', { label: 'Copy link', icon: 'link', run: () => app.copyLink(id) },
    { label: 'Copy as Markdown', icon: 'code', run: () => app.copyMarkdown(id) },
    { label: 'Download as Markdown', icon: 'dn', run: () => app.download(id) },
    { label: 'Page history…', icon: 'history', run: () => app.showHistory(id) },
    '-', { label: 'Move to Trash', icon: 'trash', danger: true, run: () => app.trash(id) },
  ];
}
