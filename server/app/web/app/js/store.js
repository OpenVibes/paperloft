// Every page and workspace, in memory and in this browser's IndexedDB, one database per account.
// Edits land here first and reach the server through sync.js (CONTRACT §5), so writing never waits
// for the network and unsent changes survive a closed tab.
import { Tree, orderBetween } from './core/tree.js';
import { now, uuid } from './core/util.js';

const SAVE_DELAY = 250;
const req = (r) => new Promise((ok, no) => { r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error); });

export class Store extends EventTarget {
  static async open(userId) {
    const s = new Store();
    s.userId = userId;
    s.pages = new Map();
    s.spaces = new Map();
    s.meta = { cursor: 0, device: uuid(), lastSync: null };
    s.madeBy = {}; // page id -> who made it, as the server last said
    s.waiting = { pages: new Set(), spaces: new Set(), meta: false };
    try {
      s.db = await openDb(`paperloft-${userId}`);
      const tx = s.db.transaction(['pages', 'spaces', 'meta']);
      const [pages, spaces, meta, madeBy] = await Promise.all([
        req(tx.objectStore('pages').getAll()), req(tx.objectStore('spaces').getAll()), req(tx.objectStore('meta').get('state')), req(tx.objectStore('meta').get('made-by')),
      ]);
      Object.assign(s.madeBy, madeBy);
      for (const p of pages) s.pages.set(p.id, p);
      for (const w of spaces) s.spaces.set(w.id, w);
      if (meta) Object.assign(s.meta, meta); else s.waiting.meta = true;
    } catch (e) { // private windows may refuse storage: work from memory
      console.warn('No local storage, keeping notes in memory', e);
      s.db = null;
    }
    s.channel = 'BroadcastChannel' in window ? new BroadcastChannel(`paperloft-${userId}`) : null;
    if (s.channel) s.channel.onmessage = (e) => s.#fromOtherTab(e.data);
    addEventListener('pagehide', () => s.save());
    document.addEventListener('visibilitychange', () => { if (document.hidden) s.save(); });
    s.save();
    return s;
  }

  get tree() { return (this.cachedTree ??= new Tree([...this.pages.values()], [...this.spaces.values()])); }
  page(id) { return this.pages.get(id); }
  get pending() { return [...this.pages.values(), ...this.spaces.values()].filter((r) => r.dirty).length; }
  get conflicts() { return this.tree.recent(Infinity).filter((p) => isConflict(p)).length; }

  // --- edits -------------------------------------------------------------------------------

  /** Changes a page's fields. `quiet` leaves updated_at alone (moving a page is not editing it). */
  edit(id, fields, { quiet = false } = {}) {
    const p = this.pages.get(id);
    if (!p || Object.entries(fields).every(([k, v]) => p[k] === v)) return;
    this.#put('pages', { ...p, ...fields, updated_at: quiet ? p.updated_at : now(), dirty: true, local_version: (p.local_version ?? 0) + 1, error: null });
    this.#changed({ ids: [id], structure: Boolean(p.error) || Object.keys(fields).some((k) => k !== 'content'), local: true });
  }

  create({ parent = null, space = null, title = '', icon = null, cover = null, content = '', after = null } = {}) {
    const siblings = parent ? this.tree.children(parent) : this.tree.roots(space);
    const i = after ? siblings.findIndex((p) => p.id === after) : siblings.length - 1;
    const t = now();
    const p = {
      id: uuid(), parent_id: parent, workspace_id: parent ? this.tree.spaceOf(parent) : space, title, icon, cover, content,
      sort_order: orderBetween(siblings[i], after ? siblings[i + 1] : null), is_favorite: false, created_at: t, updated_at: t,
      deleted_at: null, purged: false, rev: 0, seq: 0, base_rev: 0, dirty: true, local_version: 1,
    };
    this.#put('pages', p);
    this.#changed({ ids: [p.id], structure: true, local: true });
    return p;
  }

  /** Copies a page with everything under it, right after the original. */
  duplicate(id) {
    const src = this.pages.get(id);
    const copy = (p, parent, after) => {
      const c = this.create({ parent, space: this.tree.spaceOf(p.id), title: after ? `${p.title || 'Untitled'} copy` : p.title, icon: p.icon, cover: p.cover, content: p.content, after });
      for (const k of this.tree.children(p.id)) copy(k, c.id, null);
      return c;
    };
    return copy(src, src.parent_id, id);
  }

  /** Puts a page at a place in the tree. Its sub-pages go with it, to the same workspace. */
  move(id, { parent = null, space = null, before = null, after = null }) {
    if (parent && (parent === id || this.tree.ancestors(parent).some((a) => a.id === id))) return false;
    const target = parent ? this.tree.spaceOf(parent) : space;
    const list = (parent ? this.tree.children(parent) : this.tree.roots(space)).filter((p) => p.id !== id);
    let i = list.length;
    if (before) i = list.findIndex((p) => p.id === before);
    if (after) i = list.findIndex((p) => p.id === after) + 1;
    const below = this.tree.descendants(id);
    this.edit(id, { parent_id: parent, workspace_id: target, sort_order: orderBetween(list[i - 1], list[i]) }, { quiet: true });
    for (const d of below) this.edit(d.id, { workspace_id: target }, { quiet: true });
    return true;
  }

