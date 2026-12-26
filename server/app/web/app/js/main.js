// Starts the app: who is signed in, their notes, the frame around them, and what every button does.
import { get, post, whenSignedOut } from './api.js';
import { Store, titleOf } from './store.js';
import { Sync } from './sync.js';
import { History } from './history.js';
import { h, icon, iconButton, menu, mod, keys, toast, confirmBox, copyText, pageIcon, ago, closePopover, popoverOpen } from './ui/dom.js';
import { signIn, signInAgain } from './ui/auth.js';
import { PageView, pageMenu } from './ui/pageview.js';
import { SpaceView } from './ui/spaceview.js';
import { isCollection, nameOf, spaceMenu } from './ui/spacemenu.js';
import { pageCard } from './ui/cards.js';
import { Index } from './ui/index.js';
import { openPalette } from './ui/palette.js';
import { Ask, Panel, historyDialog, transformDialog } from './ui/ai.js';
import { settingsView, initial } from './ui/settings.js';
import { pagePicker } from './ui/pickers.js';
import { select, selectionIn } from './ui/richtext.js';
import { pageIdFromUrl } from './core/inline.js';
import { fileId } from './core/files.js';
import { withoutWidths } from './core/table.js';

const root = document.getElementById('app');
const narrow = matchMedia('(max-width: 820px)');

