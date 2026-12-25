// The index on the left: Favorites, workspaces, Personal. A workspace's title opens and closes it;
// Personal is its own section and always open.
import { h, icon, iconButton, menu, contextMenu, confirmBox, pageIcon, toast } from './dom.js';
import { emojiPicker } from './pickers.js';
import { pageMenu } from './pageview.js';
import { isConflict, titleOf } from '../store.js';

export class Index {
  constructor(app) {
    this.app = app;
    this.key = `paperloft-index-${app.store.userId}`;
    const saved = JSON.parse(localStorage.getItem(this.key) ?? '{}');
    this.open = new Set(saved.open);
    this.closed = new Set(saved.closed); // workspaces folded shut
    this.body = h('div.index-body');
    this.el = h('nav.index', { 'aria-label': 'Pages' },
      h('div.index-top', h('button.btn.new', { title: 'New page', onclick: () => app.newPage() }, icon('plus', 16), 'New page')), this.body,
      h('div.index-foot', h('a.row-link', { href: '#/trash' }, icon('trash', 16), h('span', 'Trash'), this.trashCount = h('span.count'))));
    this.#dnd();
    this.body.addEventListener('keydown', (e) => this.#keys(e));
  }

  #save() { localStorage.setItem(this.key, JSON.stringify({ open: [...this.open], closed: [...this.closed] })); }

  /** Opens whatever hides a page. */
  revealPage(id) {
    const { tree } = this.app.store;
    for (const a of tree.ancestors(id)) this.open.add(a.id);
    const s = tree.spaceOf(id);
    if (s) this.closed.delete(s);
    this.#save();
    this.draw();
    this.body.querySelector(`[data-page="${id}"]:not([data-fav])`)?.scrollIntoView({ block: 'nearest' });
  }

  draw() {
    if (this.renaming) return;
    if (this.held || this.dragging) { this.stale = true; return; } // a redraw would take the row out of the hand
    this.stale = false;
    const { app } = this;
    const { tree } = app.store;
    const focus = document.activeElement?.closest?.('.item')?.dataset;
    const top = this.body.scrollTop;
    const fav = tree.favorites();
    const head = (title, ...tools) => h('div.sec', h('h2', title), tools);
    const rows = [];
    if (fav.length) rows.push(head('Favorites'), ...fav.map((p) => this.#item(p, 0, { fav: true })));
    rows.push(h('div.sec', { data: { spaces: '' } }, h('h2', 'Workspaces'), iconButton('plus', 'New workspace', () => this.newSpace())));
    for (const w of tree.workspaces) {
      const shut = this.closed.has(w.id);
      rows.push(this.#space(w, shut));
      if (!shut) rows.push(...this.#branch(tree.roots(w.id), 0), ...(tree.roots(w.id).length ? [] : [h('p.none', { data: { space: w.id } }, 'No pages yet')]));
    }
    rows.push(h('div.sec', { data: { space: '' } }, h('h2', 'Personal'), iconButton('plus', 'New page in Personal', () => app.newPage({ space: null }))));
    rows.push(...this.#branch(tree.roots(null), 0));
    if (!tree.roots(null).length) rows.push(h('p.none', { data: { space: '' } }, 'No pages yet'));
    this.body.replaceChildren(...rows);
    this.body.scrollTop = top;
    const n = tree.trash().length;
    this.trashCount.textContent = n || '';
    if (focus?.page) this.body.querySelector(`[data-page="${focus.page}"] a`)?.focus({ preventScroll: true });
  }

  #branch(pages, depth) {
    return pages.flatMap((p) => [this.#item(p, depth), ...(this.open.has(p.id) ? this.#branch(this.app.store.tree.children(p.id), depth + 1) : [])]);
  }

  #item(p, depth, { fav = false } = {}) {
    const { app } = this;
    const kids = !fav && app.store.tree.children(p.id).length > 0;
    const open = this.open.has(p.id);
    const el = h('div.item', { data: { page: p.id, ...(fav ? { fav: '1' } : {}) }, class: app.view.page === p.id ? 'here' : '', draggable: !fav, style: { '--d': depth } },
      kids ? h('button.twist', { 'aria-label': open ? 'Hide sub-pages' : 'Show sub-pages', 'aria-expanded': String(open), tabIndex: -1, onclick: () => this.toggle(p.id) }, icon('chevron', 14)) : h('span.twist'),
      h('a', { href: `#/p/${p.id}`, 'aria-current': app.view.page === p.id ? 'page' : null, draggable: false }, pageIcon(p), h('span.name', titleOf(p)),
        isConflict(p) ? h('span.badge', 'Conflict') : p.error ? h('span.warn', { title: `The server did not accept this page: ${p.error}` }, icon('warn', 14)) : null),
      h('span.tools', iconButton('more', `Options for ${titleOf(p)}`, (e) => menu(e.currentTarget, items(), { side: 'right' }), { tabIndex: -1 }),
        fav ? null : iconButton('plus', 'Add a sub-page', () => app.newSubPage(p.id), { tabIndex: -1 })));
    const items = () => pageMenu(app, p.id, { inIndex: true, anchor: el, rename: () => this.#rename(el.querySelector('.name'), p.title, (t) => app.history.act(() => app.store.edit(p.id, { title: t }))) });
    contextMenu(el, items);
    return el;
  }

  toggle(id, on = !this.open.has(id)) { if (on) this.open.add(id); else this.open.delete(id); this.#save(); this.draw(); }

  #space(w, shut) {
    const { app } = this;
    const { tree } = app.store;
    const i = tree.workspaces.indexOf(w);
    const el = h('div.space', { data: { space: w.id } },
      h('button.space-name', { 'aria-expanded': String(!shut), onclick: () => { if (shut) this.closed.delete(w.id); else this.closed.add(w.id); this.#save(); this.draw(); } }, w.icon ? h('span.pi', w.icon) : null, h('span.name', w.name || 'Untitled')),
      shut ? h('span.count', tree.count(w.id) || '') : null,
      h('span.tools', iconButton('more', `Options for ${w.name}`, (e) => menu(e.currentTarget, items(), { side: 'right' }), { tabIndex: -1 }), iconButton('plus', `New page in ${w.name}`, () => app.newPage({ space: w.id }), { tabIndex: -1 })));
    const swap = (j) => {
      const list = tree.workspaces.filter((x) => x !== w);
      const [a, b] = [list[j - 1], list[j]];
      app.history.act(() => app.store.editSpace(w.id, { sort_order: a && b ? (a.sort_order + b.sort_order) / 2 : a ? a.sort_order + 1024 : b.sort_order - 1024 }));
    };
    const items = () => [
      { label: 'New page', icon: 'plus', run: () => app.newPage({ space: w.id }) },
      { label: 'Rename', icon: 'pen', run: () => this.#rename(el.querySelector('.name'), w.name, (t) => t && app.history.act(() => app.store.editSpace(w.id, { name: t.slice(0, 120) }))) },
      { label: 'Change icon…', icon: 'smile', run: () => emojiPicker(el, w.icon, (e) => app.history.act(() => app.store.editSpace(w.id, { icon: e }))) },
      { label: 'Move up', icon: 'up', disabled: i === 0, run: () => swap(i - 1) },
      { label: 'Move down', icon: 'dn', disabled: i === tree.workspaces.length - 1, run: () => swap(i + 1) },
      '-', { label: 'Delete workspace…', icon: 'trash', danger: true, run: async () => {
        if (!await confirmBox(`Delete “${w.name}”?`, 'Its pages move to Personal. No page is deleted.', 'Delete workspace')) return;
        app.store.removeSpace(w.id);
        toast(`“${w.name}” is gone. Its pages are in Personal.`);
      } },
    ];
    contextMenu(el, items);
    return el;
  }

  newSpace() {
    const name = h('span.name', '');
    const row = h('div.space', h('span.space-name', name));
    this.body.querySelector('[data-spaces]').after(row);
    this.#rename(name, '', (t) => { if (t) this.app.store.createSpace(t.slice(0, 120)); }, 'Workspace name');
  }

  #rename(at, value, save, placeholder = 'Untitled') {
    this.renaming = true;
    const input = h('input.rename', { value, placeholder, 'aria-label': 'Name', maxLength: 500 });
    let done = false;
    const end = (keep) => { if (done) return; done = true; this.renaming = false; const t = input.value.trim(); if (keep && t !== value) save(t); this.draw(); };
    input.onkeydown = (e) => { e.stopPropagation(); if (e.key === 'Enter') { e.preventDefault(); end(true); } if (e.key === 'Escape') { e.preventDefault(); end(false); } };
    input.onblur = () => end(true);
    input.onclick = (e) => { e.preventDefault(); e.stopPropagation(); };
    at.closest('[draggable]')?.setAttribute('draggable', 'false');
    at.replaceWith(input);
    input.focus();
    input.select();
  }

  #keys(e) {
    const row = e.target.closest('.item, .space');
    if (!row || e.target.tagName === 'INPUT') return;
    const rows = [...this.body.querySelectorAll('.item, .space')];
    const to = (r) => r?.querySelector('a, .space-name')?.focus();
    const i = rows.indexOf(row);
    const id = row.dataset.page;
    if (e.key === 'ArrowDown') { e.preventDefault(); to(rows[i + 1]); }
    if (e.key === 'ArrowUp') { e.preventDefault(); to(rows[i - 1]); }
    if (e.key === 'ArrowRight' && id && !this.open.has(id)) { e.preventDefault(); this.toggle(id, true); }
    if (e.key === 'ArrowLeft' && id && this.open.has(id)) { e.preventDefault(); this.toggle(id, false); }
    if ((e.key === 'Backspace' || e.key === 'Delete') && (e.metaKey || e.ctrlKey) && id) { e.preventDefault(); this.app.trash(id); }
  }

  // Drag a page above, below or into another; onto a workspace or Personal to move it there.
  #dnd() {
    let id = null;
    let spot = null;
    this.body.addEventListener('pointerdown', (e) => { this.held = e.pointerType === 'mouse'; });
    for (const type of ['pointerup', 'pointercancel']) addEventListener(type, () => { this.held = false; if (this.stale) setTimeout(() => this.stale && this.draw()); });
    const clear = () => { spot?.el.classList.remove('into', 'above', 'below'); spot = null; };
    this.body.addEventListener('dragstart', (e) => { id = e.target.closest?.('.item')?.dataset.page ?? null; if (!id) return; this.dragging = true; e.dataTransfer.effectAllowed = 'move'; e.dataTransfer.setData('text/plain', titleOf(this.app.store.page(id))); });
    this.body.addEventListener('dragend', () => { id = null; clear(); if (this.dragging) { this.dragging = false; this.draw(); } });
    this.body.addEventListener('dragover', (e) => {
      if (!id) return;
      const { tree } = this.app.store;
      const el = e.target.closest('.item:not([data-fav]), .space, .sec[data-space], .none');
      clear();
      if (!el) return;
      const page = el.dataset.page;
      if (page && (page === id || tree.ancestors(page).some((a) => a.id === id))) return;
      const r = el.getBoundingClientRect();
      const y = (e.clientY - r.top) / r.height;
      const how = !page ? 'into' : y < 0.28 ? 'above' : y > 0.72 ? 'below' : 'into';
      e.preventDefault();
      el.classList.add(how);
      spot = { el, how, page, space: el.dataset.space };
    });
    this.body.addEventListener('drop', (e) => {
      if (!id || !spot) return;
      e.preventDefault();
      const { store, history } = this.app;
      const { how, page, space } = spot;
      const moved = id;
      this.dragging = false;
      clear();
      id = null;
      history.act(() => {
        if (!page) { store.move(moved, { space: space || null }); return; }
        if (how === 'into') { store.move(moved, { parent: page }); this.open.add(page); return; }
        const near = store.page(page);
        store.move(moved, { parent: store.tree.get(near.parent_id) ? near.parent_id : null, space: store.tree.spaceOf(page), [how === 'above' ? 'before' : 'after']: page });
      });
      this.#save();
      this.draw();
    });
  }
}
