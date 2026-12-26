// Push what changed here, then pull what changed elsewhere (CONTRACT §5.4): at start, 2 s after the
// last edit, every 30 s while the tab is visible, when the network or the tab comes back, on demand.
import { get, post } from './api.js';
import { now } from './core/util.js';

const DEBOUNCE = 2000;
const INTERVAL = 30_000;
const BATCH = 100;

const PAGE_FIELDS = ['id', 'base_rev', 'parent_id', 'workspace_id', 'title', 'icon', 'cover', 'content', 'sort_order', 'is_favorite', 'created_at', 'updated_at', 'deleted_at', 'purged'];
const SPACE_FIELDS = ['id', 'base_rev', 'name', 'icon', 'sort_order', 'created_at', 'updated_at', 'purged'];
// Since 0.9.0. A workspace kept from before has none of them, and then the server keeps its own.
const SPACE_EXTRA = ['kind', 'app_name', 'color', 'cover'];
const pick = (r, fields) => Object.fromEntries(fields.map((f) => [f, r[f] ?? null]));
const spaceOut = (w) => ({ ...pick(w, SPACE_FIELDS), ...pick(w, SPACE_EXTRA.filter((f) => w[f] !== undefined)) });
const chunks = (list) => Array.from({ length: Math.ceil(list.length / BATCH) }, (_, i) => list.slice(i * BATCH, (i + 1) * BATCH));

export class Sync extends EventTarget {
  /** `beforeApply` lets the editor hand over text it has not saved yet. */
  constructor(store, beforeApply) {
    super();
    this.store = store;
    this.beforeApply = beforeApply;
    this.state = 'syncing'; // synced | syncing | offline | signed-out | error
    this.message = '';
    this.stopped = false;
    store.addEventListener('change', (e) => { if (e.detail.local) this.soon(); this.#tell(); });
    this.wake = () => { if (!document.hidden) this.run(); };
    addEventListener('online', this.wake);
    document.addEventListener('visibilitychange', this.wake);
    this.interval = setInterval(this.wake, INTERVAL);
  }

  stop() {
    this.stopped = true;
    clearInterval(this.interval);
    clearTimeout(this.timer);
    removeEventListener('online', this.wake);
    document.removeEventListener('visibilitychange', this.wake);
  }

  soon() { clearTimeout(this.timer); this.timer = setTimeout(() => this.run(), DEBOUNCE); }

  /** One full sync. A call while one runs makes it go around once more. */
  run() {
    if (this.stopped) return Promise.resolve();
    if (this.running) { this.again = true; return this.running; }
    this.running = this.#loop().finally(() => { this.running = null; });
    return this.running;
  }

  async #loop() {
    this.#set('syncing');
    try {
      let rounds = 0;
      do {
        this.again = false;
        this.beforeApply();
        await this.#push();
        await this.#pull();
        rounds += 1;
      } while (this.again && rounds < 4);
      this.store.meta.lastSync = now();
      this.#set('synced');
    } catch (e) {
      if (e.offline) this.#set('offline', e.message);
      else if (e.signedOut) this.#set('signed-out', e.message);
      else { console.error(e); this.#set('error', e.message); }
    }
  }

  async #push() {
    const device_id = this.store.meta.device;
    await this.#pushSpaces(device_id, (w) => !w.purged);
    for (const batch of chunks(this.store.dirty('pages'))) await this.#pushPages(device_id, batch);
    // Deleted ones last: the server then moves what is still inside to Personal, and that would win
    // over a page that was moved out of it here before.
    await this.#pushSpaces(device_id, (w) => w.purged);
  }

  async #pushSpaces(device_id, which) {
    for (const batch of chunks(this.store.dirty('spaces').filter(which))) {
      const res = await post('/sync/push', { device_id, changes: [], workspaces: batch.map(spaceOut) });
      this.#apply('spaces', batch, res.workspace_results);
    }
  }

  async #pushPages(device_id, batch) {
    let res;
    try {
      res = await post('/sync/push', { device_id, changes: batch.map((p) => pick(p, PAGE_FIELDS)) });
    } catch (e) {
      if (![400, 413, 422].includes(e.status)) throw e;
      // One bad page must not hold the others back: find it by sending them one by one.
      if (batch.length > 1) { for (const p of batch) await this.#pushPages(device_id, [p]); return; }
      this.store.applyPush('pages', batch[0], { status: 'rejected', error: e.message });
      return;
    }
    this.#apply('pages', batch, res.results);
  }

  #apply(kind, batch, results) {
    this.beforeApply();
    const sent = new Map(batch.map((r) => [r.id, r]));
    for (const r of results) if (sent.has(r.id)) this.store.applyPush(kind, sent.get(r.id), r);
  }

  async #pull() {
    for (;;) {
      const since = this.store.meta.cursor;
      const res = await get(`/sync/pull?since=${since}&limit=500`);
      this.beforeApply();
      this.store.applyPull(res);
      if (!res.has_more || res.cursor <= since) return;
    }
  }

  #set(state, message = '') { this.state = state; this.message = message; this.#tell(); }
  #tell() { this.dispatchEvent(new Event('status')); }
}
