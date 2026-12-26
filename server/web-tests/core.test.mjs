// node --test server/web-tests/core.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';

const core = new URL('../app/web/app/js/core/', import.meta.url);
const { parse, serialize, numberLabels, block } = await import(new URL('markdown.js', core));
const { Table, parseCheckbox, checkboxText, gridFromText } = await import(new URL('table.js', core));
const inline = await import(new URL('inline.js', core));
const ops = await import(new URL('blockops.js', core));
const { parseCover, coverText, suggestedCover } = await import(new URL('cover.js', core));
const { Tree, orderBetween } = await import(new URL('tree.js', core));
const { uuid } = await import(new URL('util.js', core));

const round = (md) => serialize(parse(md));
const dir = new URL('../../docs/fixtures/markdown/', import.meta.url);
for (const f of readdirSync(dir).filter((n) => /^\d/.test(n))) {
  test(`fixture ${f} round-trips byte for byte`, () => {
    const md = readFileSync(new URL(f, dir), 'utf8');
    assert.equal(round(md), md);
  });
}

test('uuid is v4', () => assert.match(uuid(), /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/));

test('lists: ten items widen the offset, blank lines restart numbers', () => {
  const ten = `${Array.from({ length: 10 }, (_, i) => `${i + 1}. n${i}`).join('\n')}\n    - under ten\n`;
  assert.equal(round(ten), ten);
  assert.equal(round('1. a\n\n1. b\n'), '1. a\n\n1. b\n');
  assert.deepEqual(numberLabels(parse('1. a\n2. b\n   1. c\n3. d\n')), [1, 2, 1, 3]);
  assert.equal(round('3. a\n7. b\n'), '1. a\n2. b\n');
  assert.equal(round('- a\n  more of a\n- b\n'), '- a\n  more of a\n- b\n');
});

test('code with fences inside gets a longer fence', () => {
  const md = '````\n```js\nx\n```\n````\n';
  assert.equal(parse(md)[0].text, '```js\nx\n```');
  assert.equal(round(md), md);
  assert.equal(round('```\nnever closed\n'), '```\nnever closed\n```\n');
});

test('images, PDFs and links in text are told apart', () => {
  const id = '4f0c2a8e-8a39-4a8e-9a7e-0f6d1c2b3a4d';
  assert.deepEqual(parse(`![a](nsfile://${id})\n\n[📄 r.pdf](nsfile://${id})\n\nsee [📄 r.pdf](nsfile://${id})\n`).map((b) => b.type), ['image', 'pdf', 'paragraph']);
});

test('table: same canonical text as the Mac, Android and server suites', () => {
  const t = Table.parse('| # | Name | Total |\n|---|:---|---:|\n| 1 | **Watchkeep** | 18 |\n| 2 | a \\| b | 17 |');
  assert.deepEqual(t.align, ['none', 'left', 'right']);
  assert.deepEqual(t.rows, [['1', '**Watchkeep**', '18'], ['2', 'a | b', '17']]);
  const u = new Table(['Name', 'Score'], { align: ['none', 'right'], rows: [['Voxdrop', '18'], ['a|b', '7']] });
  assert.equal(u.serialize(), '| Name    | Score |\n| ------- | ----: |\n| Voxdrop | 18    |\n| a\\|b    | 7     |');
  assert.deepEqual(Table.parse(u.serialize()), u);
  assert.equal(Table.parse('| just | pipes |\n| more | pipes |'), null);
  assert.deepEqual(Table.parse('| cmd |\n| --- |\n| `a | b` |').rows, [['`a | b`']]);
  assert.equal(Table.parse('| a | b |\n| --- | --- |\n| 1 | 2 | 3 |').columns, 3);
  assert.equal(round('|a|b|\n|-|-|\n|1|2|\n'), '|a|b|\n|-|-|\n|1|2|\n');
});

test('table: checkbox cells', () => {
  assert.deepEqual(parseCheckbox('[X]   **done** '), { checked: true, label: '**done** ' });
  for (const no of ['[x](https://x.example)', '[ ]x', '[y] no', 'Called [ ]']) assert.equal(parseCheckbox(no), null);
  assert.equal(checkboxText(true, ''), '[x]');
  const t = Table.parse('| PG | Called |\n| --- | --- |\n| Rohan | [ ] |\n| Eshwar | [X] asked rate |\n| [ ] Head | x |');
  t.toggleCheckbox(0, 1); t.toggleCheckbox(1, 1); t.toggleCheckbox(0, 0);
  t.setHasCheckbox(0, 0, true); t.setHasCheckbox(2, 0, false); t.setHasCheckbox(-1, 0, true);
  assert.equal(t.serialize(), '| PG        | Called         |\n| --------- | -------------- |\n| [ ] Rohan | [x]            |\n| Eshwar    | [ ] asked rate |\n| Head      | x              |');
});

