// Building blocks for the interface: elements, menus, dialogs, toasts.
import { icon } from './icons.js';

export { icon };
export const MAC = /Mac|iPhone|iPad/.test(navigator.platform);
export const mod = (e) => (MAC ? e.metaKey && !e.ctrlKey : e.ctrlKey && !e.metaKey);
/** Shortcut text for this computer: keys('shift', 'mod', 'K') → ⇧⌘K or Shift+Ctrl+K. */
const MAC_KEYS = { alt: '⌥', shift: '⇧', mod: '⌘', enter: '↩' };
const PC_KEYS = { mod: 'Ctrl', shift: 'Shift', alt: 'Alt', enter: 'Enter' };
export const keys = (...k) => (MAC ? k.map((x) => MAC_KEYS[x] ?? x).join('') : k.map((x) => PC_KEYS[x] ?? x).join('+'));

/** h('button.primary', { onclick }, 'Save'). Text is always set as text, never as HTML. */
export function h(spec, props, ...kids) {
  if (props instanceof Node || typeof props !== 'object' || props === null || Array.isArray(props)) { kids.unshift(props); props = {}; }
  const [tag, ...cls] = spec.split('.');
  const el = document.createElement(tag || 'div');
  if (cls.length) el.className = cls.join(' ');
  if (el.tagName === 'BUTTON') el.type = 'button';
  for (const [k, v] of Object.entries(props)) {
    if (v === undefined || v === null || v === false) continue;
    if (k === 'class') el.className += ` ${v}`;
    else if (k === 'style' && typeof v === 'object') for (const [p, x] of Object.entries(v)) el.style.setProperty(p, x);
    else if (k === 'data') Object.assign(el.dataset, v);
    else if (k.startsWith('on') || k in el) el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids.flat(Infinity).filter((x) => x !== null && x !== undefined && x !== false));
  return el;
}

export function iconButton(name, label, onclick, extra = {}) {
  return h('button.ib', { title: label, 'aria-label': label, onclick, ...extra }, icon(name));
}

export const pageIcon = (p) => h('span.pi', { 'aria-hidden': 'true' }, p?.icon || icon('page', 16));

// --- floating layers -------------------------------------------------------------------------

let open = null; // { el, close }

/** Shows `el` near a rectangle or element and closes it on Esc, an outside press or a scroll. */
export function popover(anchor, el, { side = 'below', onclose, modal = true, gap = 6 } = {}) {
  closePopover();
  const rect = anchor instanceof Element ? anchor.getBoundingClientRect() : anchor;
  const back = document.activeElement;
  el.classList.add('pop');
  (document.querySelector('dialog[open]') ?? document.body).append(el);
  const place = () => {
    const w = el.offsetWidth;
    const ht = el.offsetHeight;
    const M = 8;
    let x = side === 'right' ? rect.right + gap : side === 'end' ? rect.right - w : rect.left;
    let y = side === 'right' ? rect.top : rect.bottom + gap;
    if (side === 'above' || y + ht > innerHeight - M) y = side === 'right' ? innerHeight - ht - M : rect.top - ht - gap >= M ? rect.top - ht - gap : innerHeight - ht - M;
    x = Math.max(M, Math.min(x, innerWidth - w - M));
    y = Math.max(M, y);
    el.style.left = `${x}px`;
    el.style.top = `${y}px`;
    el.style.transformOrigin = `${Math.max(0, Math.min(w, rect.left - x + 10))}px ${y < rect.top ? '100%' : '0'}`;
  };
  place();
  const outside = (e) => { if (!el.contains(e.target)) close(); };
  const esc = (e) => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(true); } };
  const close = (refocus = false) => {
    if (open !== me) return;
    open = null;
    removeEventListener('pointerdown', outside, true);
    removeEventListener('keydown', esc, true);
    removeEventListener('resize', close);
    el.remove();
    onclose?.();
    if (refocus && modal && back?.isConnected) back.focus({ preventScroll: true });
  };
  const me = { el, close, place };
  open = me;
  addEventListener('pointerdown', outside, true);
  addEventListener('keydown', esc, true);
  addEventListener('resize', close);
  return me;
}

export function closePopover() { open?.close(); }
export const popoverOpen = () => open !== null;

/**
 * A menu. Items: { label, icon, key, run, danger, checked, items (submenu), disabled }, '-' for a
 * rule, or { head: 'Title' }. Arrow keys, Enter and typing the first letter work.
 */
