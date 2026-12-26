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

  // --- collections (0.9.0) -------------------------------------------------------------------

  const spaceId = (p, name) => p.evaluate((n) => [...paperloft.store.tree.spaces.values()].find((w) => w.name === n)?.id, name);
  const token = (p, body) => p.evaluate(async (b) => (await (await fetch('/api/v1/tokens', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Paperloft': '1' }, body: JSON.stringify(b) })).json()), body);
  /** What an agent does: pages through a key, without saying where they go. */
  const write = async (key, titles, more = {}) => {
    const t = new Date().toISOString();
    const changes = titles.map((title, i) => ({ id: crypto.randomUUID(), base_rev: 0, title, content: `About ${title}.\n`, sort_order: (i + 1) * 1024, is_favorite: false, created_at: t, updated_at: t, ...more }));
    const r = await fetch(`${BASE}/api/v1/sync/push`, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` }, body: JSON.stringify({ device_id: crypto.randomUUID(), changes }) });
    assert.equal(r.status, 200);
    return changes.map((c) => c.id);
  };
  const fresh = (word) => `${word} ${Math.random().toString(36).slice(2, 7)}`;

  test('collections: their own section below Personal, only when there is one', async (t) => {
    const p = await visit(t);
    const heads = () => p.locator('.index .sec h2').allTextContents();
    assert.deepEqual(await heads(), ['Favorites', 'Workspaces', 'Personal', 'Collections']);
    const order = await p.evaluate(() => { const y = (s) => document.querySelector(s).getBoundingClientRect().top; const hook = [...document.querySelectorAll('.space')].find((e) => e.textContent.includes('Hookmill')); return [y('[data-spaces]'), y('.sec[data-space=""]'), y('[data-collections]'), hook.getBoundingClientRect().top]; });
    assert.deepEqual(order, [...order].sort((a, b) => a - b));
    // The same look as a workspace: no arrow, no tile, a closed one shows its count.
    await p.click('.space:has-text("Hookmill") .space-name');
    assert.match(await p.locator('.space:has-text("Hookmill") .count').textContent(), /^\d+$/);
    await p.click('.space:has-text("Hookmill") .space-name');
    assert.equal(await p.locator('.space .twist').count(), 0);
    // An account without one doesn't see the section.
    const none = await p.evaluate(() => { const keep = [...paperloft.store.spaces]; for (const [id, w] of keep) if (w.kind === 'app') paperloft.store.spaces.delete(id); paperloft.store.cachedTree = null; paperloft.index.draw(); const n = document.querySelectorAll('[data-collections]').length; for (const [id, w] of keep) paperloft.store.spaces.set(id, w); paperloft.store.cachedTree = null; paperloft.index.draw(); return n; });
    assert.equal(none, 0);
  });

  test('a collection as a page: cards, list, sorting, search, remembered per workspace', async (t) => {
    const p = await visit(t);
    const app = fresh('Bookbot');
    const { token: key } = await token(p, { name: 'Books', app_name: app });
    const [one] = await write(key, ['Zebra', 'apple', 'Mango']);
    await write(key, ['Hidden kernel'], { parent_id: one });
    await synced(p);
    const id = await spaceId(p, app);
    // From the keyboard, from the button and from the menu.
    await p.focus(`.space[data-space="${id}"] .space-name`);
    await press(p, `${MOD}+Enter`);
    await p.waitForSelector(`.space-page .title:has-text("${app}")`);
    assert.match(p.url(), new RegExp(`#/w/${id}$`));
    assert.ok(await p.evaluate(() => { const r = document.querySelector('.space.here').getBoundingClientRect(); const b = document.querySelector('.index-body').getBoundingClientRect(); return r.top >= b.top && r.bottom <= b.bottom; }));
    await p.goBack();
    await p.hover(`.space[data-space="${id}"]`);
    await p.click(`.space[data-space="${id}"] [aria-label="Open ${app} as a page"]`);
    await p.waitForSelector('.space-page');
    assert.match(await p.locator('.about').textContent(), new RegExp(`^4 pages · What ${app} writes lands here$`));
    const cards = () => p.locator('[data-card] :is(b, .name)').allTextContents();
    assert.deepEqual(await cards(), ['Zebra', 'apple', 'Mango']);
    assert.equal(await p.locator('.card-page .cx').first().textContent(), 'About Zebra.');
    await p.click('.space-tools .btn:has-text("My order")');
    await p.click('.menu .mi:has-text("Title")');
    assert.deepEqual(await cards(), ['apple', 'Mango', 'Zebra']);
    await p.click('[data-mode=list]');
    await p.waitForFunction((a) => [...document.querySelectorAll('.maker')].every((m) => m.textContent === a), app);
    assert.deepEqual(await cards(), ['apple', 'Mango', 'Zebra']);
    // Search looks into sub-pages and says where they are.
    await p.fill('.find input', 'kernel');
    assert.deepEqual(await cards(), ['Hidden kernel']);
    assert.equal(await p.locator('.list-row small').textContent(), 'Zebra');
    await p.fill('.find input', 'nothing like this');
    await p.waitForSelector('.none-here:has-text("nothing like this")');
    await press(p, 'Escape');
    assert.equal((await cards()).length, 3);
    // Another workspace still shows cards; this one keeps the list after a reload.
    await p.evaluate((i) => paperloft.openSpace(i), await spaceId(p, 'Garden'));
    await p.waitForSelector('.space-page .cards');
    await p.goto(`${SITE}/app/?debug#/w/${id}`);
    await p.reload();
    await p.waitForSelector('.space-page .list-row');
    assert.deepEqual(await cards(), ['apple', 'Mango', 'Zebra']);
    // New page lands in it, and a rename, icon, color and cover reach the server without losing the app.
    await p.click('.space-tools .primary');
    await p.waitForSelector('.title:focus');
    assert.equal(await p.evaluate(() => paperloft.store.tree.spaceOf(paperloft.view.page)), id);
    await p.goBack();
    await p.click('.space-page .title');
    await press(p, `${MOD}+a`);
    await p.keyboard.type(`${app} shelf`);
    await press(p, 'Enter');
    await p.hover('.space-page .head');
    await p.click('.chips button:has-text("Add cover")');
    await p.click(`.pagebar [aria-label^="Options"]`);
    await p.click('.menu .mi:has-text("Color")');
    await p.click('.menu .mi:has-text("Green")');
    assert.equal(await synced(p), 'synced');
    const w = await p.evaluate(async (i) => (await (await fetch('/api/v1/workspaces')).json()).workspaces.find((x) => x.id === i), id);
    assert.deepEqual([w.name, w.kind, w.app_name, w.color], [`${app} shelf`, 'app', app, 'green']);
    assert.match(w.cover, /^preset:/);
    await press(p, `${MOD}+z`);
    assert.equal(await p.evaluate((i) => paperloft.store.spaces.get(i).color, id), null);
  });

  test('0 and 300 pages, wide and at 390 px, fit and open fast', async (t) => {
    for (const viewport of [{ width: 1300, height: 900 }, { width: 390, height: 844 }]) {
      const p = await visit(t, { viewport });
      await p.context().route('**/api/**', (r) => r.abort()); // nothing of this reaches the server
      const { big, empty } = await p.evaluate(() => {
        const { store } = paperloft;
        const w = store.createSpace('Three hundred');
        const t0 = new Date().toISOString();
        for (let i = 0; i < 300; i += 1) { const pg = { id: crypto.getRandomValues(new Uint32Array(1))[0].toString(16) + i, parent_id: null, workspace_id: w.id, title: i % 9 ? `Page ${i}` : 'A very long title that goes on and on without a single break in its thinking', icon: null, cover: i % 4 ? null : 'preset:tiles', content: 'word '.repeat(60), sort_order: i, is_favorite: false, created_at: t0, updated_at: t0, deleted_at: null, purged: false, rev: 1, base_rev: 1, seq: 0, dirty: false, local_version: 0 }; store.pages.set(pg.id, pg); }
        store.cachedTree = null;
        return { big: w.id, empty: store.createSpace('Nothing in it').id };
      });
      for (const mode of ['cards', 'list']) {
        const took = await p.evaluate(([i, m]) => { localStorage.setItem(paperloft.view.spaceView.key, JSON.stringify({ [i]: { mode: m } })); paperloft.home(); const s = performance.now(); paperloft.openSpace(i); document.body.offsetHeight; return performance.now() - s; }, [big, mode]);
        assert.ok(took < 700, `${mode}: ${took} ms`);
        assert.equal(await p.locator('[data-card]').count(), 300);
        assert.ok(await p.evaluate(() => { const m = document.querySelector('.main'); return m.scrollWidth <= m.clientWidth; }), `${mode} is wider than the screen at ${viewport.width}`);
      }
      await p.evaluate((i) => paperloft.openSpace(i), empty);
      await p.waitForSelector('.none-here .btn');
      assert.equal(await p.locator('.space-tools').isVisible(), false);
    }
  });

  test('moving into a collection: by dragging, and with Move to', async (t) => {
    const p = await visit(t, { viewport: { width: 1300, height: 9000 } }); // tall: a test drag cannot scroll
    const app = fresh('Dragbot');
    const { token: key } = await token(p, { name: 'x', app_name: app });
    await write(key, ['Already here']);
    await synced(p);
    const id = await spaceId(p, app);
    const page = await newPage(p, 'Wanderer');
    const child = await p.evaluate((i) => paperloft.store.create({ parent: i, title: 'Rider' }).id, page);
    await p.locator(`.space[data-space="${id}"]`).scrollIntoViewIfNeeded();
    await p.dragAndDrop(`.item[data-page="${page}"]`, `.space[data-space="${id}"]`);
    assert.deepEqual(await p.evaluate((ids) => ids.map((i) => paperloft.store.tree.spaceOf(i)), [page, child]), [id, id]);
    await press(p, `${MOD}+z`);
    assert.equal(await p.evaluate((i) => paperloft.store.tree.spaceOf(i), page), null);
    await p.click('.pagebar [aria-label="Page options"]');
    await p.click('.menu .mi:has-text("Move to") >> nth=0');
    await p.waitForSelector('.menu-head:has-text("Collections")');
    await p.click(`.menu .mi:has-text("${app}")`);
    assert.equal(await synced(p), 'synced');
    assert.equal((await remote(p, page)).workspace_id, id);
  });

  test('deleting a collection: pages to Personal or the Trash, and both can be undone', async (t) => {
    const p = await visit(t);
    const app = fresh('Gonebot');
    const { token: key } = await token(p, { name: 'x', app_name: app });
    const [a, b] = await write(key, ['Kept', 'Also kept']);
    await synced(p);
    const where = () => p.evaluate((ids) => ids.map((i) => [paperloft.store.tree.isLive(i), paperloft.store.tree.spaces.get(paperloft.store.tree.spaceOf(i))?.name ?? null]), [a, b]);
    const remove = async (choice) => {
      await p.evaluate((i) => paperloft.openSpace(i), await spaceId(p, app));
      await p.click('.pagebar [aria-label^="Options"]');
      await p.click('.menu .mi:has-text("Delete collection")');
      assert.equal(await p.locator('dialog input[value=keep]').isChecked(), true);
      if (choice) await p.check(`dialog input[value=${choice}]`);
      await p.click('dialog .btn.danger');
      await p.waitForSelector('.toast button');
    };
    await remove();
    assert.deepEqual(await where(), [[true, null], [true, null]]);
    assert.equal(await p.locator('.home').count(), 1);
    assert.equal(await synced(p), 'synced');
    await p.click('.toast button');
    assert.deepEqual(await where(), [[true, app], [true, app]]);
    assert.equal(await synced(p), 'synced');
    assert.equal(await p.evaluate(async (n) => (await (await fetch('/api/v1/workspaces')).json()).workspaces.filter((w) => w.app_name === n && w.kind === 'app').length, app), 1);

    await remove('trash');
    assert.deepEqual(await where(), [[false, null], [false, null]]);
    assert.equal(await synced(p), 'synced');
    assert.notEqual((await remote(p, a)).deleted_at, null);
    // The app writes meanwhile: its collection is back, and undo uses that one.
    await write(key, ['Newer']);
    await synced(p);
    await press(p, `${MOD}+z`);
    assert.deepEqual(await where(), [[true, app], [true, app]]);
    assert.equal(await synced(p), 'synced');
    assert.equal(await p.evaluate((n) => paperloft.store.tree.collections.filter((w) => w.app_name === n).length, app), 1);
    assert.equal((await remote(p, b)).deleted_at, null);
    await press(p, `Shift+${MOD}+z`);
    assert.deepEqual(await where(), [[false, null], [false, null]]);
  });

  test('offline: collections open, and changes to them are sent once', async (t) => {
    const p = await visit(t);
    const app = fresh('Trainbot');
    const { token: key } = await token(p, { name: 'x', app_name: app });
    await write(key, ['On board']);
    await synced(p);
    const id = await spaceId(p, app);
    await p.evaluate(([i, k]) => { localStorage.setItem(k, JSON.stringify({ [i]: { mode: 'list' } })); paperloft.openSpace(i); }, [id, await p.evaluate(() => paperloft.view.spaceView.key)]);
    await p.waitForSelector(`.maker:has-text("${app}")`);
    await p.context().route('**/api/**', (r) => r.abort());
    assert.equal(await synced(p), 'offline');
    await p.evaluate(() => paperloft.home());
    await p.evaluate((i) => paperloft.openSpace(i), id);
    assert.equal(await p.locator('.maker').first().textContent(), app);
    await p.evaluate((i) => paperloft.store.editSpace(i, { color: 'blue' }), id);
    await p.click('.space-tools .primary');
    await p.keyboard.type('From the train');
    const page = await p.evaluate(() => paperloft.view.page);
    await p.context().unroute('**/api/**');
    const sent = [];
    p.on('request', (r) => { if (r.url().endsWith('/sync/push')) sent.push(r.postDataJSON()); });
    assert.equal(await synced(p), 'synced');
    assert.equal(await synced(p), 'synced');
    assert.deepEqual([sent.flatMap((s) => s.workspaces ?? []).length, sent.flatMap((s) => s.changes).length], [1, 1]);
    assert.equal((await remote(p, page)).workspace_id, id);
  });

  test('a record from before 0.9.0 is sent without the fields it does not know', async (t) => {
    const p = await visit(t);
    const app = fresh('Oldbot');
    const { token: key } = await token(p, { name: 'x', app_name: app });
    await write(key, ['x']);
    await synced(p);
    const id = await spaceId(p, app);
    await p.evaluate((i) => paperloft.store.editSpace(i, { color: 'red' }), id);
    await synced(p);
    await p.evaluate((i) => { const w = paperloft.store.spaces.get(i); for (const k of ['kind', 'app_name', 'color', 'cover']) delete w[k]; paperloft.store.editSpace(i, { icon: '🚂' }); }, id);
    await synced(p);
    const w = await p.evaluate((i) => paperloft.store.spaces.get(i), id);
    assert.deepEqual([w.kind, w.app_name, w.color, w.icon], ['app', app, 'red', '🚂']);
  });

  test('keys for an app, and tidying up with undo', async (t) => {
    // An account of its own, so other tests don't change what there is to tidy.
    const owner = await visit(t);
    const { code } = await owner.evaluate(async () => (await fetch('/api/v1/invites', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Paperloft': '1' }, body: '{"note":""}' })).json());
    const p = await visit(t, { user: null });
    await p.goto(`${SITE}/app/?debug#/invite/${code}`);
    await p.fill('input[autocomplete=username]', `kay${Date.now() % 1e6}`);
    await p.fill('input[autocomplete=new-password]', 'kays-password');
    await p.click('button[type=submit]');
    await p.waitForFunction(() => window.paperloft?.sync.state === 'synced');
    await p.evaluate(() => paperloft.go('#/settings/ai'));
    // Without an app: as before.
    await p.fill('[aria-label="Key name"]', 'Plain agent');
    await p.click('.btn:has-text("Make a key")');
    const plain = await p.locator('dialog .snippet pre').first().textContent();
    await p.click('dialog .btn:has-text("Done")');
    const early = await write(plain, ['Early one', 'Early two', 'Early three']);
    await synced(p);
    assert.equal(await p.locator('[data-collections]').count(), 0);
    // Then the key gets its app.
    await p.click('li:has-text("Plain agent") .btn:has-text("Set app")');
    await p.fill('dialog input', '  Plainbot ');
    await p.click('dialog .btn.primary');
    await p.waitForSelector('li:has-text("Plain agent") .badge:has-text("For Plainbot")');
    const [late] = await write(plain, ['Late one']);
    await synced(p);
    await p.waitForSelector('.space:has-text("Plainbot")');
    assert.deepEqual(await p.evaluate((ids) => ids.map((i) => paperloft.store.page(i).workspace_id !== null), [...early, late]), [false, false, false, true]);
    // Tidy up: nothing ticked, nothing moves by itself.
    await p.click('.btn:has-text("Look through them")');
    await p.waitForSelector('.tidy-group');
    assert.equal(await p.locator('.ticks input:checked').count(), 0);
    assert.equal(await p.locator('.tidy-group .primary').isDisabled(), true);
    await p.check('.ticks li:has-text("Early one") input');
    await p.check('.ticks li:has-text("Early three") input');
    await p.fill('[aria-label="Where these pages go"]', 'plainbot');
    await p.click('.tidy-group .btn:has-text("Move 2 pages to plainbot")');
    await p.waitForSelector('.toast:has-text("2 pages moved to Plainbot")');
    const inside = () => p.evaluate((ids) => ids.map((i) => paperloft.store.tree.spaceOf(i) !== null), early);
    assert.deepEqual(await inside(), [true, false, true]);
    await p.waitForFunction(() => document.querySelectorAll('.ticks li').length === 1);
    await p.click('.toast button');
    await p.waitForSelector('.toast:has-text("2 pages back in Personal")');
    assert.deepEqual(await inside(), [false, false, false]);
    assert.equal(await p.locator('.space:has-text("Plainbot")').count(), 1); // the app's own page is still in it
  });
});
