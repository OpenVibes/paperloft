// "Tidy up": pages in Personal that agents wrote, grouped by what the page history really knows.
// Nothing is ticked in advance, and only what is ticked moves, in one step that can be undone.
import { h, icon, dialog, toast, busy, pageIcon, ago } from './dom.js';
import { get, post } from '../api.js';
import { titleOf } from '../store.js';
import { nameOf } from './spacemenu.js';

const pages = (n) => `${n} page${n === 1 ? '' : 's'}`;

export async function tidyDialog(app) {
  app.view.flush();
  if (app.store.pending) await app.sync.run(); // the server has to know where the pages are now
  await dialog('Tidy up Personal', (close) => {
    const body = h('div.tidy', h('p.quiet', 'Looking through the page history…'));
    const draw = async () => {
      try {
        const { groups } = await get('/collections/suggestions');
        body.replaceChildren(...(groups.length ? [h('p.quiet', 'Pages in Personal that agents wrote. Tick the ones to move. The rest stay where they are.'), ...groups.map((g) => group(app, g, draw, close))]
          : [h('p', 'Nothing to tidy up. No page in Personal was written by an agent.')]));
      } catch (e) { body.replaceChildren(h('div.note.bad', icon('warn'), h('span', e.message), h('button.btn.small', { onclick: draw }, 'Try again'))); }
    };
    draw();
    return body;
  }, { wide: true });
}

function group(app, g, redraw, close) {
  const { tree } = app.store;
  const boxes = g.pages.map((p) => h('input', { type: 'checkbox', value: p.id }));
  const all = h('input', { type: 'checkbox' });
  const ticked = () => boxes.filter((b) => b.checked).map((b) => b.value);
  // The app is only certain when the key said so. Otherwise the person says where they go.
  const name = g.basis === 'app' ? null : h('input', { placeholder: 'App or collection', maxLength: 100, 'aria-label': 'Where these pages go', autocomplete: 'off', oninput: () => show() });
  const known = [...tree.collections, ...tree.workspaces];
  const options = h('datalist', { id: `tidy-${g.basis}-${g.pages[0].id}` }, known.map((w) => h('option', { value: nameOf(w) })));
  name?.setAttribute('list', options.id);
  const target = () => (name ? name.value.trim() : g.app_name);
  const button = h('button.btn.primary', { type: 'submit' });
  const show = () => {
    const n = ticked().length;
    all.checked = n === boxes.length;
    all.indeterminate = n > 0 && n < boxes.length;
    button.disabled = !n || !target();
    button.textContent = n ? `Move ${pages(n)}${target() ? ` to ${target()}` : ''}` : 'Move';
  };
  all.onchange = () => { for (const b of boxes) b.checked = all.checked; show(); };
  for (const b of boxes) b.onchange = show;
  const title = { app: g.app_name, key: `Key “${g.key_name}”`, unknown: 'Not known which app' }[g.basis];
  const form = h('form.tidy-group', { onsubmit: (e) => { e.preventDefault(); busy(button, async () => { await move(app, ticked(), target(), known); await redraw(); if (!form.isConnected && !document.querySelector('.tidy-group')) close(); }).then(show); } },
    h('h3', title), h('p.quiet', g.note),
    h('ul.ticks', boxes.length < 2 ? null : h('li.every', h('label', all, h('span', `All ${pages(g.pages.length)}`))),
      g.pages.map((p, i) => h('li', h('label', boxes[i], pageIcon(p), h('span.name', titleOf(p)), h('small', [p.sub_pages ? `with ${p.sub_pages} sub-page${p.sub_pages === 1 ? '' : 's'}` : '', ago(p.updated_at)].filter(Boolean).join(' · ')))))),
    h('div.row.end', name, options, button));
  show();
  return form;
}

async function move(app, ids, name, known) {
  const there = known.find((w) => nameOf(w).toLowerCase() === name.toLowerCase());
  const to = there ? { collection: there.id } : { app_name: name };
  let done = await post('/collections/suggestions/move', { page_ids: ids, ...to });
  await app.sync.run();
  const label = done.workspace.name;
  const step = {
    undo: async () => {
      try {
        const { returned, left } = await post('/collections/suggestions/undo', { workspace_id: done.workspace.id, created: done.created, moved: done.moved });
        await app.sync.run();
        toast(`${pages(returned)} back in Personal${left ? `. ${pages(left)} had been moved since and stayed` : ''}.`);
      } catch (e) { toast(e.message, { error: true }); }
    },
    redo: async () => {
      try { done = await post('/collections/suggestions/move', { page_ids: ids, ...to }); await app.sync.run(); } catch (e) { toast(e.message, { error: true }); }
    },
  };
  app.history.push(step);
  toast(`${pages(done.moved.length)} moved to ${label}`, { action: 'Undo', stay: 8000, run: () => (app.history.past.at(-1) === step ? app.undo() : step.undo()) });
}
