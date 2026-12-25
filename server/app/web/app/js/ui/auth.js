// Signing in, making the first account, accepting an invitation, choosing a new password.
import { h, icon, busy } from './dom.js';
import { get, post, deviceName } from '../api.js';
import { loftScene } from './scene.js';

/** A password box with a show button and a caps-lock note. */
export function passwordField({ autocomplete, min } = {}) {
  const input = h('input', { type: 'password', autocomplete, required: true, minLength: min ?? undefined });
  const caps = h('span.caps', { hidden: true }, 'Caps Lock is on');
  const eye = h('button.ib', { title: 'Show password', 'aria-label': 'Show password', 'aria-pressed': 'false', onclick: () => { const on = input.type === 'password'; input.type = on ? 'text' : 'password'; eye.setAttribute('aria-pressed', String(on)); input.focus(); } }, icon('eye'));
  input.addEventListener('keyup', (e) => { caps.hidden = !e.getModifierState?.('CapsLock'); });
  return { el: h('div.pw', input, eye, caps), input };
}

/** Shows the right form and resolves with the signed-in user. */
export async function signIn(root, { mode = 'login', code = null, username = '', message = '' } = {}) {
  let status;
  let offline = null;
  try { status = await get('/auth/status'); } catch (e) { offline = e; }
  return new Promise((done) => {
    const stage = h('div.stage', { 'aria-hidden': 'true' });
    const panel = h('div.door');
    root.replaceChildren(h('main.signin', stage, h('div.door-wrap', panel)));
    const stop = loftScene(stage);
    const finish = (user) => { stop(); history.replaceState(null, '', location.pathname + location.search); done(user); };
    const head = (title, text) => [h('div.brand', h('img', { src: 'img/icon.svg', alt: '' }), 'Paperloft'), h('h1', title), text ? h('p.lede', text) : null];
    const error = h('p.form-error', { role: 'alert' }, message);
    const labeled = (label, el, hint) => h('label.field', h('span', label), el, hint ? h('small', hint) : null);
    const swap = (...kids) => { panel.replaceChildren(...kids.flat().filter(Boolean)); const f = [...panel.querySelectorAll('input')].find((i) => !i.value && !i.readOnly); f?.focus({ preventScroll: true }); };

    if (offline) {
      swap(head('Can’t reach your server', offline.message), h('button.btn.primary.big', { onclick: () => { stop(); signIn(root, { mode, code, username }).then(done); } }, 'Try again'));
      return;
    }
    const min = status.password_min;

    const login = () => {
      const name = h('input', { autocomplete: 'username', autocapitalize: 'none', spellcheck: false, required: true, value: username });
      const pw = passwordField({ autocomplete: 'current-password' });
      swap(head('Welcome back', null), h('form.stack', { onsubmit: (e) => {
        e.preventDefault();
        error.textContent = '';
        busy(e.submitter, async () => finish((await post('/web/login', { username: name.value, password: pw.input.value, device_name: deviceName() })).user), (err) => { error.textContent = err.message; pw.input.select(); });
      } }, labeled('Username', name), labeled('Password', pw.el), error, h('button.btn.primary.big', { type: 'submit' }, 'Sign in')),
      status.registration === 'open' ? h('button.text', { onclick: () => create() }, 'New here? Make an account')
        : h('details.help', h('summary', 'Trouble signing in?'), h('p', 'Use the same username and password as in the Mac or Android app. If you forgot it, the owner of this server can make you a reset link in Settings → People. The owner can sign in on any device that still works and change it there.')));
    };

    const create = (invite = null) => {
      const first = status.registration === 'first';
      const shown = h('input', { autocomplete: 'name', maxLength: 80, placeholder: 'Optional' });
      const name = h('input', { autocomplete: 'username', autocapitalize: 'none', spellcheck: false, required: true, minLength: 3, maxLength: 32, pattern: '[A-Za-z0-9_.\\-]{3,32}', title: '3 to 32 letters, numbers, dots, dashes or underscores' });
      const pw = passwordField({ autocomplete: 'new-password', min });
      swap(head(first ? 'Move in' : 'Make your account', first ? 'This is a new server. The first account owns it and can invite other people.' : invite ? 'You were invited to this server. Your notes will be yours alone.' : null), h('form.stack', { onsubmit: (e) => {
        e.preventDefault();
        error.textContent = '';
        busy(e.submitter, async () => finish((await post('/web/register', { username: name.value.trim(), password: pw.input.value, display_name: shown.value.trim() || null, invite, device_name: deviceName() })).user), (err) => { error.textContent = err.message; });
      } }, labeled('Your name', shown), labeled('Username', name, '3 to 32 letters, numbers, dots, dashes or underscores.'), labeled('Password', pw.el, `At least ${min} characters.`), error, h('button.btn.primary.big', { type: 'submit' }, 'Make account')),
      first ? null : h('button.text', { onclick: login }, 'I already have an account'));
    };

    const reset = (who) => {
      const pw = passwordField({ autocomplete: 'new-password', min });
      swap(head('Choose a new password', `For ${who}. Every device signed in to this account will be signed out.`), h('form.stack', { onsubmit: (e) => {
        e.preventDefault();
        error.textContent = '';
        busy(e.submitter, async () => finish((await post('/web/reset', { code, password: pw.input.value, device_name: deviceName() })).user), (err) => { error.textContent = err.message; });
      } }, h('input', { autocomplete: 'username', value: who, readOnly: true, hidden: true }), labeled('New password', pw.el, `At least ${min} characters.`), error, h('button.btn.primary.big', { type: 'submit' }, 'Save and sign in')));
    };

    if (code) {
      post('/auth/links/check', { code, kind: mode }).then((r) => (mode === 'reset' ? reset(r.username) : create(code)), (e) => {
        history.replaceState(null, '', location.pathname + location.search);
        code = null;
        if (status.registration === 'first') create(); else login();
        error.textContent = e.code === 'link_invalid' ? 'That link has expired or was already used. Ask for a new one.' : e.message;
      });
    } else if (status.registration === 'first') create(); else login();
  });
}

/** The session ended while notes are open: sign in again without losing the page. */
export function signInAgain(user) {
  return new Promise((done) => {
    const pw = passwordField({ autocomplete: 'current-password' });
    const error = h('p.form-error', { role: 'alert' });
    const d = h('dialog.dlg', { 'aria-label': 'Sign in again' }, h('header', h('h2', 'Sign in again')), h('div.dlg-body', h('p', 'This browser was signed out. What you wrote is still here and will sync once you are back.'), h('form.stack', { onsubmit: (e) => {
      e.preventDefault();
      busy(e.submitter, async () => { await post('/web/login', { username: user.username, password: pw.input.value, device_name: deviceName() }); d.close(); d.remove(); done(true); }, (err) => { error.textContent = err.message; });
    } }, h('label.field', h('span', `Password for ${user.username}`), pw.el), error, h('div.row.end', h('button.btn', { onclick: () => { d.close(); d.remove(); done(false); } }, 'Later'), h('button.btn.primary', { type: 'submit' }, 'Sign in')))));
    document.body.append(d);
    d.showModal();
    pw.input.focus();
  });
}
