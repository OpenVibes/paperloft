// Choosing an emoji, a cover or a page.
import { h, icon, popover, toast, pickFiles, dialog } from './dom.js';
import { COVER_GROUPS } from '../core/cover.js';
import { upload } from '../api.js';
import { titleOf } from '../store.js';

const SUGGESTED = ['📄', '📝', '📚', '💡', '🎯', '✅', '📅', '🚀', '🧠', '🏠', '💼', '🎨', '🔧', '📊', '🌱', '⭐', '❤️', '🔥', '🍎', '✈️'];
let catalog = null;

/** Calls `pick(emoji | null)`. */
export async function emojiPicker(anchor, current, pick) {
  const grid = h('div.emoji-grid');
  const cells = (list) => h('div.emojis', list.map(([e, name]) => h('button', { title: name, 'aria-label': name || e, onclick: () => { pop.close(true); pick(e); } }, e)));
  const search = h('input', { type: 'search', placeholder: 'Search emoji', 'aria-label': 'Search emoji' });
  const el = h('div.emoji', h('div.row', search,
    h('button.btn.small', { onclick: () => { const all = catalog?.flatMap(([, l]) => l) ?? []; if (all.length) { pop.close(true); pick(all[Math.floor(Math.random() * all.length)][0]); } } }, 'Random'),
    current ? h('button.btn.small', { onclick: () => { pop.close(true); pick(null); } }, 'Remove') : null), grid);
  const fill = () => {
    const q = search.value.trim().toLowerCase();
    if (!q) { grid.replaceChildren(h('h3', 'Suggested'), cells(SUGGESTED.map((e) => [e, ''])), ...(catalog ?? []).flatMap(([title, list]) => [h('h3', title), cells(list)])); return; }
    const hits = (catalog ?? []).flatMap(([, l]) => l).filter(([, name]) => name.includes(q)).slice(0, 200);
    grid.replaceChildren(hits.length ? cells(hits) : h('p.quiet', `No emoji match “${q}”`));
  };
  search.oninput = fill;
  search.onkeydown = (e) => { if (e.key === 'Enter') { e.preventDefault(); grid.querySelector('.emojis button')?.click(); } };
  fill();
  const pop = popover(anchor, el);
  search.focus();
  try { catalog ??= await (await fetch(new URL('../../img/emoji.json', import.meta.url))).json(); fill(); } catch { /* the suggestions still work */ }
}

/** Calls `pick(cover text | null)`. */
export function coverPicker(anchor, current, pick) {
  const choose = (v) => { pop.close(true); pick(v); };
  const tile = (p) => h('button.cover-tile', { title: p.label, 'aria-label': `${p.label} cover`, 'aria-pressed': String(current === `preset:${p.name}`), style: { background: p.thumb ? `url("${p.thumb}") center / cover` : p.css }, onclick: () => choose(`preset:${p.name}`) });
  const link = h('input', { type: 'url', placeholder: 'https://… a picture’s link', 'aria-label': 'Picture link' });
  const el = h('div.covers',
    current ? h('button.btn.small.remove', { onclick: () => choose(null) }, 'Remove cover') : null,
    h('h3', 'Your picture'),
    h('div.row', h('button.btn.small', { onclick: async (e) => {
      const btn = e.currentTarget;
      const [file] = await pickFiles('image/*', false);
      if (!file) return;
      btn.classList.add('busy');
      try { choose((await upload(file)).url); } catch (err) { toast(err.message, { error: true }); } finally { btn.classList.remove('busy'); }
    } }, icon('upload', 16), 'Upload'),
    h('form.row.grow', { onsubmit: (e) => { e.preventDefault(); const u = link.value.trim(); if (/^https?:\/\/\S+$/.test(u) && u.length < 2000) choose(u); else toast('That is not a link to a picture.', { error: true }); } }, link, h('button.btn.small', { type: 'submit' }, 'Use link'))),
    COVER_GROUPS.map(([title, list]) => [h('h3', title), h('div.cover-tiles', list.map(tile))]));
  const pop = popover(anchor, el, { side: 'end' });
}

/** A searchable list of pages in a dialog. Resolves with a page or null. */
export function pagePicker(app, title, { exclude = () => false, extra = [] } = {}) {
  const { tree } = app.store;
  return dialog(title, (close) => {
    const list = h('div.menu.flat', { role: 'listbox' });
    const input = h('input', { type: 'search', placeholder: 'Find a page', 'aria-label': 'Find a page', autofocus: true });
    const draw = () => {
      const q = input.value.trim().toLowerCase();
      const pages = tree.recent(Infinity).filter((p) => !exclude(p) && (!q || titleOf(p).toLowerCase().includes(q))).slice(0, 60);
      list.replaceChildren(...extra.filter((x) => !q || x.label.toLowerCase().includes(q)).map((x) => h('button.mi', { onclick: () => close(x) }, icon(x.icon), h('span.ml', x.label))),
        ...pages.map((p) => h('button.mi', { onclick: () => close(p) }, h('span.pi', p.icon || icon('page', 16)), h('span.ml', titleOf(p), h('small', app.pathOf(p))))));
      if (!list.childElementCount) list.append(h('p.quiet', 'No page has that title.'));
    };
    input.oninput = draw;
    input.onkeydown = (e) => { if (e.key === 'Enter') { e.preventDefault(); list.querySelector('.mi')?.click(); } if (e.key === 'ArrowDown') { e.preventDefault(); list.querySelector('.mi')?.focus(); } };
    list.onkeydown = (e) => { const all = [...list.children]; const i = all.indexOf(document.activeElement); if (e.key === 'ArrowDown') { e.preventDefault(); all[i + 1]?.focus(); } if (e.key === 'ArrowUp') { e.preventDefault(); (all[i - 1] ?? input).focus(); } };
    draw();
    return [input, list];
  });
}
