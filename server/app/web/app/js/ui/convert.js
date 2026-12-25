// Blocks as read-only elements (AI answers, history, the clipboard), and web pages as Markdown.
import { h, icon } from './dom.js';
import { renderInline } from './richtext.js';
import { numberLabels, isList, parse } from '../core/markdown.js';
import { Table, parseCheckbox } from '../core/table.js';
import { imageInLine, mediaSrc, pdfInLine } from '../core/files.js';

/** Markdown drawn read-only, looking like the editor. */
export function renderMarkdown(md) {
  const blocks = parse(md);
  const labels = numberLabels(blocks);
  return h('div.read', blocks.map((b, i) => {
    const extra = `${b.level ? ` h${b.level}` : ''}${b.checked ? ' done' : ''}${b.tone ? ` tone-${b.tone.toLowerCase()}` : ''}`;
    const lead = b.type === 'bullet' ? h('span.dot', { class: `d${b.indent % 3}` }) : b.type === 'numbered' ? h('span.num', `${labels[i]}.`)
      : b.type === 'todo' ? h('span.check', { 'aria-label': b.checked ? 'Done' : 'Not done', role: 'img' }, icon('check', 14)) : b.type === 'callout' ? h('span.tone', icon(b.tone)) : null;
    if (b.type === 'divider') return h('div.b.b-divider', h('hr'));
    if (b.type === 'code') return h('div.b.b-code', h('div.t.mono', b.text));
    if (b.type === 'table') { const t = Table.parse(b.text); return t ? h('div.b.b-table', h('div.table-scroll', tableEl(t))) : h('div.b.b-raw', h('div.t.mono', b.text)); }
    if (b.type === 'image') { const img = imageInLine(b.text); const src = mediaSrc(img.url); return h('div.b.b-image', src ? h('figure', h('img', { src, alt: img.alt, loading: 'lazy' })) : img.alt); }
    if (b.type === 'pdf') { const p = pdfInLine(b.text); return h('div.b.b-pdf', h('div.pdf-head', icon('pdf'), h('a', { href: `/api/v1/files/${p.id}`, target: '_blank', rel: 'noopener' }, p.name))); }
    return h(`div.b.b-${b.type}`, { class: extra, style: { '--in': b.indent ?? 0 } }, h('div.lead', lead), h('div.t', renderInline(b.text)));
  }));
}

function tableEl(t) {
  const cell = (tag, s, c) => {
    const box = tag === 'td' ? parseCheckbox(s) : null;
    const el = h(tag, box ? h('span.box', { 'aria-checked': String(box.checked), role: 'img', 'aria-label': box.checked ? 'Done' : 'Not done' }) : null, h('div.cell', renderInline(box ? box.label : s)));
    if (t.align[c] !== 'none') el.style.textAlign = t.align[c];
    if (box) el.classList.add('has-box');
    return el;
  };
  return h('table.grid', h('thead', h('tr', t.header.map((s, c) => cell('th', s, c)))), h('tbody', t.rows.map((r) => h('tr', r.map((s, c) => cell('td', s, c))))));
}

/** Simple HTML for pasting into other apps. */
export function blocksToHtml(blocks) {
  const root = h('div');
  let list = null;
  for (const b of blocks) {
    if (isList(b)) {
      const tag = b.type === 'numbered' ? 'ol' : 'ul';
      if (list?.localName !== tag) { list = h(tag); root.append(list); }
      list.append(h('li', { style: b.indent ? { 'margin-left': `${b.indent * 1.5}em` } : {} }, b.type === 'todo' ? (b.checked ? '☑ ' : '☐ ') : null, renderInline(b.text)));
      continue;
    }
    list = null;
    if (b.type === 'table') { const t = Table.parse(b.text); if (t) root.append(tableEl(t)); continue; }
    if (b.type === 'divider') { root.append(h('hr')); continue; }
    if (b.type === 'code') { root.append(h('pre', h('code', b.text))); continue; }
    const tag = b.type === 'heading' ? `h${b.level}` : b.type === 'quote' || b.type === 'callout' ? 'blockquote' : 'p';
    root.append(h(tag, renderInline(b.text)));
  }
  for (const el of root.querySelectorAll('[class]')) el.removeAttribute('class');
  return root.innerHTML;
}

const SKIP = new Set(['SCRIPT', 'STYLE', 'HEAD', 'NOSCRIPT', 'TEMPLATE', 'SVG', 'BUTTON', 'INPUT', 'IFRAME']);
const BLOCK = new Set(['P', 'DIV', 'SECTION', 'ARTICLE', 'HEADER', 'FOOTER', 'MAIN', 'ASIDE', 'FIGURE', 'DL', 'DT', 'DD', 'ADDRESS', 'BODY', 'HTML', 'FORM', 'NAV']);

