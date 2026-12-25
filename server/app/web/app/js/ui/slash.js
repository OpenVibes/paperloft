// The `/` menu: filters while you type after the slash. `[[` opens the page picker.
import { h, icon } from './dom.js';
import { caretRect, selectionIn } from './richtext.js';

export const TURN_INTO = [
  { title: 'Text', icon: 'text', type: 'paragraph' },
  { title: 'Heading 1', icon: 'h1', type: 'heading', extra: { level: 1 } },
  { title: 'Heading 2', icon: 'h2', type: 'heading', extra: { level: 2 } },
  { title: 'Heading 3', icon: 'h3', type: 'heading', extra: { level: 3 } },
  { title: 'Bulleted list', icon: 'bullet', type: 'bullet' },
  { title: 'Numbered list', icon: 'numbered', type: 'numbered' },
  { title: 'To-do list', icon: 'todo', type: 'todo', extra: { checked: false } },
  { title: 'Quote', icon: 'quote', type: 'quote' },
  { title: 'Callout', icon: 'NOTE', type: 'callout', extra: { tone: 'NOTE' } },
  { title: 'Code', icon: 'code', type: 'code', extra: { lang: '' } },
];

const turn = (title, sub, ic, words, type, extra) => ({ title, sub, icon: ic, words, run: (ed, i) => ed.turnInto(i, type, extra) });
const ITEMS = [
  turn('Text', 'Plain paragraph', 'text', 'paragraph p plain', 'paragraph'),
  turn('Heading 1', 'Big section heading', 'h1', 'h1 title #', 'heading', { level: 1 }),
  turn('Heading 2', 'Medium section heading', 'h2', 'h2 ##', 'heading', { level: 2 }),
  turn('Heading 3', 'Small section heading', 'h3', 'h3 ###', 'heading', { level: 3 }),
  turn('Bulleted list', 'A simple list', 'bullet', 'ul unordered -', 'bullet'),
  turn('Numbered list', 'A list that counts', 'numbered', 'ol ordered 1.', 'numbered'),
  turn('To-do list', 'Tasks with checkboxes', 'todo', 'todo task checkbox check []', 'todo', { checked: false }),
  turn('Table', 'Rows and columns', 'table', 'grid |', 'table'),
  { title: 'New sub-page', sub: 'A page inside this one', icon: 'page', words: 'child subpage', run: (ed) => ed.app.newSubPage() },
  { title: 'Picture', sub: 'Upload a picture', icon: 'image', words: 'image photo upload file img', run: (ed, i) => ed.pickAndAdd('image/*', i) },
  { title: 'PDF', sub: 'Read a PDF in the page', icon: 'pdf', words: 'document paper file import upload attach', run: (ed, i) => ed.pickAndAdd('application/pdf', i) },
  { title: 'Link to page', sub: 'Point to another page', icon: 'link', words: 'mention page @ [[', run: (ed) => ed.app.pickPage((p) => ed.insertPageLink(p)) },
  turn('Quote', 'Capture a quote', 'quote', 'blockquote >', 'quote'),
  ...[['NOTE', 'Highlight a note', 'info'], ['TIP', 'Highlight a tip', 'idea'], ['IMPORTANT', 'Something important', ''], ['WARNING', 'Warn about something', 'caution'], ['CAUTION', 'Flag a risk', 'danger']]
    .map(([t, sub, w]) => turn(`Callout: ${t[0]}${t.slice(1).toLowerCase()}`, sub, t, `callout ${w}`, 'callout', { tone: t })),
  turn('Code', 'A block of code', 'code', 'snippet ``` pre', 'code', { lang: '' }),
  turn('Divider', 'A line between blocks', 'divider', 'hr line --- separator', 'divider'),
  { title: 'Import text', sub: 'Read the text in a picture or PDF', icon: 'scan', words: 'ocr scan extract', run: (ed, i) => ed.readText(i) },
  { title: 'Ask AI', sub: 'Ask about your notes', icon: 'ask', words: 'ai question chat assistant', run: (ed) => ed.app.openPanel('ask') },
  ...[['continue', 'Continue writing', 'Let AI carry on from here', 'write'], ['summarize', 'Summarize page', 'A short version below', 'tldr'], ['action_items', 'Find action items', 'Pull out the tasks', 'todo tasks'], ['improve', 'Improve writing', 'Polish this page', 'rewrite']]
    .map(([action, title, sub, w]) => ({ title: `AI: ${title}`, sub, icon: 'spark', words: `ai ${w}`, run: (ed) => ed.app.transform({ ...ed.aiTarget(), action }) })),
];

