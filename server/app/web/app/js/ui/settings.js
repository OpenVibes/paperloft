// Settings: account, devices, people (owner), note-taking taste, AI access, this browser.
import { h, icon, dialog, confirmBox, toast, busy, copyText, ago, dateTime } from './dom.js';
import { get, post, put, patch, del } from '../api.js';
import { passwordField } from './auth.js';
import { tidyDialog } from './tidy.js';

export const SECTIONS = [
  ['account', 'Account', 'user'], ['devices', 'Devices', 'device'], ['people', 'People', 'people'],
  ['taste', 'Note-taking taste', 'pen'], ['ai', 'AI access', 'key'], ['browser', 'This browser', 'gear'],
];

export function settingsView(app, section) {
  const mine = SECTIONS.filter(([k]) => k !== 'people' || app.user.is_owner);
  const [key, title] = mine.find(([k]) => k === section) ?? mine[0];
  const body = h('div.set-body');
  const el = h('div.settings', h('nav.set-nav', { 'aria-label': 'Settings' }, h('h1', 'Settings'), mine.map(([k, label, ic]) => h('a', { href: `#/settings/${k}`, 'aria-current': k === key ? 'page' : null }, icon(ic), label))), h('section', h('h2', title), body));
  const fail = (e) => body.replaceChildren(h('div.note.bad', icon('warn'), h('span', e.message), h('button.btn.small', { onclick: draw }, 'Try again')));
  const draw = () => VIEWS[key](app, body, draw).catch(fail);
  draw();
  return el;
}

const card = (title, text, ...kids) => h('div.card', h('div', title ? h('h3', title) : null, text ? h('p.quiet', text) : null), kids);
const field = (label, input, hint) => h('label.field', h('span', label), input, hint ? h('small', hint) : null);