  /** Deletes for good, with everything under it. */
  purge(id) {
    const ids = [id, ...this.tree.descendants(id).map((p) => p.id)];
    for (const i of ids) {
      const p = this.pages.get(i);
      if (p.base_rev === 0) { this.#drop('pages', i); continue; } // the server never had it
      this.#put('pages', { ...p, title: '', content: '', purged: true, dirty: true, updated_at: now(), local_version: p.local_version + 1 });
    }
    this.#changed({ ids, structure: true, local: true });
  }

  createSpace(name, icon = null, more = {}) {
    const t = now();
    const w = { kind: 'own', app_name: null, color: null, cover: null, sort_order: orderBetween([...this.tree.spaces.values()].at(-1), null), ...more, id: uuid(), name, icon, created_at: t, updated_at: t, purged: false, rev: 0, seq: 0, base_rev: 0, dirty: true, local_version: 1 };
    this.#put('spaces', w);
    this.#changed({ ids: [], structure: true, local: true });
    return w;
  }

  editSpace(id, fields) {
    const w = this.spaces.get(id);
    this.#put('spaces', { ...w, ...fields, updated_at: now(), dirty: true, local_version: w.local_version + 1 });
    this.#changed({ ids: [], structure: true, local: true });
  }

  /** Removes a workspace or collection. Its pages move to Personal, or with `trash` into the Trash.
   * Returns what `restoreSpace` needs to undo it. */
  removeSpace(id, { trash = false } = {}) {
    const space = this.spaces.get(id);
    const inside = [...this.pages.values()].filter((p) => p.workspace_id === id).map((p) => p.id);
    const trashed = trash ? this.tree.roots(id).map((p) => p.id) : [];
    const at = now();
    this.#together(() => {
      for (const p of inside) this.edit(p, { workspace_id: null, ...(trashed.includes(p) ? { deleted_at: at } : {}) }, { quiet: true });
      this.editSpace(id, { purged: true });
    });
    return { space, inside, trashed, at };
  }

  /** Undoes `removeSpace`. A deleted id never comes back, so this makes a new workspace, or uses the
   * collection the app has made since. Pages that went elsewhere meanwhile stay there. */
  restoreSpace({ space, inside, trashed, at }) {
    const { name, icon, kind, app_name, color, cover, sort_order } = space;
    const { spaces } = this.tree;
    const there = kind === 'app' ? this.tree.collectionOf(app_name) : null;
    return this.#together(() => {
      const w = there ?? this.createSpace(name, icon, { kind: kind ?? 'own', app_name: app_name ?? null, color: color ?? null, cover: cover ?? null, sort_order });
      for (const id of inside) {
        const p = this.pages.get(id);
        if (!p || p.purged || spaces.has(p.workspace_id)) continue;
        this.edit(id, { workspace_id: w.id, ...(trashed.includes(id) && p.deleted_at === at ? { deleted_at: null } : {}) }, { quiet: true });
      }
      return w.id;
    });
  }

  /** Remembers who made pages, so the list says it offline too. */
  setMadeBy(found) {
    Object.assign(this.madeBy, found);
    if (this.db) this.db.transaction('meta', 'readwrite').objectStore('meta').put({ ...this.madeBy }, 'made-by');
  }

  // --- sync ----------------------------------------------------------------------------------

  dirty(kind) { return [...this[kind].values()].filter((r) => r.dirty); }

  /** The answer to a push of `sent`, the record as it was when it was sent. */
  applyPush(kind, sent, result) {
    const cur = this[kind].get(sent.id);
    if (!cur) return;
    const server = result.page ?? result.workspace;
    const same = cur.local_version === sent.local_version;
    if (result.status === 'rejected') {
      this.#put(kind, { ...cur, dirty: same ? false : cur.dirty, error: result.error ?? 'rejected' });
    } else if (same) {
      this.#take(kind, server);
    } else if (result.status === 'conflict') {
      // Edited again meanwhile: the page takes the server's version, the copy gets the newest text.
      this.#take(kind, server);
      this.#put('pages', { ...result.conflict_copy, content: cur.content, base_rev: result.conflict_copy.rev, dirty: true, local_version: 1 });
      this.#changed({ ids: [sent.id], structure: true });
      return;
    } else if (result.status === 'applied') {
      this.#put(kind, { ...cur, base_rev: server.rev, rev: server.rev, seq: server.seq });
    } // merged, and edited again: keep the old base, so the next push merges once more
    if (result.conflict_copy) this.#take('pages', result.conflict_copy);
    this.#changed({ ids: [sent.id], structure: true });
  }

  applyPull({ pages, workspaces, cursor }) {
    const ids = [];
    for (const [kind, list] of [['spaces', workspaces ?? []], ['pages', pages]]) {
      for (const r of list) {
        const cur = this[kind].get(r.id);
        if (cur?.dirty || (cur && cur.rev === r.rev && cur.seq === r.seq)) continue;
        this.#take(kind, r);
        if (kind === 'pages') ids.push(r.id);
        else ids.space = true;
      }
    }
    if (cursor > this.meta.cursor) { this.meta.cursor = cursor; this.waiting.meta = true; }
    if (ids.length || ids.space) this.#changed({ ids, structure: true });
    else this.#saveSoon();
  }

  #take(kind, r) {
    if (r.purged) this.#drop(kind, r.id);
    else this.#put(kind, { ...r, base_rev: r.rev, dirty: false, local_version: this[kind].get(r.id)?.local_version ?? 0, error: null });
  }

  // --- saving -------------------------------------------------------------------------------

  #put(kind, r) { this[kind].set(r.id, r); this.waiting[kind].add(r.id); this.cachedTree = null; }
  #drop(kind, id) { this[kind].delete(id); this.waiting[kind].add(id); this.cachedTree = null; }

  /** Many edits, one `change`: everything on screen is drawn once. */
  #together(fn) {
    this.batch = [];
    try { return fn(); } finally {
      const ids = this.batch;
      this.batch = null;
      this.#changed({ ids, structure: true, local: true });
    }
  }

  #changed(detail) {
    if (this.batch) { this.batch.push(...detail.ids); return; }
    this.#saveSoon();
    this.dispatchEvent(new CustomEvent('change', { detail }));
  }

  #saveSoon() { this.timer ??= setTimeout(() => this.save(), SAVE_DELAY); }

  save() {
    clearTimeout(this.timer);
    this.timer = null;
    const { pages, spaces, meta } = this.waiting;
    if (!this.db || (!pages.size && !spaces.size && !meta)) return Promise.resolve();
    this.waiting = { pages: new Set(), spaces: new Set(), meta: false };
    const tx = this.db.transaction(['pages', 'spaces', 'meta'], 'readwrite');
    for (const [kind, ids] of [['pages', pages], ['spaces', spaces]]) {
      const os = tx.objectStore(kind);
      for (const id of ids) { const r = this[kind].get(id); if (r) os.put(r); else os.delete(id); }
    }
    tx.objectStore('meta').put({ ...this.meta }, 'state');
    return new Promise((ok) => {
      tx.oncomplete = () => { this.channel?.postMessage({ pages: [...pages], spaces: [...spaces] }); ok(); };
      tx.onerror = () => { this.dispatchEvent(new CustomEvent('storage-error', { detail: tx.error })); ok(); };
    });
  }

  /** Another tab saved something: read those records again unless this tab has newer edits. */
  async #fromOtherTab({ pages, spaces }) {
    const tx = this.db.transaction(['pages', 'spaces', 'meta']);
    const ids = [];
    const read = async (kind, list) => {
      const rows = await Promise.all(list.map((id) => req(tx.objectStore(kind).get(id))));
      rows.forEach((r, i) => {
        const cur = this[kind].get(list[i]);
        if (this.waiting[kind].has(list[i]) || (r && cur && (cur.local_version > r.local_version || cur.rev > r.rev))) return;
        if (r) this[kind].set(r.id, r); else this[kind].delete(list[i]);
        if (kind === 'pages') ids.push(list[i]);
      });
    };
    const meta = req(tx.objectStore('meta').get('state'));
    await Promise.all([read('pages', pages), read('spaces', spaces)]);
    this.meta.cursor = Math.max(this.meta.cursor, (await meta)?.cursor ?? 0);
    this.cachedTree = null;
    this.dispatchEvent(new CustomEvent('change', { detail: { ids, structure: true } }));
  }

  /** Signing out takes every note off this browser. */
  async erase() {
    clearTimeout(this.timer);
    this.channel?.close();
    this.db?.close();
    this.db = null;
    await new Promise((ok) => { const r = indexedDB.deleteDatabase(`paperloft-${this.userId}`); r.onsuccess = r.onerror = r.onblocked = ok; });
  }
}

export const CONFLICT = ' (conflict copy)';
export const isConflict = (p) => p.title.endsWith(CONFLICT);
export const titleOf = (p) => p?.title.trim() || 'Untitled';

function openDb(name) {
  const r = indexedDB.open(name, 1);
  r.onupgradeneeded = () => {
    r.result.createObjectStore('pages', { keyPath: 'id' });
    r.result.createObjectStore('spaces', { keyPath: 'id' });
    r.result.createObjectStore('meta');
  };
  return req(r);
}
