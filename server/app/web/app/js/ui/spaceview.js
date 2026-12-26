// A workspace or a collection as a page: its cover, icon and name, then its pages as cards or a list.
import { h, icon, iconButton, menu, contextMenu, pageIcon, ago } from './dom.js';
import { paint, select, editable } from './richtext.js';
import { emojiPicker } from './pickers.js';
import { Banner } from './banner.js';
import { pageCard } from './cards.js';
import { pageMenu } from './pageview.js';
import { isCollection, nameOf } from './spacemenu.js';
import { suggestedCover } from '../core/cover.js';
import { get } from '../api.js';
import { isConflict, titleOf } from '../store.js';

const SORTS = [['index', 'My order'], ['edited', 'Last edited'], ['created', 'Newest first'], ['title', 'Title']];
const latest = (f) => (a, b) => (a[f] === b[f] ? 0 : a[f] < b[f] ? 1 : -1);
const by = {
  edited: latest('updated_at'),
  created: latest('created_at'),
  title: (a, b) => titleOf(a).localeCompare(titleOf(b), undefined, { sensitivity: 'base', numeric: true }),
};

/** Who made a page, in one or two words. */
export function makerName(m, p) {
  if (!m) return p.base_rev === 0 ? 'You' : '';
  return m.app_name ?? m.key_name ?? (m.source === 'app' ? 'You' : 'An agent');
}

