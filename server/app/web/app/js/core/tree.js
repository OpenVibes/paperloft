// The page hierarchy as the index, breadcrumbs, Favorites and Trash show it. A port of PageTree.swift.

const byOrder = (a, b) => a.sort_order - b.sort_order || cmp(a.created_at, b.created_at) || cmp(a.id, b.id);
const cmp = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

export class Tree {
  constructor(pages, workspaces) {
    this.pages = new Map(pages.filter((p) => !p.purged).map((p) => [p.id, p]));
    const spaces = workspaces.filter((w) => !w.purged).sort(byOrder);
    this.spaces = new Map(spaces.map((w) => [w.id, w])); // both kinds, in one order
    this.workspaces = spaces.filter((w) => w.kind !== 'app');
    this.collections = spaces.filter((w) => w.kind === 'app');
    this.kids = new Map();
    const top = [];
    for (const p of this.pages.values()) {
      if (p.parent_id && p.parent_id !== p.id && this.pages.has(p.parent_id)) {
        if (!this.kids.has(p.parent_id)) this.kids.set(p.parent_id, []);
        this.kids.get(p.parent_id).push(p);
      } else top.push(p);
    }
    top.sort(byOrder);
    for (const k of this.kids.values()) k.sort(byOrder);
    this.live = new Set();
    const walk = (p) => {
      if (p.deleted_at || this.live.has(p.id)) return;
      this.live.add(p.id);
      for (const k of this.kids.get(p.id) ?? []) walk(k);
    };
    top.forEach(walk);
    this.top = top.filter((p) => this.live.has(p.id));
  }

  get(id) { return this.pages.get(id); }
  isLive(id) { return this.live.has(id); }
  children(id) { return (this.kids.get(id) ?? []).filter((p) => this.live.has(p.id)); }
  siblings(p) { return p.parent_id && this.pages.has(p.parent_id) ? this.children(p.parent_id) : this.roots(this.spaceOf(p.id)); }

  /** From the top level down to, but not including, the page. */
  ancestors(id) {
    const out = [];
    let cur = this.pages.get(id)?.parent_id;
    while (cur && this.pages.has(cur) && out.length < 100) { out.unshift(this.pages.get(cur)); cur = this.pages.get(cur).parent_id; }
    return out;
  }

  descendants(id) {
    const out = [];
    const seen = new Set([id]);
    const stack = [...(this.kids.get(id) ?? [])];
    while (stack.length) {
      const p = stack.pop();
      if (seen.has(p.id)) continue;
      seen.add(p.id);
      out.push(p);
      stack.push(...(this.kids.get(p.id) ?? []));
    }
    return out;
  }

  /** The workspace a page is in, taken from its top ancestor; null = Personal. */
  spaceOf(id) {
    const root = this.ancestors(id)[0] ?? this.pages.get(id);
    return root && this.spaces.has(root.workspace_id) ? root.workspace_id : null;
  }

  /** The collection of an app, compared like the server does: case and outer spaces don't count. */
  collectionOf(app) { const key = (s) => s.trim().toLowerCase(); return this.collections.find((w) => key(w.app_name) === key(app)); }
  roots(space) { return this.top.filter((p) => (this.spaces.has(p.workspace_id) ? p.workspace_id : null) === space); }
  count(space) { return this.roots(space).reduce((n, r) => n + 1 + this.descendants(r.id).filter((p) => this.live.has(p.id)).length, 0); }
  favorites() { return [...this.pages.values()].filter((p) => p.is_favorite && this.live.has(p.id)).sort((a, b) => a.title.localeCompare(b.title, undefined, { sensitivity: 'base' })); }
  recent(n) { return [...this.pages.values()].filter((p) => this.live.has(p.id)).sort((a, b) => cmp(b.updated_at, a.updated_at)).slice(0, n); }

  /** Trashed pages whose parents are not in the Trash themselves. */
  trash() {
    return [...this.pages.values()].filter((p) => p.deleted_at && !this.ancestors(p.id).some((a) => a.deleted_at))
      .sort((a, b) => cmp(b.deleted_at, a.deleted_at));
  }
}

/** sort_order for a spot between two neighbours (either may be missing). */
export function orderBetween(before, after) {
  if (before && after) return (before.sort_order + after.sort_order) / 2;
  if (before) return before.sort_order + 1024;
  if (after) return after.sort_order - 1024;
  return 1024;
}