export function menu(anchor, items, opts = {}) {
  const list = h('div.menu', { role: 'menu', tabIndex: -1 });
  const fill = (rows, back) => {
    list.replaceChildren(...rows.filter(Boolean).map((it) => {
      if (it === '-') return h('hr');
      if (it.head) return h('div.menu-head', it.head);
      if (it.el) return it.el;
      return h('button.mi', {
        role: it.checked === undefined ? 'menuitem' : 'menuitemradio', 'aria-checked': it.checked === undefined ? null : String(it.checked),
        class: it.danger ? 'danger' : '', disabled: it.disabled,
        onclick: () => { if (it.items) { fill(it.items, rows); me.place(); return; } me.close(true); it.run?.(); },
      }, it.emoji ? h('span.pi', it.emoji) : it.icon ? icon(it.icon) : null, h('span.ml', it.label), it.checked ? icon('check', 16) : null,
      it.key ? h('kbd', it.key) : null, it.items ? icon('chevron', 14) : null);
    }));
    if (back) list.prepend(h('button.mi.back', { onclick: () => { fill(back); me.place(); } }, icon('left', 14), h('span.ml', 'Back')));
    list.querySelector('.mi:not([disabled])')?.focus({ preventScroll: true });
  };
  list.onkeydown = (e) => {
    const all = [...list.querySelectorAll('.mi:not([disabled])')];
    const i = all.indexOf(document.activeElement);
    const to = { ArrowDown: i + 1, ArrowUp: i - 1, Home: 0, End: all.length - 1 }[e.key];
    if (to !== undefined) { e.preventDefault(); all[(to + all.length) % all.length]?.focus(); return; }
    if (e.key === 'Tab') { e.preventDefault(); return; }
    if (e.key.length === 1 && !e.metaKey && !e.ctrlKey) {
      const hit = [...all.slice(i + 1), ...all].find((b) => b.textContent.trim().toLowerCase().startsWith(e.key.toLowerCase()));
      hit?.focus();
    }
  };
  const me = popover(anchor, list, opts);
  fill(items);
  me.place();
  return me;
}

/** Right click, a long press, or the menu key opens `build()`'s items. */
export function contextMenu(el, build) {
  el.addEventListener('contextmenu', (e) => {
    const items = build(e);
    if (!items) return;
    e.preventDefault();
    e.stopPropagation();
    menu(new DOMRect(e.clientX, e.clientY, 0, 0), items, { gap: 2 });
  });
}

// --- dialogs ---------------------------------------------------------------------------------

/** A modal. `body(close)` returns its content. Resolves with whatever `close` was given. */
export function dialog(title, body, { wide = false, cls = '' } = {}) {
  closePopover();
  return new Promise((done) => {
    let value;
    const d = h('dialog.dlg', { class: `${wide ? 'wide' : ''} ${cls}`, 'aria-label': title });
    const close = (v) => { value = v; d.close(); };
    d.append(h('header', h('h2', title), iconButton('x', 'Close', () => close())), h('div.dlg-body', body(close)));
    d.onclose = () => { d.remove(); done(value); };
    d.onpointerdown = (e) => { if (e.target === d) { const r = d.getBoundingClientRect(); if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) close(); } };
    document.body.append(d);
    d.showModal();
    d.querySelector('[autofocus]')?.focus();
  });
}

/** Asks before something that cannot be undone. */
export function confirmBox(title, text, action, { danger = true } = {}) {
  return dialog(title, (close) => [
    h('p', text),
    h('div.row.end', h('button.btn', { onclick: () => close(false) }, 'Cancel'), h('button.btn', { class: danger ? 'danger' : 'primary', autofocus: true, onclick: () => close(true) }, action)),
  ]);
}

export function toast(text, { action, run, error = false, stay = error ? 7000 : 4000 } = {}) {
  let host = document.getElementById('toasts');
  if (!host) { host = h('div', { id: 'toasts', 'aria-live': 'polite' }); }
  (document.querySelector('dialog[open]') ?? document.body).append(host);
  const t = h('div.toast', { class: error ? 'error' : '' }, h('span', text), action ? h('button', { onclick: () => { t.remove(); run(); } }, action) : null);
  host.replaceChildren(t);
  setTimeout(() => t.remove(), stay);
}

/** Copies text. The modern call needs HTTPS, so plain HTTP uses the old one. */
export async function copyText(text, note = 'Copied') {
  try {
    if (!navigator.clipboard) throw new Error('insecure');
    await navigator.clipboard.writeText(text);
  } catch {
    const ta = h('textarea.offscreen', { value: text, readOnly: true });
    const back = document.activeElement;
    (document.querySelector('dialog[open]') ?? document.body).append(ta);
    ta.select();
    const ok = document.execCommand('copy');
    ta.remove();
    back?.focus?.({ preventScroll: true });
    if (!ok) { toast('Copying isn’t allowed here. Select the text and copy it by hand.', { error: true }); return; }
  }
  if (note) toast(note);
}

export function pickFiles(accept, multiple = true) {
  return new Promise((ok) => {
    const input = h('input', { type: 'file', accept, multiple });
    input.onchange = () => ok([...input.files]);
    input.oncancel = () => ok([]);
    input.click();
  });
}

const rel = new Intl.RelativeTimeFormat(undefined, { numeric: 'auto', style: 'long' });
export function ago(iso) {
  const s = (new Date(iso) - Date.now()) / 1000;
  if (s > -45) return 'just now';
  if (s > -3600) return rel.format(Math.round(s / 60), 'minute');
  if (s > -86400) return rel.format(Math.round(s / 3600), 'hour');
  if (s > -604800) return rel.format(Math.round(s / 86400), 'day');
  return new Date(iso).toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' });
}
export const dateTime = (iso) => new Date(iso).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });

/** Runs `fn` with the button showing that it is busy; errors become a toast unless `fail` takes them. */
export async function busy(button, fn, fail = (e) => toast(e.message, { error: true })) {
  button.disabled = true;
  button.classList.add('busy');
  try { return await fn(); } catch (e) { fail(e); return undefined; } finally { button.disabled = false; button.classList.remove('busy'); }
}
