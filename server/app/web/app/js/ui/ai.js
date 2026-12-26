// Ask AI, the side panel (Ask, Outline, Related), AI edits and page history.
import { h, icon, iconButton, pageIcon, dialog, toast, copyText, ago, dateTime, busy, keys } from './dom.js';
import { renderMarkdown } from './convert.js';
import { plainText } from '../core/inline.js';
import { get, post } from '../api.js';
import { titleOf } from '../store.js';

/** A conversation about the notes. `page()` returns the page it is limited to, or null. */
export class Ask {
  constructor(app, { page = () => null } = {}) {
    this.app = app;
    this.page = page;
    this.log = h('div.talk', { 'aria-live': 'polite' });
    this.input = h('textarea', { rows: 1, placeholder: 'Ask about your notes', 'aria-label': 'Question' });
    this.input.oninput = () => { this.input.style.height = 'auto'; this.input.style.height = `${Math.min(160, this.input.scrollHeight)}px`; };
    this.input.onkeydown = (e) => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); this.#send(); } };
    this.scope = h('button.scope', { onclick: () => { this.whole = !this.whole; this.draw(); } });
    this.el = h('div.ask', this.log, h('form.ask-box', { onsubmit: (e) => { e.preventDefault(); this.#send(); } }, this.input, h('div.row', this.scope, h('button.ib.send', { type: 'submit', title: 'Send', 'aria-label': 'Send' }, icon('send')))));
    this.clear();
  }

  clear() { this.log.replaceChildren(h('div.ask-empty', h('p', 'Answers come only from your notes, with links to the pages they came from.'), h('p.quiet', 'The model runs on your own server.'))); this.draw(); }

  draw() {
    const p = this.page();
    this.scope.hidden = !p;
    if (p) this.scope.replaceChildren(icon(this.whole ? 'search' : 'page', 15), this.whole ? 'All notes' : `This page: ${titleOf(p)}`);
  }

  ask(q) { this.input.value = q; return this.#send(); }

  async #send() {
    const q = this.input.value.trim();
    if (!q || this.asking) return;
    this.asking = true;
    this.input.value = '';
    this.input.style.height = 'auto';
    this.log.querySelector('.ask-empty')?.remove();
    const p = this.whole ? null : this.page();
    const answer = h('div.answer', h('p.working', 'Reading your notes…'));
    this.log.append(h('div.question', q), answer);
    answer.scrollIntoView({ block: 'end' });
    try {
      this.app.view.flush();
      const r = await post('/ai/ask', { question: q, page_id: p?.id ?? null, limit: 8 });
      const body = renderMarkdown(r.answer);
      cite(body, r.sources);
      answer.replaceChildren(body, r.sources.length ? h('details.sources', { open: r.sources.length < 4 }, h('summary', `${r.sources.length} source${r.sources.length === 1 ? '' : 's'}`), r.sources.map((s, i) => h('a.source', { href: `#/p/${s.page_id}` }, h('span.n', i + 1), h('span', h('b', s.title || 'Untitled'), s.heading_path.length ? h('small', s.heading_path.join(' › ')) : null)))) : '',
        h('div.row', h('button.btn.small', { onclick: () => copyText(r.answer) }, icon('copy', 15), 'Copy'), h('button.btn.small', { onclick: () => this.app.keepAnswer(q, r.answer) }, icon('plus', 15), this.app.view.page ? 'Add to page' : 'Save as page')));
    } catch (e) {
      answer.replaceChildren(h('div.note.bad', icon('warn'), h('span', e.offline ? 'AI needs a connection to your server.' : e.message), h('button.btn.small', { onclick: () => { answer.previousElementSibling.remove(); answer.remove(); this.ask(q); } }, 'Try again')));
    }
    this.asking = false;
    answer.scrollIntoView({ block: 'nearest' });
  }
}

/** Turns [1] in an answer into a link to its source. */
function cite(root, sources) {
  const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  const texts = [];
  for (let n = walk.nextNode(); n; n = walk.nextNode()) if (/\[\d+\]/.test(n.data)) texts.push(n);
  for (const n of texts) {
    n.replaceWith(...n.data.split(/(\[\d+\])/).map((t) => { const s = /^\[(\d+)\]$/.exec(t); const src = s && sources[s[1] - 1]; return src ? h('a.cite', { href: `#/p/${src.page_id}`, title: src.title }, s[1]) : t; }));
  }
}

export class Panel {
  constructor(app) {
    this.app = app;
    this.tab = localStorage.getItem('paperloft-panel-tab') ?? 'outline';
    this.ask = new Ask(app, { page: () => app.store.page(app.view.page) ?? null });
    this.body = h('div.panel-body');
    this.tabs = h('div.tabs', { role: 'tablist' }, [['outline', 'Outline'], ['ask', 'Ask'], ['related', 'Related']].map(([k, label]) => h('button', { role: 'tab', data: { k }, onclick: () => this.show(k) }, label)));
    this.el = h('aside.panel', { 'aria-label': 'About this page', hidden: true }, h('header', this.tabs, iconButton('x', 'Close the panel', () => app.closePanel())), this.body);
  }

  show(tab = this.tab) {
    this.tab = tab;
    localStorage.setItem('paperloft-panel-tab', tab);
    for (const t of this.tabs.children) t.setAttribute('aria-selected', String(t.dataset.k === tab));
    this.draw(true);
  }

  draw(full = false) {
    if (this.el.hidden) return;
    if (this.tab === 'ask') { this.ask.draw(); if (full) { this.body.replaceChildren(this.ask.el); this.ask.input.focus(); } return; }
    if (this.tab === 'outline') { this.#outline(); return; }
    if (full || this.relatedFor !== this.app.view.page) this.#related();
  }

  #outline() {
    const list = this.app.view.pageView.editor.headings();
    this.body.replaceChildren(list.length ? h('nav.outline', { 'aria-label': 'Outline' }, list.map((x) => h('button', { class: `o${x.level}`, onclick: () => this.app.view.pageView.editor.reveal(x.id) }, plainText(x.text)))) : h('p.quiet', 'Headings on this page show up here.'));
  }

  async #related() {
    const id = this.app.view.page;
    this.relatedFor = id;
    this.body.replaceChildren(h('p.quiet', 'Looking for related pages…'));
    try {
      const { results } = await get(`/pages/${id}/related?limit=8`);
      if (this.relatedFor !== id || this.tab !== 'related') return;
      const live = results.filter((r) => this.app.store.tree.isLive(r.page_id));
      this.body.replaceChildren(live.length ? h('div.related', live.map((r) => h('a.source', { href: `#/p/${r.page_id}` }, pageIcon(r), h('span', h('b', r.title || 'Untitled'), h('small', plainText(r.snippet.replace(/<\/?mark>/g, '')).replace(/\*\*|\| |\[[ x]\] |(^|\s)[-#>]+(?=\s)/g, '$1').trim().slice(0, 120)))))) : h('p.quiet', 'Nothing related yet. New pages take a few seconds to be read.'));
    } catch (e) { if (this.relatedFor === id && this.tab === 'related') this.body.replaceChildren(h('p.quiet', e.status === 404 ? 'This page has not reached the server yet.' : e.message)); }
  }
}

const ACTIONS = [
  ['improve', 'Improve writing'], ['fix_grammar', 'Fix spelling and grammar'], ['shorter', 'Make shorter'], ['longer', 'Make longer'], ['summarize', 'Summarize'],
  ['action_items', 'Find action items'], ['continue', 'Continue writing'], ['explain', 'Explain'], ['translate', 'Translate'], ['custom', 'Tell it what to do'],
];

/** Runs an AI action on `text`; the result is only put in the page when the user says so. */
export function transformDialog(app, { text, action = null, replace, insert, part = true }) {
  if (!text.trim()) { toast('There is no text to work on yet.'); return; }
  dialog(part ? 'Edit with AI' : 'Edit this page with AI', (close) => {
    const out = h('div.ai-out');
    const extra = h('input', { placeholder: 'Translate to which language?', 'aria-label': 'Instruction', hidden: true });
    const foot = h('div.row.end');
    const list = h('div.ai-actions', ACTIONS.map(([k, label]) => h('button', { data: { k }, onclick: () => choose(k) }, label)));
    let stop = null;
    const run = async () => {
      stop?.abort();
      stop = new AbortController();
      out.replaceChildren(h('p.working', 'Working on it…'));
      foot.replaceChildren(h('button.btn', { onclick: () => { stop.abort(); out.replaceChildren(); foot.replaceChildren(); } }, 'Stop'));
      try {
        const r = await post('/ai/transform', { action, text, instruction: extra.value.trim() || undefined, page_id: app.view.page ?? null }, { signal: stop.signal });
        out.replaceChildren(renderMarkdown(r.result));
        foot.replaceChildren(h('button.btn', { onclick: () => copyText(r.result) }, 'Copy'), h('button.btn', { onclick: run }, 'Try again'),
          h('button.btn', { onclick: () => { close(); replace(r.result); } }, part ? 'Replace' : 'Replace page'), h('button.btn.primary', { onclick: () => { close(); insert(r.result); } }, 'Insert below'));
      } catch (e) {
        if (e.name === 'AbortError') return;
        out.replaceChildren(h('div.note.bad', icon('warn'), h('span', e.offline ? 'AI needs a connection to your server.' : e.message)));
        foot.replaceChildren(h('button.btn.primary', { onclick: run }, 'Try again'));
      }
    };
    const choose = (k) => {
      action = k;
      for (const b of list.children) b.setAttribute('aria-pressed', String(b.dataset.k === k));
      const needs = k === 'translate' || k === 'custom';
      extra.hidden = !needs;
      extra.value = '';
      extra.placeholder = k === 'translate' ? 'Translate to which language?' : 'For example: turn this into a checklist';
      out.replaceChildren();
      foot.replaceChildren();
      if (needs) { foot.append(h('button.btn.primary', { onclick: () => extra.value.trim() && run() }, 'Run')); extra.focus(); } else run();
    };
    extra.onkeydown = (e) => { if (e.key === 'Enter' && extra.value.trim()) { e.preventDefault(); run(); } };
    if (action) queueMicrotask(() => choose(action));
    return [list, extra, out, foot];
  }, { wide: true });
}

const SOURCE = { app: 'Edited in an app', mcp: 'Edited by an AI agent', ai: 'Edited by AI', api: 'Edited through the API' };

/** Earlier versions of a page. Restoring is a normal edit, so it can be undone. */
export function historyDialog(app, id) {
  const p = app.store.page(id);
  dialog(`History of “${titleOf(p)}”`, (close) => {
    const list = h('div.revs', h('p.quiet', 'Loading versions…'));
    const view = h('div.rev-view');
    const pick = async (r, btn) => {
      for (const b of list.children) b.setAttribute('aria-pressed', String(b === btn));
      view.replaceChildren(h('p.quiet', 'Loading…'));
      try {
        const { revision } = await get(`/pages/${id}/revisions/${r.rev}`);
        const latest = revision.content === app.store.page(id).content && revision.title === app.store.page(id).title;
        view.replaceChildren(h('div.rev-head', h('div', h('b', revision.title || 'Untitled'), h('small', dateTime(revision.created_at))), latest ? h('span.badge.calm', 'Current') : h('button.btn.primary.small', { onclick: () => { close(); app.restoreVersion(id, revision); } }, icon('undo', 15), 'Restore this version')), revision.content ? renderMarkdown(revision.content) : h('p.quiet', 'The page was empty.'));
        view.scrollTop = 0;
      } catch (e) { view.replaceChildren(h('p.quiet', e.message)); }
    };
    get(`/pages/${id}/revisions?limit=200`).then(({ revisions }) => {
      list.replaceChildren(...revisions.map((r) => { const b = h('button', { onclick: () => pick(r, b) }, h('b', ago(r.created_at)), h('small', r.app_name ? `By ${r.app_name}` : SOURCE[r.source] ?? r.source), h('small', `${r.chars.toLocaleString()} characters`)); return b; }));
      if (revisions.length) list.firstChild.click(); else list.replaceChildren(h('p.quiet', 'No versions yet.'));
    }, (e) => list.replaceChildren(h('p.quiet', e.status === 404 ? 'This page has not reached the server yet.' : e.message)));
    return h('div.revs-split', list, view);
  }, { wide: true, cls: 'history' });
}
