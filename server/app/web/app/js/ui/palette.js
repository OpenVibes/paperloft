// ⌘K: jump to a page by title at once, then by meaning when the server's search answers.
import { h, icon, pageIcon, keys } from './dom.js';
import { get } from '../api.js';
import { titleOf } from '../store.js';
import { isCollection, nameOf } from './spacemenu.js';
import { plainText } from '../core/inline.js';

export function openPalette(app) {
  if (document.querySelector('.palette')) return;
  const { tree } = app.store;
  const input = h('input', { type: 'search', placeholder: 'Search your notes', 'aria-label': 'Search your notes', autocomplete: 'off', spellcheck: false });
  const list = h('div.results', { role: 'listbox' });
  const foot = h('div.palette-foot');
  const d = h('dialog.palette', { 'aria-label': 'Search' }, h('div.palette-top', icon('search'), input, h('kbd', 'esc')), list, foot);
  let rows = [];
  let at = 0;
  let turn = 0;
  let timer;

  const run = (r, e) => { d.close(); if (r.go) r.go(); else if (e?.metaKey || e?.ctrlKey) window.open(`#/p/${r.page.id}`); else app.open(r.page.id); };
  const draw = (next) => {
    rows = next;
    at = Math.min(at, Math.max(0, rows.length - 1));
    list.replaceChildren(...rows.map((r, i) => h('button.result', { role: 'option', tabIndex: -1, 'aria-selected': String(i === at), onpointermove: () => mark(i), onclick: (e) => run(r, e) },
      r.page ? pageIcon(r.page) : h('span.pi', r.emoji || icon(r.icon, 16)), h('span.rt', h('span.name', r.title), r.where ? h('small', r.where) : null, r.snippet ? h('span.snip', r.snippet) : null))));
    if (!rows.length) list.append(h('p.quiet', 'Nothing found.'));
  };
  const mark = (i) => { at = i; [...list.children].forEach((c, n) => c.setAttribute?.('aria-selected', String(n === i))); };

  const local = (q) => {
    const s = q.toLowerCase();
    const live = tree.recent(Infinity);
    if (!s) return [...live.slice(0, 8).map((page) => ({ page, title: titleOf(page), where: app.pathOf(page) })), { icon: 'plus', title: 'New page', go: () => app.newPage() }];
    const rank = (p) => { const t = titleOf(p).toLowerCase(); return t === s ? 0 : t.startsWith(s) ? 1 : t.split(/\s+/).some((w) => w.startsWith(s)) ? 2 : t.includes(s) ? 3 : 9; };
    const titles = live.map((p) => [rank(p), p]).filter((x) => x[0] < 9).sort((a, b) => a[0] - b[0]).slice(0, 8).map(([, page]) => ({ page, title: titleOf(page), where: app.pathOf(page) }));
    const spaces = [...tree.spaces.values()].filter((w) => nameOf(w).toLowerCase().includes(s)).slice(0, 4).map((w) => ({ icon: 'space', emoji: w.icon, title: nameOf(w), where: isCollection(w) ? 'Collection' : 'Workspace', go: () => app.openSpace(w.id) }));
    const seen = new Set(titles.map((r) => r.page.id));
    const inside = live.filter((p) => !seen.has(p.id) && p.content.toLowerCase().includes(s)).slice(0, 12).map((page) => ({ page, title: titleOf(page), where: app.pathOf(page), snippet: excerpt(page.content, s) }));
    return [...titles, ...spaces, ...inside];
  };
  const extras = (q) => [{ icon: 'ask', title: `Ask AI: “${q}”`, go: () => app.ask(q) }, { icon: 'plus', title: `New page “${q}”`, go: () => app.newPage({ title: q }) }];

  const search = () => {
    const q = input.value.trim();
    const mine = turn += 1;
    at = 0;
    clearTimeout(timer);
    draw(q ? [...local(q), ...extras(q)] : local(''));
    foot.textContent = q ? 'Titles and text on this computer' : `${keys('mod', 'enter')} opens in a new tab`;
    if (q.length < 2) return;
    timer = setTimeout(async () => {
      try {
        const res = await get(`/search?q=${encodeURIComponent(q)}&limit=20`);
        if (mine !== turn) return;
        const keep = local(q);
        const seen = new Set(keep.map((r) => r.page?.id));
        const more = res.results.filter((r) => !seen.has(r.page_id) && tree.isLive(r.page_id)).map((r) => ({ page: tree.get(r.page_id), title: r.title || 'Untitled', where: r.heading_path.join(' › ') || app.pathOf(tree.get(r.page_id)), snippet: marked(r.snippet) }));
        const chosen = rows[at];
        draw([...keep, ...more, ...extras(q)]);
        const again = rows.findIndex((r) => r.page && r.page === chosen?.page);
        if (again > 0) mark(again);
        foot.textContent = res.mode === 'keyword' ? 'Searched by words. Search by meaning is not available right now.' : 'Searched by words and by meaning';
      } catch (e) { if (mine === turn) foot.textContent = e.offline ? 'Offline: searching the notes on this computer' : e.message; }
    }, 180);
  };

  input.oninput = search;
  d.onkeydown = (e) => {
    const n = rows.length;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); if (n) { mark((at + (e.key === 'ArrowDown' ? 1 : n - 1)) % n); list.children[at].scrollIntoView({ block: 'nearest' }); } }
    if (e.key === 'Enter' && rows[at] && !e.isComposing) { e.preventDefault(); run(rows[at], e); }
  };
  d.onpointerdown = (e) => { if (e.target === d) { const r = d.getBoundingClientRect(); if (e.clientY > r.bottom || e.clientY < r.top || e.clientX < r.left || e.clientX > r.right) d.close(); } };
  d.onclose = () => { clearTimeout(timer); turn += 1; d.remove(); };
  document.body.append(d);
  d.showModal();
  search();
  input.focus();
}

function excerpt(content, s) {
  const i = content.toLowerCase().indexOf(s);
  const from = Math.max(0, i - 50);
  const cut = content.slice(from, i + s.length + 90).replace(/\s+/g, ' ');
  const j = cut.toLowerCase().indexOf(s);
  if (j < 0) return cut;
  return [from ? '…' : '', plainText(cut.slice(0, j)), h('mark', cut.slice(j, j + s.length)), plainText(cut.slice(j + s.length)), '…'];
}

/** The server marks matches with <mark>; everything else is shown as text. */
export function marked(snippet) {
  return snippet.split(/(<mark>[\s\S]*?<\/mark>)/).filter(Boolean).map((t) => (t.startsWith('<mark>') ? h('mark', t.slice(6, -7)) : t));
}
