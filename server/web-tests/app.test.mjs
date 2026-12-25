// The web app in a real browser, against a throwaway server filled by seed.mjs:
//   BASE=http://127.0.0.1:8801 PLAYWRIGHT=<folder with node_modules/playwright-core> CHROME=<chrome binary> \
//     node --test server/web-tests/app.test.mjs
// The browser opens it as http://paperloft.test, a plain http address like the one on a private network:
// there the clipboard, crypto.randomUUID and other "secure context" features are missing.
import { describe, test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { BASE, PLAYWRIGHT, CHROME } = process.env;
const { chromium } = createRequire(`${PLAYWRIGHT}/`)('playwright-core');
const SITE = BASE.replace(/\/\/[^:/]+/, '//paperloft.test');
const MOD = process.platform === 'darwin' ? 'Meta' : 'Control';
let browser;
before(async () => { browser = await chromium.launch({ executablePath: CHROME, args: ['--host-resolver-rules=MAP paperloft.test 127.0.0.1'] }); });
after(() => browser.close());

async function visit(t, { user = 'demo', pass = 'demo-password-1', state, ...options } = {}) {
  const context = await browser.newContext({ viewport: { width: 1300, height: 900 }, storageState: state, ...options });
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.stack));
  t.after(async () => { await context.close(); assert.deepEqual(errors, []); });
  page.setDefaultTimeout(8000);
  if (user) {
    await page.goto(`${SITE}/app/?debug`);
    await page.fill('input[autocomplete=username]', user);
    await page.fill('input[autocomplete=current-password]', pass);
    await page.click('button[type=submit]');
    await page.waitForFunction(() => window.paperloft?.sync.state === 'synced');
  }
  return page;
}
const newPage = async (p, title) => { await p.keyboard.press('Alt+n'); await p.waitForSelector('.title:focus'); if (title) { await p.keyboard.type(title); await p.keyboard.press('Enter'); } return p.evaluate(() => paperloft.view.page); };
const content = (p) => p.evaluate(() => { paperloft.view.flush(); return paperloft.store.page(paperloft.view.page).content; });
const synced = (p) => p.evaluate(async () => { paperloft.view.flush(); await paperloft.sync.run(); return paperloft.sync.state; });
const put = (p, md) => p.evaluate((m) => { const e = paperloft.view.pageView.editor; e.replaceBlocks(0, e.blocks.length, m); }, md);
const remote = (p, id) => p.evaluate(async (i) => (await (await fetch(`/api/v1/pages/${i}`)).json()).page, id);
const press = async (p, ...ks) => { for (const k of ks) await p.keyboard.press(k); };

