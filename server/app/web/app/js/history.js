// One undo history for the whole app: typing, tables, titles, moves, icons, covers, Trash.
// An entry has undo() and redo(). Text entries also name their page and a merge key.

const LIMIT = 300;
const MERGE_MS = 900;
const PAGE = ['title', 'icon', 'cover', 'parent_id', 'workspace_id', 'sort_order', 'is_favorite', 'deleted_at'];
const SPACE = ['name', 'icon', 'color', 'cover', 'sort_order'];
const pick = (r, f) => Object.fromEntries(f.map((k) => [k, r[k] ?? null]));

export class History {
  constructor(store) { this.store = store; this.past = []; this.future = []; }

  push(entry) {
    const last = this.past.at(-1);
    entry.time = Date.now();
    if (entry.key && last?.key === entry.key && entry.time - last.time < MERGE_MS && !this.future.length) {
      last.redo = entry.redo;
      last.after = entry.after;
      last.time = entry.time;
      return;
    }
    this.past.push(entry);
    if (this.past.length > LIMIT) this.past.shift();
    this.future = [];
  }

  /** Runs `fn`, which edits pages or workspaces through the store, as one undoable step. */
  act(fn, { key } = {}) {
    const { store } = this;
    const pages = new Map(store.pages);
    const spaces = new Map(store.spaces);
    const result = fn();
    const steps = [];
    for (const [id, p] of store.pages) {
      const was = pages.get(id);
      if (was === p) continue;
      const after = pick(p, PAGE);
      steps.push({ id, before: was ? pick(was, PAGE) : { deleted_at: new Date().toISOString() }, after: was ? after : { deleted_at: null } });
    }
    for (const [id, w] of store.spaces) {
      const was = spaces.get(id);
      if (was && was !== w && !w.purged) steps.push({ space: true, id, before: pick(was, SPACE), after: pick(w, SPACE) });
    }
    if (steps.length) {
      const put = (side, list) => list.forEach((s) => (s.space ? store.spaces.has(s.id) && store.editSpace(s.id, s[side]) : store.edit(s.id, s[side], { quiet: true })));
      this.push({ key, undo: () => put('before', steps.toReversed()), redo: () => put('after', steps) });
    }
    return result;
  }

  /** What comes next is a step of its own: the caret went somewhere else. */
  seal() { const last = this.past.at(-1); if (last) last.time = 0; }

  async undo() { return this.#step(this.past, this.future, 'undo'); }
  async redo() { return this.#step(this.future, this.past, 'redo'); }

  async #step(from, to, how) {
    const e = from.pop();
    if (!e) return false;
    e.time = 0; // the next edit starts a new step
    to.push(e);
    await e[how]();
    return true;
  }

  /** Another device changed this page's text, so its old text steps no longer fit. */
  dropText(page) {
    this.past = this.past.filter((e) => e.page !== page);
    this.future = this.future.filter((e) => e.page !== page);
  }
}