const VIEWS = {
  async account(app, body) {
    const { user } = app;
    const { password_min: min } = await get('/auth/status');
    const name = h('input', { value: user.display_name ?? '', placeholder: user.username, maxLength: 80, autocomplete: 'name' });
    const old = passwordField({ autocomplete: 'current-password' });
    const fresh = passwordField({ autocomplete: 'new-password', min });
    const error = h('p.form-error', { role: 'alert' });
    body.replaceChildren(
      card('Your name', null, h('form.stack', { onsubmit: (e) => { e.preventDefault(); busy(e.submitter, async () => { app.setUser((await patch('/me', { display_name: name.value })).user); toast('Name saved'); }); } },
        field('Name', name, 'Shown in the account menu.'), field('Username', h('input', { value: user.username, readOnly: true })), h('div.row', h('button.btn.primary', { type: 'submit' }, 'Save')))),
      card('Password', 'Changing it signs every other device and browser out. AI keys keep working.', h('form.stack', { onsubmit: (e) => {
        e.preventDefault();
        error.textContent = '';
        if (fresh.input.value.length < min) { error.textContent = `The new password needs at least ${min} characters.`; return; }
        busy(e.submitter, async () => { await post('/me/password', { current_password: old.input.value, new_password: fresh.input.value }); old.input.value = ''; fresh.input.value = ''; toast('Password changed. Other devices are signed out.'); }, (err) => { error.textContent = err.message; });
      } }, h('input', { type: 'text', autocomplete: 'username', value: user.username, hidden: true, readOnly: true }), field('Current password', old.el), field('New password', fresh.el, `At least ${min} characters.`), error, h('div.row', h('button.btn.primary', { type: 'submit' }, 'Change password')))),
      card('Sign out', 'Takes your notes off this browser. They stay on your server.', h('div.row', h('button.btn', { onclick: () => app.signOut() }, icon('out', 16), 'Sign out'))),
    );
  },

  async devices(app, body, draw) {
    const { devices } = await get('/me/devices');
    const rows = devices.map((d) => h('li', icon(d.kind === 'web' ? 'device' : 'home'), h('div', h('b', d.name), d.current ? h('span.badge.calm', 'This browser') : null, h('small', `${d.kind === 'web' ? 'Browser' : 'App'} · last used ${ago(d.last_used_at)} · signed in ${dateTime(d.created_at)}`)),
      d.current ? null : h('button.btn.small', { onclick: (e) => busy(e.currentTarget, async () => { await del(`/me/devices/${d.id}`); toast(`${d.name} is signed out`); draw(); }) }, 'Sign out')));
    const all = h('input', { type: 'checkbox' });
    body.replaceChildren(card(null, 'Every app and browser signed in to your account. Signing one out works at once.', h('ul.rows', rows)),
      card('Sign out everywhere else', 'Use this if you lost a device.', h('label.tick', all, 'Also revoke every AI key'), h('div.row', h('button.btn.danger', { onclick: (e) => busy(e.currentTarget, async () => {
        if (!await confirmBox('Sign out everywhere else?', all.checked ? 'Every other device is signed out, and every AI agent loses access to your notes.' : 'Every other device is signed out.', 'Sign out')) return;
        await del(`/me/devices?include_tokens=${all.checked}`);
        toast('Everything else is signed out');
        draw();
      }) }, 'Sign out everywhere else'))));
  },

  async people(app, body, draw) {
    const [{ people }, { links }] = await Promise.all([get('/people'), get('/invites')]);
    const note = h('input', { placeholder: 'Who is it for? (optional)', maxLength: 80, 'aria-label': 'Who is it for' });
    const rows = people.map((p) => h('li', { class: p.disabled ? 'off' : '' }, h('span.avatar', initial(p)), h('div', h('b', p.display_name || p.username), p.is_owner ? h('span.badge.calm', 'Owner') : null, p.disabled ? h('span.badge', 'Turned off') : null, h('small', `${p.username} · ${p.page_count} page${p.page_count === 1 ? '' : 's'}`)),
      p.is_owner ? null : h('div.row', p.disabled ? null : h('button.btn.small', { onclick: (e) => busy(e.currentTarget, async () => { showLink('reset', await post(`/people/${p.id}/reset-link`), p.username); draw(); }) }, 'Reset password'),
        h('button.btn.small', { class: p.disabled ? '' : 'danger', onclick: (e) => busy(e.currentTarget, async () => {
          if (!p.disabled && !await confirmBox(`Turn off ${p.username}’s account?`, 'They are signed out everywhere and cannot sign in. Their notes are kept, and you can turn the account on again.', 'Turn off')) return;
          await patch(`/people/${p.id}`, { disabled: !p.disabled });
          draw();
        }) }, p.disabled ? 'Turn on' : 'Turn off'))));
    body.replaceChildren(card(null, 'Each person has their own notes. Nobody, the owner included, sees another person’s pages.', h('ul.rows', rows)),
      card('Invite someone', 'The link makes one account and works for 7 days. They need to be on your private network to open it.', h('form.row', { onsubmit: (e) => { e.preventDefault(); busy(e.submitter, async () => { const l = await post('/invites', { note: note.value }); showLink('invite', l, note.value); draw(); }); } }, note, h('button.btn.primary', { type: 'submit' }, 'Make a link'))),
      links.length ? card('Links not used yet', null, h('ul.rows', links.map((l) => h('li', icon('link'), h('div', h('b', l.kind === 'reset' ? `Password reset for ${l.note}` : l.note || 'Invitation'), h('small', `Ends ${dateTime(l.expires_at)}`)), h('button.btn.small', { onclick: (e) => busy(e.currentTarget, async () => { await del(`/invites/${l.id}`); draw(); }) }, 'Cancel'))))) : '');
  },

  async taste(app, body) {
    const { taste, updated_at: at } = await get('/me/taste');
    const area = h('textarea.taste', { value: taste, maxLength: 20000, rows: 14, placeholder: 'For example: short bullets, one idea per line. Start a page with the conclusion. Dates like 26 Dec.', 'aria-label': 'Note-taking taste' });
    const saved = h('span.quiet', at ? `Saved ${ago(at)}` : '');
    body.replaceChildren(card(null, 'Describe how you like notes written. AI in Paperloft, and agents connected to it, read this before they write.', area, h('div.row', h('button.btn.primary', { onclick: (e) => busy(e.currentTarget, async () => { await put('/me/taste', { taste: area.value }); saved.textContent = 'Saved just now'; toast('Taste saved'); }) }, 'Save'), saved)));
  },

  async ai(app, body, draw) {
    const { tokens } = await get('/tokens');
    const name = h('input', { placeholder: 'For example: Claude on my laptop', maxLength: 100, 'aria-label': 'Key name', required: true });
    const apps = [...new Set([...tokens.map((t) => t.app_name), ...app.store.tree.collections.map((w) => w.app_name)].filter(Boolean))];
    const appList = h('datalist', { id: 'app-names' }, apps.map((a) => h('option', { value: a })));
    const appField = (value = '') => { const i = h('input', { value, placeholder: 'For example: Hookmill', maxLength: 100, 'aria-label': 'This key is for', autocomplete: 'off' }); i.setAttribute('list', appList.id); return i; };
    const FOR = 'New pages this key writes go into that app’s collection. Empty: they go into Personal.';
    const forApp = appField();
    const changeApp = (t) => dialog(`What “${t.name}” is for`, (close) => {
      const input = appField(t.app_name ?? '');
      input.autofocus = true;
      return h('form.stack', { onsubmit: (e) => { e.preventDefault(); busy(e.submitter, async () => { await patch(`/tokens/${t.id}`, { app_name: input.value }); close(); draw(); }); } },
        field('This key is for', input, `${FOR} Pages it wrote before stay where they are.`), h('div.row.end', h('button.btn', { onclick: () => close() }, 'Cancel'), h('button.btn.primary', { type: 'submit' }, 'Save')));
    });
    const url = `${location.origin}/mcp`;
    const cmd = (t) => `claude mcp add --scope user --transport http paperloft ${url} --header "Authorization: Bearer ${t}"`;
    const json = (t) => JSON.stringify({ mcpServers: { paperloft: { type: 'http', url, headers: { Authorization: `Bearer ${t}` } } } }, null, 2);
    const code = (label, text) => h('div.snippet', h('div.row', h('b', label), h('button.btn.small', { onclick: () => copyText(text) }, icon('copy', 15), 'Copy')), h('pre', text));
    const reveal = (t) => dialog(`Key for ${t.name}`, (close) => [h('p', 'Copy it now. It is shown only this once.'), code('Key', t.token), code('Claude Code', cmd(t.token)), code('Other agents', json(t.token)), h('div.row.end', h('button.btn.primary', { onclick: () => close() }, 'Done'))], { wide: true });
    body.replaceChildren(
      card(null, 'A key lets an AI agent search, read and edit your notes through MCP. Its edits show up in page history like any other. Make one key per agent, so you can revoke them one by one.',
        h('form.stack', { onsubmit: (e) => { e.preventDefault(); busy(e.submitter, async () => { const t = await post('/tokens', { name: name.value, app_name: forApp.value }); draw(); reveal(t); }); } },
          field('Name', name), field('This key is for (optional)', forApp, FOR), appList, h('div.row', h('button.btn.primary', { type: 'submit' }, 'Make a key')))),
      card('Keys', null, tokens.length ? h('ul.rows.keys-made', tokens.map((t) => h('li', icon('key'), h('div', h('b', t.name), t.app_name ? h('span.badge.calm', `For ${t.app_name}`) : null, h('small', `Made ${ago(t.created_at)} · ${t.last_used_at ? `last used ${ago(t.last_used_at)}` : 'never used'}`)), h('button.btn.small', { onclick: () => changeApp(t) }, t.app_name ? 'Change app' : 'Set app'), h('button.btn.small.danger', { onclick: (e) => busy(e.currentTarget, async () => {
        if (!await confirmBox(`Revoke “${t.name}”?`, 'Whatever uses this key loses access to your notes at once.', 'Revoke')) return;
        await del(`/tokens/${t.id}`);
        draw();
      }) }, 'Revoke')))) : h('p.quiet', 'No keys yet.')),
      card('Tidy up', 'Pages agents wrote into Personal can move to their collections. You choose which.', h('div.row', h('button.btn', { onclick: () => tidyDialog(app) }, icon('tidy', 16), 'Look through them'))),
      card('How to connect', `The address is ${url}.`, code('Claude Code', cmd('<key>')), code('Other agents', json('<key>'))),
    );
  },

  async browser(app, body, draw) {
    const theme = localStorage.getItem('paperloft-theme') ?? 'system';
    const { store, sync } = app;
    const [health, ai] = await Promise.all([get('/health').catch(() => null), get('/ai/status').catch(() => null)]);
    const state = (ok, yes, no) => h('span', { class: ok ? 'good' : 'bad' }, ok ? yes : no);
    const row = (k, v) => h('li', h('div', h('b', k)), h('span', v));
    body.replaceChildren(
      card('Look', null, h('div.seg', { role: 'radiogroup', 'aria-label': 'Look' }, [['system', 'Follow the system'], ['light', 'Light'], ['dark', 'Dark']].map(([k, label]) => h('button', { role: 'radio', 'aria-checked': String(theme === k), onclick: () => { app.setTheme(k); draw(); } }, label)))),
      card('Sync', 'Pages are kept in this browser, so writing works when the server is out of reach.', h('ul.rows.plain', row('Pages here', store.tree.live.size.toLocaleString()), row('Waiting to sync', store.pending), row('Conflict copies', store.conflicts), row('Last sync', store.meta.lastSync ? ago(store.meta.lastSync) : 'Not yet')), h('div.row', h('button.btn', { onclick: (e) => busy(e.currentTarget, async () => { await sync.run(); draw(); }) }, icon('sync', 16), 'Sync now'))),
      card('Server', null, h('ul.rows.plain', row('Address', location.host), row('Version', health?.version ?? 'unknown'), row('Database', state(health?.db, 'working', 'not reachable')),
        row('Language model', ai?.llm ? state(ai.llm.ready, ai.llm.model, 'not ready') : state(false, '', 'not reachable')), row('Search by meaning', ai?.embeddings ? state(ai.embeddings.ready, `${ai.index.chunks.toLocaleString()} passages, ${ai.index.pending} waiting`, 'not ready') : state(false, '', 'not reachable')))),
      card('Everywhere else', 'Paperloft is also a Mac app and an Android app, and both work with this server.', h('div.row', h('a.btn', { href: 'https://github.com/OpenVibes/paperloft/releases/latest', target: '_blank', rel: 'noopener' }, 'Get the apps'))),
    );
  },
};

function showLink(kind, link, who) {
  const url = `${location.origin}/app/#/${kind}/${link.code}`;
  const input = h('input', { value: url, readOnly: true, onfocus: () => input.select(), 'aria-label': 'Link' });
  dialog(kind === 'invite' ? 'Invitation ready' : 'Reset link ready', (close) => [
    h('p', kind === 'invite' ? `Send this to ${who || 'the person you are inviting'}. It works once, and it is shown only now.` : `Send this to ${who}. It lets them choose a new password, works once, and is shown only now.`),
    h('div.row', input, h('button.btn.primary', { onclick: () => copyText(url, 'Link copied') }, 'Copy')), h('div.row.end', h('button.btn', { onclick: () => close() }, 'Done'))]);
}

export const initial = (u) => [...(u.display_name || u.username)][0].toUpperCase();