describe('web app', { concurrency: 4 }, () => {
  test('writing: shortcuts, lists, bold, slash menu, and it reaches the server', async (t) => {
    const p = await visit(t);
    const id = await newPage(p, 'Typing test');
    await p.keyboard.type('# Plan');
    await press(p, 'Enter');
    await p.keyboard.type('Some **bold** and `code` text');
    await press(p, 'Enter');
    await p.keyboard.type('- one');
    await press(p, 'Enter', 'Tab');
    await p.keyboard.type('nested');
    await press(p, 'Enter', 'Enter');
    await p.keyboard.type('two');
    await press(p, 'Enter', 'Enter');
    await p.keyboard.type('/todo');
    await p.waitForSelector('.slash .mi');
    await press(p, 'Enter');
    await p.keyboard.type('call home');
    await press(p, `${MOD}+Enter`, 'Enter', 'Enter');
    await p.keyboard.type('1. first');
    await press(p, 'Enter');
    await p.keyboard.type('second');
    await press(p, 'Enter', 'Enter');
    await p.keyboard.type('> said');
    assert.equal(await content(p), '# Plan\n\nSome **bold** and `code` text\n\n- one\n  - nested\n- two\n- [x] call home\n1. first\n2. second\n\n> said\n');
    assert.equal(await synced(p), 'synced');
    const r = await remote(p, id);
    assert.equal(r.title, 'Typing test');
    assert.equal(r.content, await content(p));
  });

  test('markers hide and show, and editing next to them is exact', async (t) => {
    const p = await visit(t);
    await newPage(p, 'Markers');
    await put(p, 'say **hello** now\n');
    const shown = () => p.evaluate(() => [...document.querySelectorAll('.blocks .mk.on')].length);
    await p.click('.blocks .b >> nth=0', { position: { x: 5, y: 15 } });
    await press(p, 'Home');
    assert.equal(await shown(), 0);
    for (let i = 0; i < 4; i += 1) await press(p, 'ArrowRight');
    assert.equal(await shown(), 2);
    await press(p, 'End');
    await p.keyboard.type('!');
    for (let i = 0; i < 5; i += 1) await press(p, 'ArrowLeft'); // right after the closing **
    await press(p, 'Backspace');
    assert.equal(await content(p), 'say **hello* now!\n');
    await press(p, `${MOD}+z`);
    assert.equal(await content(p), 'say **hello** now!\n');
    await press(p, 'End', 'Shift+Home');
    await p.keyboard.type('gone');
    assert.equal(await content(p), 'gone\n');
  });

  test('formatting a selection, links, undo and redo', async (t) => {
    const p = await visit(t);
    await newPage(p, 'Format');
    await p.keyboard.type('alpha beta');
    await press(p, 'Alt+Shift+ArrowLeft', `${MOD}+b`);
    assert.equal(await content(p), 'alpha **beta**\n');
    await press(p, `Shift+${MOD}+h`);
    assert.equal(await content(p), 'alpha **==beta==**\n');
    await press(p, `${MOD}+z`, `${MOD}+z`);
    assert.equal(await content(p), 'alpha beta\n');
    await press(p, `Shift+${MOD}+z`);
    assert.equal(await content(p), 'alpha **beta**\n');
    await press(p, `${MOD}+z`, 'End', 'Alt+Shift+ArrowLeft', `${MOD}+k`);
    await p.fill('.link-form input', 'example.com');
    await press(p, 'Enter');
    assert.equal(await content(p), 'alpha [beta](https://example.com)\n');
    await p.keyboard.type(' end');
    assert.equal(await content(p), 'alpha [beta](https://example.com) end\n');
    await p.dblclick('.blocks .t >> text=alpha', { position: { x: 15, y: 14 } });
    await p.waitForSelector('.format:not([hidden])');
    await p.click('.format [data-on=color]');
    await p.click('.menu .mi:has-text("Red") >> nth=0');
    assert.match(await content(p), /^\[alpha\]\{\.red\}/);
  });

  test('whole blocks: select, move, duplicate, delete, copy and paste', async (t) => {
    const p = await visit(t);
    await newPage(p, 'Blocks');
    await put(p, 'one\n\ntwo\n\nthree\n');
    await p.click('.blocks .t >> text=two');
    await press(p, `Shift+${MOD}+ArrowUp`);
    assert.equal(await content(p), 'two\n\none\n\nthree\n');
    await press(p, 'Escape', 'Shift+ArrowDown', 'Backspace');
    assert.equal(await content(p), 'three\n');
    await press(p, `${MOD}+z`);
    assert.equal(await content(p), 'two\n\none\n\nthree\n');
    const a = await p.locator('.blocks .t >> text=two').boundingBox();
    const b = await p.locator('.blocks .t >> text=three').boundingBox();
    await p.mouse.move(a.x + 5, a.y + 10); await p.mouse.down(); await p.mouse.move(b.x + 20, b.y + 10, { steps: 6 }); await p.mouse.up();
    assert.equal(await p.locator('.b.sel').count(), 3);
    await p.mouse.move(a.x + 5, a.y + 12);
    await p.click('.gutter .grip');
    await p.click('.menu .mi:has-text("Duplicate")');
    assert.equal(await content(p), 'two\n\none\n\nthree\n\ntwo\n\none\n\nthree\n');
    // Drag the first block to the end.
    await press(p, 'Escape');
    await p.click('.title');
    await p.mouse.move(a.x + 5, a.y + 12);
    const g = await p.locator('.gutter .grip').boundingBox();
    const last = await p.locator('.blocks .b').nth(5).boundingBox();
    await p.mouse.move(g.x + 8, g.y + 8); await p.mouse.down(); await p.mouse.move(last.x + 40, last.y + last.height - 3, { steps: 8 }); await p.mouse.up();
    assert.equal(await content(p), 'one\n\nthree\n\ntwo\n\none\n\nthree\n\ntwo\n');
  });

  test('pasting: Markdown, a web page, a link on a selection', async (t) => {
    const p = await visit(t);
    await newPage(p, 'Paste');
    const paste = (data) => p.evaluate((d) => { const c = new DataTransfer(); for (const [k, v] of Object.entries(d)) c.setData(k, v); document.activeElement.dispatchEvent(new ClipboardEvent('paste', { clipboardData: c, bubbles: true, cancelable: true })); }, data);
    await paste({ 'text/plain': '# Head\n\n- a\n- b' });
    assert.equal(await content(p), '# Head\n\n- a\n- b\n');
    await press(p, 'Enter', 'Enter');
    await paste({ 'text/plain': 'Title Hi you x y', 'text/html': '<h2>Title</h2><p>Hi <b>you</b> <script>bad()</script></p><ul><li>x<ul><li>y</li></ul></li></ul><table><tr><th>A</th></tr><tr><td>1</td></tr></table>' });
    assert.equal(await content(p), '# Head\n\n- a\n- b\n\n## Title\n\nHi **you**\n\n- x\n  - y\n\n| A   |\n| --- |\n| 1   |\n');
    await p.click('.blocks .t >> text=Title');
    await press(p, `${MOD}+a`);
    await paste({ 'text/plain': 'https://example.com/a' });
    assert.match(await content(p), /## \[Title\]\(https:\/\/example.com\/a\)/);
  });

  test('tables: type, move, checkboxes, rows, columns, undo', async (t) => {
    const p = await visit(t);
    await newPage(p, 'Table');
    await put(p, '| Name | Done |\n| --- | --- |\n| Ann | [ ] |\n');
    const cell = (r, c) => p.locator(`.blocks [data-r="${r}"][data-c="${c}"] .cell`);
    await cell(0, 0).click();
    await press(p, 'End');
    await p.keyboard.type('ie');
    await press(p, 'Tab', 'Tab');
    await p.keyboard.type('Bob');
    assert.equal(await content(p), '| Name  | Done |\n| ----- | ---- |\n| Annie | [ ]  |\n| Bob   |      |\n');
    await p.locator('.blocks .box').click();
    assert.match(await content(p), /\| Annie \| \[x\]  \|/);
    await p.locator('.blocks th').nth(1).hover();
    await p.locator('.blocks .col-menu').nth(1).click();
    await p.click('.menu .mi:has-text("Make checkbox column")');
    assert.match(await content(p), /\| Bob   \| \[ \]  \|/);
    await p.locator('.blocks th').nth(0).hover();
    await p.locator('.blocks .col-menu').nth(0).click();
    await p.click('.menu .mi:has-text("Move right")');
    assert.match(await content(p), /^\| Done \| Name {2}\|/);
    await press(p, `${MOD}+z`);
    assert.match(await content(p), /^\| Name {2}\| Done \|/);
    const size = await p.locator('.blocks .col-size').first().boundingBox();
    await p.mouse.move(size.x + 4, size.y + 8); await p.mouse.down(); await p.mouse.move(size.x + 104, size.y + 8, { steps: 4 }); await p.mouse.up();
    assert.match(await content(p), /<!-- widths: \d+ - -->/);
    const a = await cell(0, 0).boundingBox();
    const b = await cell(1, 1).boundingBox();
    await p.mouse.move(a.x + 6, a.y + 8); await p.mouse.down(); await p.mouse.move(b.x + 30, b.y + 8, { steps: 5 }); await p.mouse.up();
    assert.equal(await p.locator('.picked').count(), 4);
    await press(p, 'Delete');
    assert.doesNotMatch(await content(p), /Annie/);
    await press(p, `${MOD}+z`);
    assert.match(await content(p), /Annie/);
  });

  test('opening a page never changes it, and a long table opens fast', async (t) => {
    const p = await visit(t);
    await p.evaluate(() => paperloft.home());
    const took = await p.evaluate(async () => { const id = paperloft.store.tree.recent(Infinity).find((x) => x.title === 'Reading list').id; const s = performance.now(); paperloft.open(id); document.body.offsetHeight; return performance.now() - s; });
    assert.ok(took < 400, `${took} ms`);
    assert.equal(await p.locator('.blocks tbody tr').count(), 100);
    assert.equal(await p.evaluate(() => { paperloft.view.flush(); return paperloft.store.page(paperloft.view.page).dirty; }), false);
  });

  test('the index: workspaces, sub-pages, drag, favorites, Trash and undo', async (t) => {
    const p = await visit(t);
    const kiln = `Kiln ${Date.now() % 1e6}`;
    await p.click('[aria-label="New workspace"]');
    await p.keyboard.type(kiln);
    await press(p, 'Enter');
    await p.waitForSelector(`.space:has-text("${kiln}")`);
    await p.hover(`.space:has-text("${kiln}")`);
    await p.click(`.space:has-text("${kiln}") [aria-label^="New page"]`);
    await p.waitForSelector('.title:focus');
    await p.keyboard.type('Glazes');
    const glazes = await p.evaluate(() => paperloft.view.page);
    await p.click('.sub.add');
    await p.waitForSelector('.title:focus');
    await p.keyboard.type('Celadon');
    const celadon = await p.evaluate(() => paperloft.view.page);
    assert.deepEqual(await p.evaluate((id) => [paperloft.store.page(id).parent_id, paperloft.store.tree.spaces.get(paperloft.store.tree.spaceOf(id)).name], celadon), [glazes, kiln]);
    await p.dragAndDrop(`.item[data-page="${celadon}"]`, '.sec[data-space=""]');
    assert.deepEqual(await p.evaluate((id) => [paperloft.store.page(id).parent_id, paperloft.store.tree.spaceOf(id)], celadon), [null, null]);
    await press(p, `${MOD}+z`);
    assert.equal(await p.evaluate((id) => paperloft.store.page(id).parent_id, celadon), glazes);
    await p.click('.item:has-text("Glazes") a');
    await p.click('.pagebar [aria-label="Add to Favorites"]');
    await p.waitForSelector(`.item[data-fav][data-page="${glazes}"]`);
    await p.click('.pagebar [aria-label="Page options"]');
    await p.click('.menu .mi:has-text("Move to Trash")');
    assert.equal(await p.evaluate((id) => paperloft.store.tree.isLive(id), celadon), false);
    await p.click('.toast button');
    assert.equal(await p.evaluate((id) => paperloft.store.tree.isLive(id), celadon), true);
    await p.click(`.space:has-text("${kiln}") .space-name`);
    assert.equal(await p.locator(`.space:has-text("${kiln}") .count`).textContent(), '2');
    await p.hover(`.space:has-text("${kiln}")`);
    await p.click(`.space:has-text("${kiln}") [aria-label^="Options"]`);
    await p.click('.menu .mi:has-text("Delete workspace")');
    await p.click('dialog .btn.danger');
    await p.waitForSelector('.toast:has-text("Its pages are in Personal")');
    assert.equal(await p.evaluate((id) => paperloft.store.tree.spaceOf(id), glazes), null);
    assert.equal(await synced(p), 'synced');
    assert.equal((await remote(p, celadon)).parent_id, glazes);
    await p.evaluate((id) => paperloft.trash(id), glazes);
    await p.goto(`${SITE}/app/?debug#/trash`);
    await p.click('li:has-text("Glazes") .btn.danger');
    await p.click('dialog .btn.danger');
    await p.waitForFunction((id) => !paperloft.store.pages.get(id) || paperloft.store.pages.get(id).purged, glazes);
    assert.equal(await synced(p), 'synced');
    assert.equal((await p.evaluate(async (id) => (await fetch(`/api/v1/pages/${id}`)).json(), glazes)).page?.purged ?? true, true);
  });

  test('two browsers: live text arrives, both edits merge, clashes keep both', async (t) => {
    const [a, b] = await Promise.all([visit(t), visit(t)]);
    const id = await newPage(a, 'Shared');
    await put(a, 'first\n\nmiddle\n\nlast\n');
    await synced(a);
    await synced(b);
    await b.evaluate((i) => paperloft.open(i), id);
    await a.click('.blocks .t >> text=first'); await press(a, 'End'); await a.keyboard.type(' A');
    await b.click('.blocks .t >> text=last'); await press(b, 'End'); await b.keyboard.type(' B');
    await synced(a); await synced(b); await synced(a);
    assert.equal(await content(a), 'first A\n\nmiddle\n\nlast B\n');
    assert.equal(await content(b), 'first A\n\nmiddle\n\nlast B\n');
    // The caret in b stayed where it was typing.
    await b.keyboard.type('!');
    assert.equal(await content(b), 'first A\n\nmiddle\n\nlast B!\n');
    await synced(b); await synced(a);
    await a.click('.blocks .t >> text=middle'); await press(a, 'End'); await a.keyboard.type(' from a');
    await b.click('.blocks .t >> text=middle'); await press(b, 'End'); await b.keyboard.type(' from b');
    await synced(a); await synced(b);
    const all = await b.evaluate((i) => paperloft.store.tree.recent(Infinity).filter((x) => x.title.startsWith('Shared')).map((x) => x.content).join('|'), id);
    assert.match(all, /from a/);
    assert.match(all, /from b/);
  });

  test('offline: writing goes on, survives a closed tab, and syncs later', async (t) => {
    const p = await visit(t);
    await newPage(p, 'Offline');
    await synced(p);
    await p.context().route('**/api/**', (r) => r.abort());
    await p.click('.tail');
    await p.keyboard.type('written on a train');
    assert.equal(await synced(p), 'offline');
    await p.waitForSelector('.status[data-state=offline]');
    await p.waitForTimeout(500);
    await p.context().unroute('**/api/**');
    await p.reload();
    await p.waitForFunction(() => window.paperloft?.sync.state === 'synced' && !paperloft.store.pending);
    assert.equal((await remote(p, await p.evaluate(() => paperloft.view.page))).content, 'written on a train\n');
  });

  test('search, page links, outline and history', async (t) => {
    const p = await visit(t);
    await press(p, `${MOD}+k`);
    await p.keyboard.type('poster');
    await p.waitForSelector('.result:has-text("Poster ideas")');
    await press(p, 'Enter');
    await p.waitForSelector('.title:has-text("Poster ideas")');
    await newPage(p, 'Linker');
    await p.keyboard.type('see [[');
    await p.fill('dialog input', 'soup');
    await press(p, 'Enter');
    await p.waitForSelector('.blocks .ln.pg');
    assert.match(await content(p), /^see \[Soup.*\]\(page:\/\/[0-9a-f-]{36}\)\n$/);
    await p.click('.blocks .ln.pg');
    await p.waitForSelector('.title:has-text("Soup")');
    await p.goBack();
    await p.waitForSelector('.title:has-text("Linker")');
    await put(p, '# Alpha\n\ntext\n\n## Beta\n');
    await press(p, `${MOD}+.`);
    await p.click('.tabs button:has-text("Outline")');
    assert.deepEqual(await p.locator('.outline button').allTextContents(), ['Alpha', 'Beta']);
    await synced(p);
    await put(p, 'replaced\n');
    await synced(p);
    await p.click('.pagebar [aria-label="Page options"]');
    await p.click('.menu .mi:has-text("Page history")');
    await p.click('.revs button >> nth=1');
    await p.click('dialog .btn:has-text("Restore this version")');
    assert.equal(await content(p), '# Alpha\n\ntext\n\n## Beta\n');
  });

  test('pictures, covers and PDFs', async (t) => {
    const p = await visit(t);
    await newPage(p, 'Media');
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAoAAAAKCAYAAACNMs+9AAAAFUlEQVR42mNk+M9Qz0AEYBxVSF+FABJADveWkH6oAAAAAElFTkSuQmCC', 'base64');
    const pdf = Buffer.from('%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF');
    const pick = async (go, file) => { const [c] = await Promise.all([p.waitForEvent('filechooser'), go()]); await c.setFiles(file); };
    await p.keyboard.type('/picture');
    await pick(() => press(p, 'Enter'), { name: 'dot.png', mimeType: 'image/png', buffer: png });
    await p.waitForFunction(() => document.querySelector('.b-image img')?.naturalWidth === 10);
    await p.click('.tail');
    await p.keyboard.type('/pdf');
    await pick(() => press(p, 'Enter'), { name: 'plan.pdf', mimeType: 'application/pdf', buffer: pdf });
    await p.waitForSelector('.b-pdf .name:has-text("plan.pdf")');
    assert.match(await content(p), /^!\[dot\]\(nsfile:\/\/[0-9a-f-]{36}\)\n\n\[📄 plan\.pdf\]\(nsfile:\/\/[0-9a-f-]{36}\)\n$/);
    await p.hover('.head');
    await p.click('.chips button:has-text("Add cover")');
    assert.match(await p.evaluate(() => paperloft.store.page(paperloft.view.page).cover), /^preset:/);
    await p.hover('.cover');
    await p.click('.cover-tools button');
    await p.click('[aria-label="Saturn cover"]');
    await p.waitForFunction(() => document.querySelector('.cover img')?.naturalWidth === 2400);
    await p.click('.chips button:has-text("Add icon")');
    await p.fill('.emoji input', 'rocket');
    await p.waitForSelector('.emojis button[title*=rocket]');
    await press(p, 'Enter');
    assert.equal(await p.evaluate(() => paperloft.store.page(paperloft.view.page).icon), '🚀');
    // Without the cookie the file is private.
    const src = await p.locator('.b-image img').getAttribute('src');
    assert.equal((await fetch(BASE + src)).status, 401);
  });

  test('nothing in a note can run as code', async (t) => {
    const p = await visit(t);
    await newPage(p, 'Hostile');
    await put(p, '<img src=x onerror=window.bad=1> <script>window.bad=1</script>\n\n[x](javascript:window.bad=1)\n\n![x](javascript:window.bad=1)\n\n| <b onclick=x>a</b> |\n| --- |\n| <img src=x onerror=window.bad=1> |\n');
    await p.click('.blocks .ln');
    await press(p, `${MOD}+Enter`);
    assert.equal(await p.locator('.blocks script, .blocks img, .blocks b').count(), 0);
    assert.equal(await p.evaluate(() => window.bad), undefined);
  });

  test('accounts: invite, separate notes, reset link, devices, signing out', async (t) => {
    const owner = await visit(t);
    const name = `sam${Date.now() % 1e6}`;
    const invite = await owner.evaluate(async () => { location.hash = '#/settings/people'; return null; });
    assert.equal(invite, null);
    await owner.fill('[aria-label="Who is it for"]', 'Sam');
    await owner.click('.btn:has-text("Make a link")');
    const link = await owner.locator('dialog input').inputValue();
    await owner.click('dialog .btn:has-text("Done")');
    const sam = await visit(t, { user: null });
    await sam.goto(link.replace('/app/', '/app/?debug'));
    await sam.fill('input[autocomplete=username]', name);
    await sam.fill('input[autocomplete=new-password]', 'short');
    await sam.click('button[type=submit]');
    assert.equal(await sam.locator('.door h1').textContent(), 'Make your account');
    await sam.fill('input[autocomplete=new-password]', 'sams-password');
    await sam.click('button[type=submit]');
    await sam.waitForFunction(() => window.paperloft?.sync.state === 'synced');
    assert.equal(await sam.evaluate(() => paperloft.store.pages.size), 0);
    assert.equal(await sam.locator('.nothing h1').textContent(), 'Welcome');
    await newPage(sam, 'Private to Sam');
    await synced(sam);
    await synced(owner);
    assert.equal(await owner.evaluate(() => [...paperloft.store.pages.values()].some((x) => x.title === 'Private to Sam')), false);

    await owner.reload();
    await owner.click(`li:has-text("${name}") .btn:has-text("Reset password")`);
    const reset = await owner.locator('dialog input').inputValue();
    const again = await visit(t, { user: null });
    await again.goto(reset.replace('/app/', '/app/?debug'));
    await again.fill('input[autocomplete=new-password]', 'sams-second-password');
    await again.click('button[type=submit]');
    await again.waitForFunction(() => window.paperloft?.store.pages.size === 1);
    // The old browser is out, but keeps what it had until Sam signs in again there.
    await sam.evaluate(() => paperloft.sync.run());
    await sam.waitForSelector('dialog:has-text("Sign in again")');
    await sam.fill('dialog input[type=password]', 'sams-second-password');
    await sam.click('dialog .btn.primary');
    await sam.waitForFunction(() => paperloft.sync.state === 'synced');
    await again.evaluate(() => paperloft.go('#/settings/devices'));
    await again.waitForSelector('li:has-text("This browser")');
    assert.equal(await again.locator('.rows li').count(), 2);
    await again.click('.avatar');
    await again.click('.menu .mi:has-text("Sign out")');
    await again.waitForSelector('.door h1');
    assert.deepEqual(await again.evaluate(async () => (await indexedDB.databases()).map((d) => d.name)), []);
    assert.equal(await again.evaluate(async () => (await fetch('/api/v1/web/me')).status), 401);
  });

  test('settings: password, AI key that works, taste, look', async (t) => {
    const p = await visit(t);
    await p.evaluate(() => paperloft.go('#/settings/account'));
    const [old, fresh] = [p.locator('input[autocomplete=current-password]'), p.locator('input[autocomplete=new-password]')];
    await old.fill('wrong-password');
    await fresh.fill('another-password-1');
    await p.click('.btn:has-text("Change password")');
    await p.waitForSelector('.form-error:has-text("not right")');
    await p.evaluate(() => paperloft.go('#/settings/ai'));
    await p.fill('[aria-label="Key name"]', 'Test agent');
    await p.click('.btn:has-text("Make a key")');
    const key = await p.locator('dialog .snippet pre').first().textContent();
    assert.match(key, /^nsk_/);
    assert.equal((await fetch(`${BASE}/api/v1/me`, { headers: { Authorization: `Bearer ${key}` } })).status, 200);
    await p.click('dialog .btn:has-text("Done")');
    await p.click('li:has-text("Test agent") .btn:has-text("Revoke") >> nth=0');
    await p.click('dialog .btn.danger');
    await p.waitForFunction(() => !document.querySelector('dialog[open]'));
    await p.waitForTimeout(300);
    assert.equal((await fetch(`${BASE}/api/v1/me`, { headers: { Authorization: `Bearer ${key}` } })).status, 401);
    await p.evaluate(() => paperloft.go('#/settings/taste'));
    await p.fill('.taste', 'Short bullets.');
    await p.click('.set-body .btn:has-text("Save")');
    await p.waitForSelector('.toast:has-text("Taste saved")');
    await p.evaluate(() => paperloft.go('#/settings/browser'));
    await p.click('.seg button:has-text("Dark")');
    assert.equal(await p.evaluate(() => getComputedStyle(document.body).backgroundColor), 'rgb(27, 27, 28)');
  });
});