class App {
  constructor(user, store) {
    this.user = user;
    this.store = store;
    this.view = { name: null, page: null, space: null, pageView: new PageView(this), spaceView: new SpaceView(this), flush: () => this.view.pageView.editor.flush() };
    this.sync = new Sync(store, () => this.view.flush());
    this.history = new History(store);
    this.scrolls = new Map();
    this.index = new Index(this);
    this.panel = new Panel(this);
    this.asker = new Ask(this);
    this.#frame();
    store.addEventListener('change', (e) => this.#changed(e.detail));
    store.addEventListener('storage-error', () => toast('This browser is out of space, so notes can’t be kept here. They still sync to your server.', { error: true }));
    this.sync.addEventListener('status', () => {
      this.#status();
      // An empty loft first says it is fetching: once the first sync is over, say what is true.
      if (this.view.name === 'home' && this.sync.state !== 'syncing' && this.content.querySelector('.nothing')) this.content.replaceChildren(this.#home());
    });
    addEventListener('hashchange', () => this.route());
    addEventListener('beforeunload', () => this.view.flush());
    addEventListener('pagehide', () => { this.view.flush(); store.save(); });
    addEventListener('keydown', (e) => this.#key(e));
    this.route();
    this.sync.run();
  }

  // --- the frame -------------------------------------------------------------------------------

  #frame() {
    const link = (hash, label, name) => h('a', { href: hash, data: { name } }, label);
    this.nav = h('nav.sections', { 'aria-label': 'Sections' }, link('#/', 'Notes', 'home'), link('#/ask', 'Ask', 'ask'), link('#/trash', 'Trash', 'trash'));
    this.status = h('button.status', { onclick: () => (this.sync.state === 'signed-out' ? this.#again() : this.sync.run()) });
    this.avatar = h('button.avatar', { title: 'Account', 'aria-label': 'Account', onclick: (e) => menu(e.currentTarget, this.#accountMenu(), { side: 'end' }) }, initial(this.user));
    this.scroller = h('div.main', { tabIndex: -1 });
    this.bar = h('div.pagebar');
    this.content = h('div.content');
    this.scroller.append(this.bar, this.content);
    this.shade = h('div.shade', { onclick: () => this.toggleIndex(false) });
    root.replaceChildren(
      h('header.top',
        iconButton('index', `Show or hide the index ${keys('mod', '\\')}`, () => this.toggleIndex()),
        h('a.brand', { href: '#/', 'aria-label': 'Paperloft, all notes' }, h('img', { src: 'img/icon.svg', alt: '', width: 24, height: 24 }), h('span', 'Paperloft')),
        this.nav,
        h('button.search', { onclick: () => openPalette(this) }, icon('search', 16), h('span', 'Search'), h('kbd', keys('mod', 'K'))),
        this.status, this.avatar),
      h('div.body', this.index.el, this.shade, this.scroller, this.panel.el),
    );
    this.showIndex = narrow.matches ? false : localStorage.getItem('paperloft-index') !== 'hidden';
    this.#layout();
    narrow.addEventListener('change', () => { this.showIndex = !narrow.matches; this.#layout(); });
    this.scroller.addEventListener('scroll', () => { this.bar.classList.toggle('lifted', this.scroller.scrollTop > 8); }, { passive: true });
    this.#touchBar();
  }

  #layout() { root.classList.toggle('no-index', !this.showIndex); this.index.el.inert = !this.showIndex; }
  toggleIndex(on = !this.showIndex) { this.showIndex = on; if (!narrow.matches) localStorage.setItem('paperloft-index', on ? 'shown' : 'hidden'); this.#layout(); }

  #accountMenu() {
    const theme = localStorage.getItem('paperloft-theme') ?? 'system';
    const go = (s) => () => this.go(`#/settings/${s}`);
    return [
      { head: this.user.display_name ? `${this.user.display_name} · ${this.user.username}` : this.user.username },
      { label: 'Account', icon: 'user', run: go('account') }, { label: 'Devices', icon: 'device', run: go('devices') },
      this.user.is_owner ? { label: 'People', icon: 'people', run: go('people') } : null,
      { label: 'Note-taking taste', icon: 'pen', run: go('taste') }, { label: 'AI access', icon: 'key', run: go('ai') }, { label: 'This browser', icon: 'gear', run: go('browser') },
      '-', { label: 'Look', icon: 'eye', items: [['system', 'Follow the system'], ['light', 'Light'], ['dark', 'Dark']].map(([k, label]) => ({ label, checked: theme === k, run: () => this.setTheme(k) })) },
      { label: 'Keyboard shortcuts', icon: 'info', run: () => this.shortcuts() },
      '-', { label: 'Sign out', icon: 'out', run: () => this.signOut() },
    ];
  }

  setTheme(t) { localStorage.setItem('paperloft-theme', t); if (t === 'system') delete document.documentElement.dataset.theme; else document.documentElement.dataset.theme = t; }
  setUser(u) { this.user = u; this.avatar.textContent = initial(u); }

  #status() {
    const { state, message } = this.sync;
    const n = this.store.pending;
    const text = { synced: n ? `${n} to sync` : 'Saved', syncing: 'Saving…', offline: n ? `Offline, ${n} waiting` : 'Offline', 'signed-out': 'Signed out', error: 'Not synced' }[state];
    // Don't flash "Saving…" for a routine check that has nothing to send.
    if (state === 'syncing' && !n && this.store.meta.lastSync) return;
    this.status.dataset.state = state === 'synced' && n ? 'syncing' : state;
    this.status.replaceChildren(icon({ synced: 'check', offline: 'cloudOff', error: 'warn', 'signed-out': 'warn' }[state] ?? 'sync', 15), h('span', text));
    this.status.title = `${message || (this.store.meta.lastSync ? `Last sync ${ago(this.store.meta.lastSync)}` : 'Not synced yet')}. Click to sync now.`;
    if (state === 'signed-out') this.#again();
  }

  async #again() {
    if (this.asking) return;
    this.asking = true;
    const ok = await signInAgain(this.user);
    this.asking = false;
    if (ok) this.sync.run();
  }

  // --- where we are ----------------------------------------------------------------------------

  go(hash) { if (location.hash !== hash) history.pushState(null, '', hash); this.route(); }
  home() { this.go('#/'); }
  open(id) { if (this.view.page !== id) this.go(`#/p/${id}`); }
  openSpace(id) { if (this.view.space !== id) this.go(`#/w/${id}`); }

  route() {
    const [, name = '', arg] = location.hash.split('/');
    const page = name === 'p' ? this.store.page(arg) : null;
    const space = name === 'w' ? this.store.tree.spaces.get(arg) : null;
    if ((name === 'p' && !page) || (name === 'w' && !space)) {
      if (this.sync.state === 'syncing' && !this.waited) { this.waited = true; this.content.replaceChildren(h('p.quiet.center', 'Opening…')); this.sync.run().then(() => { this.route(); this.waited = false; }); return; }
      this.#leave();
      this.view.name = 'missing';
      this.content.replaceChildren(h('div.nothing', h('h1', name === 'p' ? 'That page isn’t here' : 'That workspace isn’t here'), h('p', name === 'p' ? 'It may have been deleted for good, or it belongs to another account.' : 'It may have been deleted; then its pages are in Personal or in the Trash.'), h('a.btn', { href: '#/' }, 'All notes')));
      this.bar.replaceChildren();
      return;
    }
    const key = page ? `p:${arg}` : space ? `w:${arg}` : name || 'home';
    if (this.view.key === key && name !== 'settings') return;
    this.#leave();
    Object.assign(this.view, { key, name: page ? 'page' : space ? 'space' : name || 'home', page: page ? arg : null, space: space ? arg : null });
    document.title = page ? titleOf(page) : space ? nameOf(space) : { ask: 'Ask', trash: 'Trash', settings: 'Settings' }[name] ?? 'Paperloft';
    for (const a of this.nav.children) { if ((page || space ? 'home' : this.view.name) === a.dataset.name) a.setAttribute('aria-current', 'page'); else a.removeAttribute('aria-current'); }
    if (page) {
      this.content.replaceChildren(this.view.pageView.el);
      this.view.pageView.show(arg);
      this.index.revealPage(arg);
    } else if (space) {
      this.content.replaceChildren(this.view.spaceView.el);
      this.view.spaceView.show(arg);
      this.index.draw();
      this.index.body.querySelector('.space.here')?.scrollIntoView({ block: 'nearest' });
    } else {
      const views = { home: () => this.#home(), ask: () => this.asker.el, trash: () => this.#trash(), settings: () => settingsView(this, arg) };
      this.content.replaceChildren((views[this.view.name] ?? views.home)());
      if (name === 'ask') { this.content.firstChild.classList.add('wide'); this.asker.input.focus(); }
      this.index.draw();
    }
    this.#pagebar();
    this.panel.el.hidden = !page || !this.panelOpen;
    if (!this.panel.el.hidden) this.panel.show();
    this.scroller.scrollTop = this.scrolls.get(key) ?? 0;
    if (narrow.matches) this.toggleIndex(false);
  }

  #leave() {
    closePopover();
    if (this.view.key) this.scrolls.set(this.view.key, this.scroller.scrollTop);
    if (this.view.page) this.view.pageView.leave();
    if (this.view.space) this.view.spaceView.leave();
    this.view.page = null;
    this.view.space = null;
    this.view.key = null;
  }

  #pagebar() {
    const id = this.view.page;
    const { tree } = this.store;
    const here = tree.spaces.get(this.view.space);
    this.bar.hidden = !id && !here;
    if (here) {
      this.bar.replaceChildren(h('nav.crumbs', { 'aria-label': 'Where you are' }, h('span', isCollection(here) ? 'Collections' : 'Workspaces'), h('i', '/'), h('span.last', here.icon ? `${here.icon} ` : null, nameOf(here))), h('div.row',
        iconButton('more', `Options for ${nameOf(here)}`, (e) => menu(e.currentTarget, spaceMenu(this, here.id, { anchor: e.currentTarget, rename: () => this.view.spaceView.focusTitle() }), { side: 'end' }))));
      return;
    }
    if (!id) return;
    const p = this.store.page(id);
    const s = tree.spaces.get(tree.spaceOf(id));
    const crumbs = [h('button', { title: 'Move to another workspace', onclick: (e) => menu(e.currentTarget, [...(s ? [{ label: `Open ${nameOf(s)}`, icon: 'open', run: () => this.openSpace(s.id) }, '-', { head: 'Move this page to' }] : []), ...pageMenu(this, id).find((m) => m?.label === 'Move to').items]) }, s?.icon ? `${s.icon} ` : null, s ? s.name : 'Personal'),
      ...tree.ancestors(id).map((a) => h('a', { href: `#/p/${a.id}` }, a.icon ? `${a.icon} ` : null, titleOf(a))), h('span.last', p.icon ? `${p.icon} ` : null, titleOf(p))];
    this.bar.replaceChildren(h('nav.crumbs', { 'aria-label': 'Where this page is' }, crumbs.flatMap((c, i) => (i ? [h('i', '/'), c] : [c]))), h('div.row',
      h('span.edited', `Edited ${ago(p.updated_at)}`),
      iconButton('star', p.is_favorite ? 'Remove from Favorites' : 'Add to Favorites', () => this.toggleFavorite(id), { class: p.is_favorite ? 'on' : '', 'aria-pressed': String(p.is_favorite) }),
      iconButton('spark', 'Edit with AI', () => {}, { onpointerdown: (e) => { e.preventDefault(); this.transform(this.view.pageView.editor.aiTarget()); }, onkeydown: (e) => { if (e.key === 'Enter') this.transform(this.view.pageView.editor.aiTarget()); } }),
      iconButton('panel', `Outline, Ask and Related ${keys('mod', '.')}`, () => (this.panelOpen ? this.closePanel() : this.openPanel()), { 'aria-pressed': String(Boolean(this.panelOpen)) }),
      iconButton('more', 'Page options', (e) => menu(e.currentTarget, pageMenu(this, id), { side: 'end' }))));
  }

  #changed(detail) {
    if (detail.structure) this.index.draw();
    if (this.view.page) {
      this.view.pageView.refresh(detail);
      if (this.view.page && detail.structure) { this.#pagebar(); document.title = titleOf(this.store.page(this.view.page)); }
    } else if (this.view.space) {
      if (!detail.structure) return;
      this.view.spaceView.refresh();
      if (this.view.space) { this.#pagebar(); document.title = nameOf(this.store.tree.spaces.get(this.view.space)); }
    } else if (detail.structure && ['home', 'trash'].includes(this.view.name)) this.content.replaceChildren(this.view.name === 'home' ? this.#home() : this.#trash());
  }

  outlineChanged() { if (this.panelOpen && this.panel.tab === 'outline') { clearTimeout(this.outlineTimer); this.outlineTimer = setTimeout(() => this.view.page && this.panel.draw(), 200); } }
  edited() { this.outlineChanged(); }
  focusTitle() { this.view.pageView.focusTitle(); }

  // --- screens ---------------------------------------------------------------------------------

  #home() {
    const { tree } = this.store;
    const recent = tree.recent(24);
    const name = this.user.display_name?.split(' ')[0];
    if (!recent.length) {
      return h('div.nothing', this.sync.state === 'syncing' && !this.store.meta.lastSync ? h('p.quiet', 'Fetching your notes…') : [h('h1', name ? `Welcome, ${name}` : 'Welcome'), h('p', 'Your loft is empty. Write the first page, or sign in on your Mac or phone and your notes will meet here.'), h('button.btn.primary', { onclick: () => this.newPage() }, 'Write a page')]);
    }
    return h('div.home', h('header', h('h1', 'Recent notes'), h('button.btn.only-narrow', { onclick: () => this.newPage() }, icon('plus', 16), 'New page')),
      h('div.cards', recent.map((p) => pageCard(p, `${this.pathOf(p)} · ${ago(p.updated_at)}`))));
  }

  #trash() {
    const list = this.store.tree.trash();
    return h('div.trash', h('header', h('h1', 'Trash'), list.length ? h('button.btn.danger', { onclick: async () => { if (await confirmBox('Empty the Trash?', `${list.length} page${list.length === 1 ? '' : 's'} and everything inside will be deleted for good, on every device. This cannot be undone.`, 'Delete forever')) list.forEach((p) => this.store.purge(p.id)); } }, 'Empty Trash') : null),
      list.length ? h('ul.rows', list.map((p) => { const n = this.store.tree.descendants(p.id).length; return h('li', pageIcon(p), h('div', h('a', { href: `#/p/${p.id}` }, titleOf(p)), h('small', `${n ? `with ${n} sub-page${n === 1 ? '' : 's'} · ` : ''}moved here ${ago(p.deleted_at)}`)), h('button.btn.small', { onclick: () => this.restore(p.id) }, 'Restore'), h('button.btn.small.danger', { onclick: () => this.deleteForever(p.id) }, 'Delete forever')); })) : h('p.quiet', 'Nothing in the Trash.'));
  }

  shortcuts() {
    const rows = [['Search', keys('mod', 'K')], ['New page', keys('alt', 'N')], ['Undo, redo', `${keys('mod', 'Z')}  ${keys('shift', 'mod', 'Z')}`], ['Index', keys('mod', '\\')], ['Side panel', keys('mod', '.')], ['Open a workspace as a page', keys('mod', 'enter')], ['Insert anything', '/'], ['Link a page', '[['], ['Bold, italic, code', `${keys('mod', 'B')}  ${keys('mod', 'I')}  ${keys('mod', 'E')}`], ['Strikethrough', keys('shift', 'mod', 'X')], ['Highlight', keys('shift', 'mod', 'H')], ['Link the selected text', keys('mod', 'K')], ['Tick a to-do', keys('mod', 'enter')], ['Indent, outdent', `Tab  ${keys('shift', 'Tab')}`], ['Move a block', `${keys('shift', 'mod', '↑')}  ${keys('shift', 'mod', '↓')}`], ['Select the block', 'Esc'], ['Line break', keys('shift', 'enter')]];
    import('./ui/dom.js').then(({ dialog }) => dialog('Keyboard shortcuts', () => h('dl.keys', rows.map(([a, b]) => [h('dt', a), h('dd', b.split('  ').map((k) => h('kbd', k)))]))));
  }

  // --- what buttons do -------------------------------------------------------------------------

  pathOf(p) {
    const { tree } = this.store;
    const s = tree.spaces.get(tree.spaceOf(p.id));
    return [s ? s.name : 'Personal', ...tree.ancestors(p.id).map(titleOf)].join(' › ');
  }

  newPage({ space, title = '' } = {}) {
    const { tree } = this.store;
    const where = space === undefined ? (this.view.page ? tree.spaceOf(this.view.page) : this.view.space) : space;
    const p = this.history.act(() => this.store.create({ space: where, title }));
    this.open(p.id);
    if (title) this.view.pageView.editor.focusStart();
  }

  newSubPage(parent = this.view.page) { const p = this.history.act(() => this.store.create({ parent })); this.index.open.add(parent); this.open(p.id); }
  toggleFavorite(id) { this.history.act(() => this.store.edit(id, { is_favorite: !this.store.page(id).is_favorite }, { quiet: true })); }

  trash(id) {
    const p = this.store.page(id);
    const near = this.view.page && (this.view.page === id || this.store.tree.ancestors(this.view.page).some((a) => a.id === id));
    this.view.flush();
    this.history.act(() => this.store.edit(id, { deleted_at: new Date().toISOString() }, { quiet: true }));
    if (near) { const up = p.parent_id && this.store.tree.isLive(p.parent_id) ? p.parent_id : null; if (up) this.open(up); else this.home(); }
    toast(`“${titleOf(p)}” is in the Trash`, { action: 'Undo', run: () => this.restore(id, true) });
  }

  restore(id, open = false) {
    this.history.act(() => {
      const p = this.store.page(id);
      const lost = p.parent_id && !this.store.tree.isLive(p.parent_id); // its parent is still in the Trash
      this.store.edit(id, { deleted_at: null, ...(lost ? { parent_id: null } : {}) }, { quiet: true });
    });
    if (open) this.open(id); else toast('Restored');
  }

  async deleteForever(id) {
    const n = this.store.tree.descendants(id).length;
    if (!await confirmBox('Delete forever?', `“${titleOf(this.store.page(id))}”${n ? ` and ${n} sub-page${n === 1 ? '' : 's'}` : ''} will be deleted on every device. This cannot be undone.`, 'Delete forever')) return;
    if (this.view.page === id) this.home();
    this.store.purge(id);
  }

  async moveInto(id) {
    const { tree } = this.store;
    const p = await pagePicker(this, 'Move inside', { exclude: (x) => x.id === id || tree.ancestors(x.id).some((a) => a.id === id) });
    if (!p) return;
    this.history.act(() => this.store.move(id, { parent: p.id }));
    this.index.open.add(p.id);
    this.index.draw();
    toast(`Moved into “${titleOf(p)}”`);
  }

  /** The picker takes the focus, so the caret is put back before anything is written. */
  async pickPage(done) {
    const el = this.view.pageView.editor.active();
    const sel = el && selectionIn(el);
    const p = await pagePicker(this, 'Link to page');
    if (sel && el.isConnected) select(el, sel);
    if (p) done(p);
  }
  copyLink(id) { copyText(`${location.origin}/app/#/p/${id}`, 'Link copied'); }

  #markdown(id) { this.view.flush(); const p = this.store.page(id); return `# ${titleOf(p)}\n\n${withoutWidths(p.content)}`; }
  copyMarkdown(id) { copyText(this.#markdown(id)); }
  download(id) {
    const url = URL.createObjectURL(new Blob([this.#markdown(id)], { type: 'text/markdown' }));
    h('a', { href: url, download: `${titleOf(this.store.page(id)).replace(/[\\/:*?"<>|]/g, '-').slice(0, 120)}.md` }).click();
    setTimeout(() => URL.revokeObjectURL(url), 10000);
  }

  async showHistory(id) { this.view.flush(); if (this.store.pending) await this.sync.run(); historyDialog(this, id); }

  restoreVersion(id, rev) {
    if (this.view.page !== id) this.open(id);
    const { editor } = this.view.pageView;
    if (rev.title !== this.store.page(id).title) this.history.act(() => this.store.edit(id, { title: rev.title }));
    editor.replaceBlocks(0, editor.blocks.length, rev.content);
    toast('Version restored', { action: 'Undo', run: () => this.undo() });
  }

  follow(url, tab = false) {
    const page = pageIdFromUrl(url);
    if (page) { if (tab) window.open(`#/p/${page}`); else this.open(page); return; }
    const file = fileId(url);
    if (file) window.open(`/api/v1/files/${file}`, '_blank', 'noopener'); else if (/^(https?:|mailto:|tel:)/i.test(url)) window.open(url, '_blank', 'noopener');
  }

  openPanel(tab) { this.panelOpen = true; this.panel.el.hidden = false; this.panel.show(tab); this.#pagebar(); }
  closePanel() { this.panelOpen = false; this.panel.el.hidden = true; this.#pagebar(); }
  transform(target) { transformDialog(this, target); }
  ask(q) { this.go('#/ask'); this.asker.ask(q); }

  keepAnswer(q, answer) {
    if (this.view.page) { this.view.pageView.editor.insertAtEnd(answer); toast('Added to the page'); return; }
    const p = this.history.act(() => this.store.create({ title: q.slice(0, 200), content: `${answer.trim()}\n` }));
    this.open(p.id);
  }

  async undo() { this.view.flush(); if (!await this.history.undo()) toast('Nothing to undo', { stay: 1500 }); }
  async redo() { this.view.flush(); if (!await this.history.redo()) toast('Nothing to redo', { stay: 1500 }); }

  async signOut() {
    this.view.flush();
    if (this.store.pending) await this.sync.run();
    const n = this.store.pending;
    if (n && !await confirmBox('Sign out without syncing?', `${n} change${n === 1 ? ' has' : 's have'} not reached your server and will be lost.`, 'Sign out anyway')) return;
    this.sync.stop();
    try { await post('/web/logout'); } catch (e) { if (!n) { toast(`Could not sign out: ${e.message}`, { error: true }); this.sync = new Sync(this.store, () => this.view.flush()); this.sync.addEventListener('status', () => this.#status()); return; } }
    await this.store.erase();
    location.hash = '';
    location.reload();
  }

  #key(e) {
    if (e.defaultPrevented || e.isComposing || document.querySelector('dialog[open]')) return;
    const k = e.key.toLowerCase();
    const typing = e.target.matches?.('input, textarea');
    const stop = (fn) => { e.preventDefault(); fn(); };
    if (mod(e) && !e.altKey) {
      if (k === 'k') stop(() => openPalette(this));
      else if (k === 'z' && !typing) stop(() => (e.shiftKey ? this.redo() : this.undo()));
      else if (k === 'y' && !typing) stop(() => this.redo());
      else if (k === '\\') stop(() => this.toggleIndex());
      else if (k === '.' && this.view.page) stop(() => (this.panelOpen ? this.closePanel() : this.openPanel()));
      else if (k === 's') stop(() => { this.view.flush(); this.sync.run(); });
    } else if (e.altKey && !e.metaKey && !e.ctrlKey && e.code === 'KeyN') stop(() => this.newPage());
    else if (k === 'escape' && narrow.matches && this.showIndex && !popoverOpen()) this.toggleIndex(false);
  }

  /** On touch screens: the keys a phone keyboard lacks, right above it. */
  #touchBar() {
    if (!matchMedia('(pointer: coarse)').matches) return;
    const ed = this.view.pageView.editor;
    const b = (ic, label, run) => h('button.ib', { 'aria-label': label, onpointerdown: (e) => { e.preventDefault(); run(); } }, icon(ic));
    const press = (key, extra = {}) => () => ed.active()?.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...extra }));
    const bar = h('div.touchbar', { hidden: true }, b('plus', 'Insert', () => ed.apply((t, s) => ({ text: `${t.slice(0, s[0])}${/(^|\s)$/.test(t.slice(0, s[0])) ? '' : ' '}/${t.slice(s[1])}`, sel: [s[0] + (/(^|\s)$/.test(t.slice(0, s[0])) ? 1 : 2), s[0] + (/(^|\s)$/.test(t.slice(0, s[0])) ? 1 : 2)] })) ?? ed.slash.track(ed.active(), ed.active().field.text, [ed.active().field.text.length, ed.active().field.text.length])),
      b('todo', 'To-do', () => ed.turnInto(ed.currentIndex(), 'todo')), b('bullet', 'List', () => ed.turnInto(ed.currentIndex(), 'bullet')), b('right', 'Indent', press('Tab')), b('left', 'Outdent', press('Tab', { shiftKey: true })),
      b('up', 'Move up', () => ed.moveBy(ed.currentIndex(), -1)), b('dn', 'Move down', () => ed.moveBy(ed.currentIndex(), 1)), b('undo', 'Undo', () => this.undo()));
    document.body.append(bar);
    const place = () => { const v = visualViewport; bar.hidden = !ed.active(); bar.style.bottom = `${Math.max(0, innerHeight - v.height - v.offsetTop)}px`; };
    document.addEventListener('focusin', place);
    document.addEventListener('focusout', () => setTimeout(place));
    visualViewport?.addEventListener('resize', place);
    visualViewport?.addEventListener('scroll', place);
  }
}

async function start() {
  const m = /^#\/(invite|reset)\/([\w-]+)$/.exec(location.hash);
  let user = null;
  let trouble = '';
  if (!m) {
    try { user = (await get('/web/me')).user; localStorage.setItem('paperloft-user', JSON.stringify(user)); } catch (e) {
      // Out of reach, but this browser was signed in: open the notes it has.
      if (e.offline) user = JSON.parse(localStorage.getItem('paperloft-user') ?? 'null');
      else if (e.status !== 401) trouble = e.message;
      else localStorage.removeItem('paperloft-user');
    }
  }
  if (!user) {
    document.title = 'Sign in · Paperloft';
    user = await signIn(root, m ? { mode: m[1], code: m[2] } : { message: trouble });
    localStorage.setItem('paperloft-user', JSON.stringify(user));
  }
  navigator.storage?.persist?.();
  const app = new App(user, await Store.open(user.id));
  whenSignedOut(() => { app.sync.run(); });
  if (new URLSearchParams(location.search).has('debug')) window.paperloft = app;
}

start();