test('table: column widths belong to the table and move with their column', () => {
  const md = '| a   | b   | c   |\n| --- | --- | --- |\n| 1   | 2   | 3   |\n<!-- widths: 120 - 340 -->\n';
  assert.equal(parse(md).length, 1);
  assert.equal(round(md), md);
  const t = Table.parse(md);
  assert.deepEqual(t.widths, [120, null, 340]);
  t.moveColumn(0, 2);
  assert.deepEqual([t.header, t.widths], [['b', 'c', 'a'], [null, 340, 120]]);
  t.setWidth(0, 5);
  assert.equal(t.widths[0], 40);
});

test('table: lone backticks cannot swallow the next cell', () => {
  const t = new Table(['a', 'b'], { rows: [['one ` tick', 'x']] });
  assert.deepEqual(Table.parse(t.serialize()).rows[0].length, 2);
  assert.deepEqual(gridFromText('a\tb\nc\td\n'), [['a', 'b'], ['c', 'd']]);
  assert.equal(gridFromText('plain text'), null);
});

test('inline spans', () => {
  const kinds = (s) => inline.spans(s).map((x) => x.kind).join(' ');
  assert.equal(kinds('**b** *i* ~~s~~ `c` [t](https://a.b)'), 'bold italic strike code link');
  assert.equal(kinds('***x***'), 'italic bold');
  assert.equal(kinds('2 * 3 * 4, a ** b, \\*no\\*'), '');
  assert.equal(kinds('`**not bold**`'), 'code');
  assert.equal(kinds('==mark== and [r]{.red .bg-yellow} [x]{.nope}'), 'color color');
  assert.equal(kinds('a == b == c'), '');
  assert.equal(inline.plainText('**b** and [link](page://x)'), 'b and link');
  assert.equal(inline.pageIdFromUrl('page://ABC/'), 'abc');
});

test('formatting a selection wraps and unwraps', () => {
  const b = inline.toggleStyle('say hello now', [4, 10], 'bold');
  assert.deepEqual(b, { text: 'say **hello** now', sel: [6, 11] });
  assert.equal(inline.toggleStyle(b.text, b.sel, 'bold').text, 'say hello now');
  const c = inline.setColor('one two', [4, 7], 'red', false);
  assert.equal(c.text, 'one [two]{.red}');
  assert.equal(inline.setColor(c.text, c.sel, 'yellow', true).text, 'one [two]{.red .bg-yellow}');
  assert.equal(inline.setColor(c.text, c.sel, null, false).text, 'one two');
  assert.equal(inline.toggleHighlight('one two', [4, 7]).text, 'one ==two==');
  assert.equal(inline.setLink('see here', [4, 8], 'https://a.b').text, 'see [here](https://a.b)');
  assert.equal(inline.setLink('see [here](https://a.b)', [6, 6], '').text, 'see here');
  assert.deepEqual(inline.splitText('a **bold text** z', 8), ['a **bold**', ' **text** z']);
});

test('enter, backspace and shortcuts', () => {
  let bl = parse('- one two\n');
  assert.deepEqual(ops.returnKey(bl, 0, [3, 3]), { index: 1, offset: 0 });
  assert.equal(serialize(bl), '- one\n-  two\n');
  bl = [block('todo', '', { checked: false })];
  ops.returnKey(bl, 0, [0, 0]);
  assert.equal(bl[0].type, 'paragraph');
  assert.equal('checked' in bl[0], false);

  bl = [block('paragraph', '## Title')];
  assert.equal(ops.applyShortcut(bl, 0, 3).index, 0);
  assert.deepEqual([bl[0].type, bl[0].level, bl[0].text], ['heading', 2, 'Title']);
  ops.backspaceAtStart(bl, 0);
  assert.equal(bl[0].type, 'paragraph');
  bl = [block('paragraph', '---')];
  ops.applyShortcut(bl, 0, 3);
  assert.deepEqual(bl.map((b) => [b.type, b.text]), [['divider', ''], ['paragraph', '']]);

  bl = parse('one\n\ntwo\n');
  assert.deepEqual(ops.backspaceAtStart(bl, 1), { index: 0, offset: 3 });
  assert.equal(serialize(bl), 'onetwo\n');
  bl = parse('- a\n- b\n  - c\n- d\n');
  assert.equal(ops.indent(bl, 1), true);
  assert.equal(serialize(bl), '- a\n  - b\n    - c\n- d\n');
  assert.equal(ops.indent(bl, 0), false);
  assert.equal(ops.move(bl, 1, ops.subtreeEnd(bl, 1), 4), 2);
  assert.equal(ops.convert([block('paragraph', 'Scores')], 0, 'table').index, 0);
});