/** What a copied web page looks like as note Markdown. DOMParser never runs scripts or loads pictures. */
export function htmlToMarkdown(html) {
  const doc = new DOMParser().parseFromString(html, 'text/html');
  const out = [];
  let line = '';
  const flush = () => { const t = line.replace(/[ \t]*\n[ \t]*/g, '\n').trim(); if (t) out.push(t); line = ''; };

  const inline = (node) => {
    if (node.nodeType === 3) return node.data.replace(/\s+/g, ' ');
    if (node.nodeType !== 1 || SKIP.has(node.tagName.toUpperCase())) return '';
    const inner = [...node.childNodes].map(inline).join('');
    const wrap = (m) => { const [, a, t, z] = /^(\s*)([\s\S]*?)(\s*)$/.exec(inner); return t ? `${a}${m}${t}${m}${z}` : inner; };
    switch (node.tagName) {
      case 'BR': return '\n';
      case 'B': case 'STRONG': return /^(normal|[1-4]00)$/.test(node.style.fontWeight) ? inner : wrap('**');
      case 'I': case 'EM': return wrap('*');
      case 'S': case 'DEL': case 'STRIKE': return wrap('~~');
      case 'CODE': case 'KBD': return wrap('`');
      case 'MARK': return wrap('==');
      case 'A': { const href = node.getAttribute('href') ?? ''; return /^(https?:|mailto:|page:)/i.test(href) && inner.trim() ? `[${inner.trim().replace(/[[\]]/g, '')}](${href.replaceAll(' ', '%20')})` : inner; }
      case 'IMG': { const src = node.getAttribute('src') ?? ''; return /^https?:\/\/[^\s)]+$/i.test(src) ? `![${(node.alt ?? '').replace(/[[\]\n]/g, '')}](${src})` : ''; }
      default: return inner;
    }
  };

  const items = (list, depth) => {
    let n = 0;
    const rows = [];
    for (const li of list.children) {
      if (/^[OU]L$/.test(li.tagName)) { rows.push(...items(li, depth + 1)); continue; }
      if (li.tagName !== 'LI') continue;
      n += 1;
      const box = li.querySelector(':scope > input[type=checkbox], :scope > label > input[type=checkbox], :scope > p > input[type=checkbox]');
      const subs = [...li.querySelectorAll('ul, ol')].filter((s) => s.parentElement.closest('li') === li);
      const copy = li.cloneNode(true);
      copy.querySelectorAll('ul, ol').forEach((s) => s.remove());
      const text = inline(copy).replace(/\s+/g, ' ').trim();
      const mark = box ? `- [${box.checked ? 'x' : ' '}] ` : list.tagName === 'OL' ? `${n}. ` : '- ';
      rows.push(`${'   '.repeat(depth)}${mark}${text}`);
      for (const s of subs) rows.push(...items(s, depth + 1));
    }
    return rows;
  };

  const walk = (node) => {
    for (const c of node.childNodes) {
      const tag = c.nodeType === 1 ? c.tagName : null;
      if (tag && SKIP.has(tag.toUpperCase())) continue;
      const head = tag && /^H([1-6])$/.exec(tag);
      if (head) { flush(); const t = inline(c).replace(/\s+/g, ' ').trim(); if (t) out.push(`${'#'.repeat(Math.min(3, Number(head[1])))} ${t}`); continue; }
      if (tag === 'UL' || tag === 'OL') { flush(); const r = items(c, 0); if (r.length) out.push(r.join('\n')); continue; }
      if (tag === 'PRE') { flush(); out.push(`\`\`\`\n${c.textContent.replace(/\n$/, '')}\n\`\`\``); continue; }
      if (tag === 'HR') { flush(); out.push('---'); continue; }
      if (tag === 'BLOCKQUOTE') { flush(); const t = [...c.childNodes].map(inline).join('').trim(); if (t) out.push(t.split('\n').map((l) => `> ${l.trim()}`).join('\n')); continue; }
      if (tag === 'IMG') { flush(); const t = inline(c); if (t) out.push(t); continue; }
      if (tag === 'TABLE') {
        flush();
        const rows = [...c.rows].map((r) => [...r.cells].map((x) => inline(x).replace(/\s+/g, ' ').trim()));
        if (rows.length) out.push(new Table(rows[0], { rows: rows.slice(1) }).serialize());
        continue;
      }
      if (tag && (BLOCK.has(tag) || c.querySelector?.('p, div, ul, ol, table, h1, h2, h3, pre'))) { flush(); walk(c); flush(); continue; }
      line += inline(c);
    }
  };
  walk(doc.body);
  flush();
  return out.length ? out.join('\n\n') : null;
}
