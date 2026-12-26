// A page as a card: its cover, icon, title and first lines. Home and the workspace pages use it.
import { h, pageIcon } from './dom.js';
import { parseCover } from '../core/cover.js';
import { plainText } from '../core/inline.js';
import { titleOf } from '../store.js';

/** The first lines of a page as plain text, without tables, code, pictures and list marks. */
export function firstLines(content, n) {
  return plainText(content.slice(0, 700).split('\n').filter((l) => l.trim() && !/^(\||```|<!--|---|!\[|\[📄)/.test(l))
    .map((l) => l.replace(/^\s*(#{1,3} |[-*] (\[[ x]\] )?|\d+\. |> ?(\[!\w+\])?)/i, '')).filter(Boolean).slice(0, n).join('\n'));
}

/** `tint` colours the strip of a page without a cover. */
export function pageCard(p, note, { lines = 4, tint = null } = {}) {
  const c = parseCover(p.cover);
  const text = firstLines(p.content, lines);
  const strip = c ? h('span.strip', { style: c.src ? { 'background-image': `url("${encodeURI(decodeURI(c.thumb ?? c.src))}")`, 'background-position': `50% ${c.y}%` } : { background: c.css } })
    : tint ? h('span.strip', { class: `bg-${tint}` }) : null;
  return h('a.card-page', { href: `#/p/${p.id}` }, strip, h('span.ct', pageIcon(p), h('b', titleOf(p))), text ? h('span.cx', text) : null, h('small', note));
}
