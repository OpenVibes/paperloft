// The banner across the top of a page, a workspace or a collection: show, change, reposition.
import { h, icon } from './dom.js';
import { coverPicker } from './pickers.js';
import { coverText, parseCover } from '../core/cover.js';

export class Banner {
  /** `save(cover text | null)` stores what was picked. */
  constructor(save) {
    this.save = save;
    this.el = h('div.cover');
  }

  /** Draws a cover if it changed. Returns whether there is one. */
  show(cover, force = false) {
    const c = parseCover(cover);
    if (this.shown === cover && !force) return Boolean(c);
    this.shown = cover;
    if (!c) { this.el.replaceChildren(); return false; }
    const change = h('button', { onclick: (e) => coverPicker(e.currentTarget, this.shown, this.save) }, 'Change cover');
    if (!c.src) { this.el.replaceChildren(h('div.fill', { style: { background: c.css } }), h('div.cover-tools', change)); return true; }
    const img = h('img', { src: c.src, alt: '', style: { 'object-position': `50% ${c.y}%` }, draggable: false, onerror: () => img.replaceWith(h('div.fill.broken', icon('image'), 'The cover picture could not be loaded')) });
    this.el.replaceChildren(img, h('div.cover-tools', change, c.preset ? null : h('button', { onclick: () => this.#reposition(img, c) }, 'Reposition')));
    return true;
  }

  #reposition(img, c) {
    let y = c.y;
    const tools = this.el.querySelector('.cover-tools');
    const done = (keep) => { this.el.classList.remove('moving'); img.onpointerdown = null; const cover = keep ? coverText(c.base, y) : this.shown; if (keep) this.save(cover); this.show(cover, true); };
    this.el.classList.add('moving');
    tools.replaceChildren(h('span', 'Drag the picture up or down'), h('button', { onclick: () => done(true) }, 'Save position'), h('button', { onclick: () => done(false) }, 'Cancel'));
    img.onpointerdown = (e) => {
      e.preventDefault();
      img.setPointerCapture(e.pointerId);
      const from = y;
      const spare = Math.max(1, (img.naturalHeight * img.clientWidth) / img.naturalWidth - img.clientHeight);
      img.onpointermove = (m) => { y = Math.max(0, Math.min(100, from - ((m.clientY - e.clientY) / spare) * 100)); img.style.objectPosition = `50% ${y}%`; };
      img.onpointerup = () => { img.onpointermove = null; };
    };
  }
}
