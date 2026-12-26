// What you can do to a workspace or a collection, for the index and for its own page.
import { h, dialog, toast, keys } from './dom.js';
import { emojiPicker } from './pickers.js';
import { suggestedCover } from '../core/cover.js';

export const COLORS = ['gray', 'brown', 'orange', 'yellow', 'green', 'blue', 'purple', 'pink', 'red'];
export const isCollection = (w) => w.kind === 'app';
export const nameOf = (w) => w.name || 'Untitled';
const count = (n) => `${n} page${n === 1 ? '' : 's'}`;

/** Menu items. `inIndex` adds what only makes sense in the list on the left. */
export function spaceMenu(app, id, { inIndex = false, rename, anchor } = {}) {
  const { store, history } = app;
  const { tree } = store;
  const w = tree.spaces.get(id);
  const list = isCollection(w) ? tree.collections : tree.workspaces;
  const i = list.indexOf(w);
  const save = (fields) => history.act(() => store.editSpace(id, fields));
  const place = (j) => {
    const rest = list.filter((x) => x !== w);
    const [a, b] = [rest[j - 1], rest[j]];
    save({ sort_order: a && b ? (a.sort_order + b.sort_order) / 2 : a ? a.sort_order + 1024 : b.sort_order - 1024 });
  };
  return [
    inIndex ? { label: 'Open as a page', icon: 'open', key: keys('mod', 'enter'), run: () => app.openSpace(id) } : null,
    { label: 'New page', icon: 'plus', run: () => app.newPage({ space: id }) },
    { label: 'Rename', icon: 'pen', run: rename },
    { label: 'Change icon…', icon: 'smile', run: () => emojiPicker(anchor, w.icon, (e) => save({ icon: e })) },
    { label: 'Color', icon: 'color', items: [
      { label: 'No color', checked: !w.color, run: () => save({ color: null }) },
      ...COLORS.map((c) => ({ label: c[0].toUpperCase() + c.slice(1), emoji: h('span.swatch', { class: `bg-${c}` }), checked: w.color === c, run: () => save({ color: c }) })),
    ] },
    inIndex ? null : w.cover ? { label: 'Remove cover', icon: 'cover', run: () => save({ cover: null }) } : { label: 'Add cover', icon: 'cover', run: () => save({ cover: suggestedCover() }) },
    inIndex ? { label: 'Move up', icon: 'up', disabled: i === 0, run: () => place(i - 1) } : null,
    inIndex ? { label: 'Move down', icon: 'dn', disabled: i === list.length - 1, run: () => place(i + 1) } : null,
    '-', { label: isCollection(w) ? 'Delete collection…' : 'Delete workspace…', icon: 'trash', danger: true, run: () => deleteSpace(app, id) },
  ];
}

/** Asks what to do with the pages, then deletes. One step to undo, whichever was chosen. */
async function deleteSpace(app, id) {
  const { store, history } = app;
  const w = store.tree.spaces.get(id);
  const n = store.tree.count(id);
  const what = isCollection(w) ? 'collection' : 'workspace';
  const option = (value, label, hint) => h('label.choice', h('input', { type: 'radio', name: 'pages', value, checked: value === 'keep' }), h('span', h('b', label), h('small', hint)));
  const answer = await dialog(`Delete “${nameOf(w)}”?`, (close) => {
    const form = h('form.stack', { onsubmit: (e) => { e.preventDefault(); close(new FormData(form).get('pages') ?? 'keep'); } },
      n ? h('div.choices', { role: 'radiogroup', 'aria-label': 'Its pages' },
        option('keep', 'Move its pages to Personal', `${count(n)}, nothing is deleted.`), option('trash', 'Move its pages to the Trash', 'You can restore them from there.'))
        : h('p', 'There are no pages in it.'),
      isCollection(w) ? h('p.quiet', `It comes back, empty, the next time ${w.app_name} writes a page.`) : null,
      h('div.row.end', h('button.btn', { onclick: () => close() }, 'Cancel'), h('button.btn.danger', { type: 'submit', autofocus: true }, `Delete ${what}`)));
    return form;
  });
  if (!answer) return;
  const trash = answer === 'trash';
  let at = id;
  let gone;
  const remove = () => { if (store.tree.spaces.has(at)) gone = store.removeSpace(at, { trash }); };
  if (app.view.space === id) app.home();
  remove();
  const step = { undo: () => { if (!store.tree.spaces.has(at)) at = store.restoreSpace(gone); }, redo: remove };
  history.push(step);
  toast(`“${nameOf(w)}” is gone.${n ? ` Its pages are in ${trash ? 'the Trash' : 'Personal'}.` : ''}`, { action: 'Undo', stay: 7000, run: () => (history.past.at(-1) === step ? app.undo() : step.undo()) });
}
