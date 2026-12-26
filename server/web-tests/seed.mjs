// Fills a throwaway server with made-up notes: node server/web-tests/seed.mjs http://127.0.0.1:8801
// Never run it against a server with real notes: it makes the first account.
const base = process.argv[2];
const cookies = {};
export const demo = { username: 'demo', password: 'demo-password-1' };
const call = async (method, path, body, key) => {
  const r = await fetch(`${base}/api/v1${path}`, { method, headers: { 'Content-Type': 'application/json', ...(key ? { Authorization: `Bearer ${key}` } : { 'X-Paperloft': '1', Cookie: cookies.c ?? '' }) }, body: body && JSON.stringify(body) });
  const set = r.headers.get('set-cookie');
  if (set) cookies.c = set.split(';')[0];
  if (!r.ok) throw new Error(`${path}: ${r.status} ${await r.text()}`);
  return r.status === 204 ? null : r.json();
};
if ((await call('GET', '/auth/status')).registration !== 'first') { console.log('Already has an account'); process.exit(0); }
await call('POST', '/web/register', { ...demo, display_name: 'Olive Marsh', device_name: 'Seed' });
const id = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const at = (min) => new Date(Date.now() - min * 60000).toISOString();
const page = (n, title, o = {}) => ({ id: id(n), base_rev: 0, parent_id: null, workspace_id: null, title, icon: null, cover: null, content: '', sort_order: n * 1024, is_favorite: false, created_at: at(9000 - n), updated_at: at(n * 37), deleted_at: null, purged: false, ...o });
const space = (n, name, icon) => ({ id: id(n), base_rev: 0, name, icon, sort_order: n, created_at: at(9999), updated_at: at(9999), purged: false });
const rows = Array.from({ length: 100 }, (_, i) => `| ${i + 1} | Paper ${i + 1} on **quiet tools** | ${['Reading', 'Done', 'Next'][i % 3]} | ${(i * 7) % 20} | [${i % 4 ? ' ' : 'x'}] |`).join('\n');
await call('POST', '/sync/push', {
  device_id: id(999),
  workspaces: [space(900, 'Garden', '🌿'), space(901, 'Studio', '🎨')],
  changes: [
    page(1, 'Getting started', { icon: '👋', cover: 'preset:harbour', is_favorite: true, content: `Welcome to **Paperloft**: notes that live on *your* server. Type \`/\` for commands.\n\n## What you can write\n\n- Plain text with **bold**, *italic*, ~~strike~~ and \`code\`\n- Lists that nest\n  - like this one\n    - and this one\n- A link to [Spring planting](page://${id(2)}) and one to [the web](https://example.com)\n\n### Tasks\n\n- [x] Install the app\n- [ ] Try the \`/\` menu\n\n1. Numbers count themselves\n2. Even after you move them\n   1. and nest\n\n> Calm tools are the ones you forget you are using.\n\n> [!TIP]\n> Drag pages in the index to reorder or nest them.\n\n\`\`\`python\nfor page in loft:\n    print(page.title)\n\`\`\`\n\n---\n\nWords can be ==highlighted==, [red]{.red} or [on blue]{.bg-blue}.\n` }),
    page(2, 'Spring planting', { icon: '🌱', cover: 'preset:meadow', workspace_id: id(900), content: 'Sow after the last frost.\n\n| Plant    | Sow   | Ready | Done |\n| -------- | ----- | ----: | ---- |\n| Tomato   | March | 80    | [x]  |\n| Basil    | April | 45    | [ ]  |\n| Marigold | April | 60    | [ ]  |\n\n## Beds\n\nThe north bed gets shade after three.\n' }),
    page(3, 'Seed order', { icon: '🧾', parent_id: id(2), workspace_id: id(900), content: 'Two packets of basil.\n' }),
    page(4, 'Compost log', { parent_id: id(2), workspace_id: id(900), content: 'Turned it on Sunday.\n' }),
    page(5, 'Poster ideas', { icon: '🖼️', cover: 'preset:overprint', workspace_id: id(901), content: '# Two inks\n\nTeal over orange. The overlap is the third colour.\n' }),
    page(6, 'Reading list', { icon: '📚', is_favorite: true, content: `A hundred papers.\n\n| # | Title | State | Score | Read |\n| --- | --- | --- | ---: | --- |\n${rows}\n` }),
    page(7, 'Soup', { icon: '🍲', content: 'Leeks, potatoes, patience.\n' }),
    page(8, 'Soup (conflict copy)', { content: 'Leeks, potatoes, cream.\n' }),
    page(9, 'Old draft', { icon: '🗑️', deleted_at: at(50), content: 'Not needed.\n' }),
  ],
});
// What two agents wrote: one with a key for an app, whose pages make its collection, one without.
const written = (n, title, o = {}) => { const { workspace_id, ...p } = page(n, title, o); return 'workspace_id' in o ? { ...p, workspace_id } : p; };
const app = (await call('POST', '/tokens', { name: 'Drafts', app_name: 'Hookmill' })).token;
const agent = (await call('POST', '/tokens', { name: 'Claude on my laptop' })).token;
await call('POST', '/sync/push', { device_id: id(998), changes: [
  written(20, 'Launch thread', { icon: '🧵', cover: 'preset:ribbons', content: 'Seven posts, one idea each.\n\nStart with the drawer that would not close.\n' }),
  written(21, 'Week 51 ideas', { icon: '🗓️', content: '- A film of the kiln cooling\n- Why the index has no arrows\n' }),
  written(22, 'Alt text for the harbour set', { content: 'Short, plain, in the order the eye goes.\n' }),
  written(23, 'Second draft', { parent_id: id(20), content: 'Shorter.\n' }),
  written(24, 'Post about the greenhouse', { icon: '🏡', workspace_id: null, content: 'Written before the collection was there.\n' }),
] }, app);
await call('POST', '/sync/push', { device_id: id(997), changes: [
  page(30, 'Meeting summary', { icon: '🧭', content: 'Decided: glaze tests on Friday.\n' }),
  page(31, 'Kiln wiring notes', { content: 'Three phases, one of them tired.\n' }),
] }, agent);
console.log('Seeded: demo / demo-password-1');