export class SpaceView {
  constructor(app) {
    this.app = app;
    this.key = `paperloft-spaces-${app.store.userId}`; // how each workspace is shown, on this browser
    const save = (fields) => { const { id } = this; app.history.act(() => app.store.editSpace(id, fields)); };
    this.save = save;
    this.banner = new Banner((cover) => save({ cover }));
    this.iconBtn = h('button.page-icon', { title: 'Change icon', 'aria-label': 'Icon', onclick: () => this.pickIcon(this.iconBtn) });
    this.chips = h('div.chips');
    this.title = h('h1.title', { role: 'textbox', 'aria-label': 'Name', spellcheck: false, data: { ph: 'Untitled' } });
    editable(this.title);
    this.title.addEventListener('beforeinput', (e) => { if (/^(insertParagraph|insertLineBreak|format)/.test(e.inputType)) e.preventDefault(); });
    this.title.addEventListener('keydown', (e) => { if (e.isComposing) return; if (e.key === 'Enter') { e.preventDefault(); this.title.blur(); } if (e.key === 'Escape') { e.preventDefault(); paint(this.title, this.space.name, { plain: true }); this.title.blur(); } });
    this.title.addEventListener('blur', () => this.#rename());
    this.about = h('p.about');
    this.input = h('input', { type: 'search', placeholder: 'Search', autocomplete: 'off', spellcheck: false, oninput: () => this.#list() });
    this.input.addEventListener('keydown', (e) => { if (e.key === 'Escape' && this.input.value) { e.preventDefault(); this.input.value = ''; this.#list(); } });
    this.sortBtn = h('button.btn', { onclick: (e) => menu(e.currentTarget, SORTS.map(([k, label]) => ({ label, checked: this.look.sort === k, run: () => this.#look({ sort: k }) })), { side: 'end' }) });
    this.modes = h('div.seg.icons', { role: 'radiogroup', 'aria-label': 'Show pages as' }, [['cards', 'Cards', 'cards'], ['list', 'List', 'bullet']].map(([k, label, ic]) => h('button', { role: 'radio', title: label, 'aria-label': label, data: { mode: k }, onclick: () => this.#look({ mode: k }) }, icon(ic, 16))));
    this.tools = h('div.space-tools', h('label.find', icon('search', 16), this.input), h('div.row', this.sortBtn, this.modes, h('button.btn.primary', { onclick: () => app.newPage({ space: this.id }) }, icon('plus', 16), h('span', 'New page'))));
    this.results = h('div.space-pages');
    this.el = h('article.page.space-page', this.banner.el, h('div.sheet', h('div.head', this.iconBtn, this.chips, this.title), this.about, this.tools, this.results));
  }

  get space() { return this.app.store.tree.spaces.get(this.id); }

  show(id) {
    this.id = id;
    this.input.value = '';
    this.#draw(true);
    this.#learnMakers();
  }

  leave() { if (document.activeElement === this.title) this.title.blur(); this.id = null; }

  /** The store changed. */
  refresh() {
    if (!this.space) { this.app.home(); return; }
    this.#draw(false);
    if (this.look.mode === 'list') this.#learnMakers();
  }

  focusTitle() { select(this.title, [0, this.title.textContent.length]); }
  pickIcon(anchor) { emojiPicker(anchor, this.space.icon, (e) => this.save({ icon: e })); }

  #rename() {
    const w = this.space;
    if (!w) return;
    const name = this.title.textContent.replace(/\s+/g, ' ').trim().slice(0, 120);
    if (name && name !== w.name) this.save({ name });
    else paint(this.title, w.name, { plain: true });
  }

  // --- cards or a list, and in what order ----------------------------------------------------

  get #looks() { try { return JSON.parse(localStorage.getItem(this.key)) ?? {}; } catch { return {}; } }
  get look() { return { mode: 'cards', sort: 'index', ...this.#looks[this.id] }; }
  #look(change) {
    localStorage.setItem(this.key, JSON.stringify({ ...this.#looks, [this.id]: { ...this.look, ...change } }));
    this.#draw(false);
    if (change.mode === 'list') this.#learnMakers();
  }

  async #learnMakers() {
    const { store } = this.app;
    const { id } = this;
    const missing = () => store.tree.roots(id).some((p) => p.base_rev > 0 && !store.madeBy[p.id]);
    if (this.asking || !missing()) return;
    this.asking = true;
    try {
      store.setMadeBy((await get(`/pages-made-by?workspace_id=${id}`)).made_by);
      if (this.id === id) this.#list();
    } catch { /* offline: the list shows what it knows */ } finally { this.asking = false; }
  }

  // --- drawing -------------------------------------------------------------------------------

  #draw(force) {
    const w = this.space;
    const n = this.app.store.tree.count(w.id);
    if (force || document.activeElement !== this.title) paint(this.title, w.name, { plain: true });
    this.title.classList.toggle('empty', !w.name);
    this.el.classList.toggle('has-cover', this.banner.show(w.cover, force));
    this.iconBtn.replaceChildren(w.icon ?? h('span', { class: w.color ? `c-${w.color}` : '' }, icon('space', 60)));
    this.iconBtn.classList.toggle('drawn', !w.icon);
    this.chips.replaceChildren(...(w.cover ? [] : [h('button', { onclick: () => this.save({ cover: suggestedCover() }) }, icon('cover', 16), 'Add cover')]));
    this.about.textContent = [n ? `${n} page${n === 1 ? '' : 's'}` : '', isCollection(w) ? `What ${w.app_name} writes lands here` : ''].filter(Boolean).join(' · ');
    const { mode, sort } = this.look;
    for (const b of this.modes.children) b.setAttribute('aria-checked', String(b.dataset.mode === mode));
    const label = SORTS.find(([k]) => k === sort)?.[1];
    this.sortBtn.replaceChildren(icon('sort', 16), h('span', label));
    this.sortBtn.title = `Sorted: ${label}`;
    this.input.setAttribute('aria-label', `Search in ${nameOf(w)}`);
    this.tools.hidden = !n;
    this.#list();
  }

  /** What to show: the pages at the top, or with a search every page inside that has the words. */
  #pages() {
    const { tree } = this.app.store;
    const { sort } = this.look;
    const q = this.input.value.trim().toLowerCase();
    const top = tree.roots(this.id);
    let pages = top;
    if (q) {
      const all = top.flatMap((p) => [p, ...tree.descendants(p.id).filter((d) => tree.isLive(d.id))]);
      const named = all.filter((p) => titleOf(p).toLowerCase().includes(q));
      const seen = new Set(named);
      pages = [...named, ...all.filter((p) => !seen.has(p) && p.content.toLowerCase().includes(q))];
    }
    return { q, pages: by[sort] ? [...pages].sort(by[sort]) : pages };
  }

  #list() {
    const { app } = this;
    const { tree, madeBy } = app.store;
    const w = this.space;
    const { q, pages } = this.#pages();
    if (!pages.length) {
      this.results.replaceChildren(q ? h('p.quiet.none-here', `No page in ${nameOf(w)} has “${this.input.value.trim()}” in it.`)
        : h('div.none-here', h('p.quiet', isCollection(w) ? `Nothing here yet. The next page ${w.app_name} writes appears here, and you can move pages in yourself.` : 'Nothing here yet. Write the first page, or drag pages here in the index.'), h('button.btn', { onclick: () => app.newPage({ space: w.id }) }, icon('plus', 16), 'New page')));
      return;
    }
    const where = (p) => tree.ancestors(p.id).map(titleOf).join(' › ');
    const subs = (p) => { const n = tree.children(p.id).length; return n ? `${n} sub-page${n === 1 ? '' : 's'}` : ''; };
    const more = (p) => iconButton('more', `Options for ${titleOf(p)}`, (e) => menu(e.currentTarget, pageMenu(app, p.id), { side: 'end' }));
    const wrap = (el, p) => { contextMenu(el, () => pageMenu(app, p.id)); return el; };
    if (this.look.mode === 'cards') {
      this.results.replaceChildren(h('div.cards', pages.map((p) => wrap(h('div.card-spot', { data: { card: p.id } }, pageCard(p, [ago(p.updated_at), where(p) || subs(p)].filter(Boolean).join(' · '), { lines: 2, tint: w.color }), more(p)), p))));
      return;
    }
    const made = (p) => makerName(madeBy[p.id], p);
    this.results.replaceChildren(h('div.list', { role: 'table', 'aria-label': `Pages in ${nameOf(w)}` },
      h('div.list-head', { role: 'row' }, ['Title', 'Updated', 'Made by'].map((t) => h('span', { role: 'columnheader' }, t)), h('span')),
      pages.map((p) => wrap(h('div.list-row', { role: 'row', data: { card: p.id } },
        h('a', { role: 'cell', href: `#/p/${p.id}` }, pageIcon(p), h('span.name', titleOf(p)), isConflict(p) ? h('span.badge', 'Conflict') : null, h('small', where(p) || subs(p))),
        h('span', { role: 'cell' }, ago(p.updated_at)), h('span.maker', { role: 'cell' }, made(p)), more(p)), p))));
  }
}