test('covers', () => {
  assert.equal(parseCover('https://a.b/c.jpg#y=20').y, 20);
  assert.equal(parseCover('javascript:alert(1)'), null);
  assert.equal(coverText('https://a.b/c.jpg', 50), 'https://a.b/c.jpg');
  const picks = new Set(Array.from({ length: 300 }, () => suggestedCover()));
  assert.deepEqual([...picks].sort(), ['arches', 'blocks', 'facets', 'overprint', 'ribbons', 'tiles'].map((n) => `preset:${n}`));
});

test('tree: order, workspaces, trash and lost parents', () => {
  const p = (id, o = {}) => ({ id, parent_id: null, workspace_id: null, title: id, sort_order: 0, created_at: id, updated_at: id, deleted_at: null, purged: false, is_favorite: false, ...o });
  const t = new Tree([p('b', { sort_order: 2 }), p('a', { sort_order: 1, workspace_id: 'w' }), p('c', { parent_id: 'a' }), p('d', { parent_id: 'gone' }), p('t', { deleted_at: 'x' }), p('u', { parent_id: 't' })], [{ id: 'w', name: 'W', sort_order: 1, created_at: '', purged: false }]);
  assert.deepEqual(t.roots('w').map((x) => x.id), ['a']);
  assert.deepEqual(t.roots(null).map((x) => x.id), ['d', 'b']);
  assert.equal(t.spaceOf('c'), 'w');
  assert.equal(t.isLive('u'), false);
  assert.deepEqual(t.trash().map((x) => x.id), ['t']);
  assert.equal(t.count('w'), 2);
  assert.equal(orderBetween({ sort_order: 1 }, { sort_order: 2 }), 1.5);
});

test('tree: collections are apart from workspaces and found by their app', () => {
  const w = (id, o = {}) => ({ id, name: id, sort_order: 1, created_at: '', purged: false, ...o });
  const page = (id, ws) => ({ id, parent_id: null, workspace_id: ws, title: id, sort_order: 0, created_at: id, updated_at: id, deleted_at: null, purged: false, is_favorite: false });
  const t = new Tree([page('a', 'app'), page('b', 'own'), page('c', null), page('d', 'gone')], [w('app', { kind: 'app', app_name: 'Hookmill', name: 'Posts' }), w('own', { kind: 'own' }), w('old'), w('gone', { kind: 'app', app_name: 'X', purged: true })]);
  assert.deepEqual(t.workspaces.map((x) => x.id), ['old', 'own']); // `old` was kept from before there were kinds
  assert.deepEqual(t.collections.map((x) => x.id), ['app']);
  assert.equal(t.collectionOf(' HOOKMILL ').id, 'app');
  assert.equal(t.collectionOf('X'), undefined);
  assert.deepEqual([t.spaceOf('a'), t.spaceOf('b'), t.spaceOf('d')], ['app', 'own', null]);
  assert.deepEqual(t.roots(null).map((x) => x.id), ['c', 'd']);
});

test('sync: deleted workspaces are sent after the pages that were moved out of them', async () => {
  globalThis.addEventListener ??= () => {};
  globalThis.removeEventListener ??= () => {};
  globalThis.document ??= { hidden: false, addEventListener() {}, removeEventListener() {} };
  const { Sync } = await import(new URL('../app/web/app/js/sync.js', import.meta.url));
  const store = Object.assign(new EventTarget(), {
    meta: { device: 'd', cursor: 0 },
    dirty: (kind) => (kind === 'pages' ? [{ id: 'page', workspace_id: 'new' }] : [{ id: 'old', purged: true }, { id: 'new', purged: false }]),
    applyPush() {}, applyPull() {},
  });
  const sent = [], real = globalThis.fetch;
  globalThis.fetch = async (url, o) => {
    if (o.method === 'POST') { const b = JSON.parse(o.body); sent.push([...b.changes, ...(b.workspaces ?? [])].map((r) => r.id).join()); }
    return new Response(JSON.stringify({ results: [], workspace_results: [], pages: [], workspaces: [], cursor: 0, has_more: false }));
  };
  const sync = new Sync(store, () => {});
  try { await sync.run(); } finally { sync.stop(); globalThis.fetch = real; }
  assert.equal(sync.state, 'synced');
  assert.deepEqual(sent, ['new', 'page', 'old']);
});