function find(q) {
  const s = q.trim().toLowerCase();
  if (!s) return ITEMS;
  const score = (it) => {
    const t = it.title.toLowerCase();
    const w = it.words.split(' ');
    if (t === s) return 0;
    if (t.startsWith(s)) return 1;
    if (t.split(' ').some((x) => x.startsWith(s))) return 2;
    if (w.some((x) => x.startsWith(s))) return 3;
    return t.includes(s) ? 4 : 9;
  };
  return ITEMS.map((it, n) => [score(it), n, it]).filter((x) => x[0] < 9).sort((a, b) => a[0] - b[0] || a[1] - b[1]).map((x) => x[2]);
}

export class SlashMenu {
  constructor(editor) { this.ed = editor; this.el = h('div.menu.slash', { role: 'listbox', 'aria-label': 'Insert', hidden: true }); document.body.append(this.el); }

  /** Called after typing in a block. */
  track(el, text, sel) {
    const at = sel[1];
    const before = text.slice(0, at);
    if (before.endsWith('[[')) {
      this.hide();
      this.ed.app.pickPage((p) => { this.ed.apply((t, s) => ({ text: t.slice(0, s[0] - 2) + t.slice(s[0]), sel: [s[0] - 2, s[0] - 2] })); this.ed.insertPageLink(p); });
      return;
    }
    if (!this.open && /(^|\s)\/$/.test(before)) this.open = { el, start: at - 1 };
    if (this.open) this.#update(before);
  }

  /** The caret moved without typing: close when it leaves the command. */
  moved(el, sel) { if (this.open && (el !== this.open.el || sel[0] <= this.open.start || sel[0] !== sel[1])) this.hide(); }

  #update(before) {
    const { start } = this.open;
    const q = before.slice(start + 1);
    if (before[start] !== '/' || q.includes('\n') || q.length > 30) { this.hide(); return; }
    this.items = find(q);
    if (!this.items.length) { this.el.hidden = true; if (q.length > 12) this.hide(); return; }
    this.index = 0;
    this.#draw();
  }

  openHere() {
    const el = this.ed.active();
    if (!el) return;
    this.open = { el, start: -1 };
    this.items = ITEMS;
    this.index = 0;
    this.#draw();
    // Typing now starts a normal paragraph, so the menu goes away.
    el.addEventListener('beforeinput', () => this.hide(), { once: true });
  }

  #draw() {
    this.el.hidden = false;
    this.el.replaceChildren(...this.items.map((it, i) => h('button.mi.two', {
      role: 'option', 'aria-selected': String(i === this.index), tabIndex: -1,
      onpointerdown: (e) => { e.preventDefault(); this.index = i; this.commit(); },
    }, h('span.tile', icon(it.icon)), h('span.ml', it.title, h('small', it.sub)))));
    const r = caretRect(this.open.el);
    const box = this.el.getBoundingClientRect();
    const below = r.bottom + 6 + box.height < innerHeight - 8;
    this.el.style.left = `${Math.max(8, Math.min(r.left - 8, innerWidth - box.width - 8))}px`;
    this.el.style.top = `${below ? r.bottom + 6 : Math.max(8, r.top - box.height - 6)}px`;
    this.el.children[this.index]?.scrollIntoView({ block: 'nearest' });
  }

  hide() { this.open = null; this.items = []; this.el.hidden = true; }

  key(e) {
    if (!this.open || this.el.hidden) return false;
    const n = this.items.length;
    if (e.key === 'ArrowDown') this.index = (this.index + 1) % n;
    else if (e.key === 'ArrowUp') this.index = (this.index + n - 1) % n;
    else if (e.key === 'Enter' || e.key === 'Tab') { e.preventDefault(); e.stopPropagation(); this.commit(); return true; } else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); this.hide(); return true; } else return false;
    e.preventDefault();
    e.stopPropagation();
    [...this.el.children].forEach((c, i) => c.setAttribute('aria-selected', String(i === this.index)));
    this.el.children[this.index].scrollIntoView({ block: 'nearest' });
    return true;
  }

  /** Runs the chosen command, taking `/words` out of the text first. */
  commit() {
    if (!this.open || this.el.hidden || !this.items.length) return false;
    const { el, start } = this.open;
    const item = this.items[this.index];
    this.hide();
    const sel = selectionIn(el) ?? [el.field.text.length, el.field.text.length];
    if (start >= 0) el.field.set(el.field.text.slice(0, start) + el.field.text.slice(sel[1]), [start, start], 'edit');
    const id = el.closest('.b').dataset.id;
    item.run(this.ed, this.ed.blocks.findIndex((b) => b.id === id));
    return true;
  }
}
