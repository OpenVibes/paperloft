// Talks to the server. The browser holds an HttpOnly session cookie, so no token is ever in reach
// of a script; writes carry the X-Paperloft header, which pages of other apps cannot send.

export class ApiError extends Error {
  constructor(status, code, message) { super(message); this.status = status; this.code = code; }
  get offline() { return this.status === 0 || (this.status >= 502 && this.status <= 504 && this.code === 'internal'); }
  get signedOut() { return this.status === 401 && this.code !== 'invalid_credentials'; }
}

let onSignedOut = () => {};
export const whenSignedOut = (fn) => { onSignedOut = fn; };

export async function api(method, path, body, { signal, form } = {}) {
  let res;
  try {
    res = await fetch(`/api/v1${path}`, {
      method,
      signal,
      credentials: 'same-origin',
      headers: { 'X-Paperloft': '1', ...(body !== undefined && !form ? { 'Content-Type': 'application/json' } : {}) },
      body: form ? body : body === undefined ? undefined : JSON.stringify(body),
    });
  } catch (e) {
    if (e.name === 'AbortError') throw e;
    throw new ApiError(0, 'offline', 'The server can’t be reached. Check that Tailscale is on.');
  }
  if (res.status === 204) return null;
  const data = await res.json().catch(() => null);
  if (res.ok) return data;
  const err = new ApiError(res.status, data?.error?.code ?? 'internal', data?.error?.message ?? `The server answered ${res.status}.`);
  if (err.signedOut) onSignedOut(err);
  throw err;
}

export const get = (path, o) => api('GET', path, undefined, o);
export const post = (path, body = {}, o) => api('POST', path, body, o);
export const put = (path, body, o) => api('PUT', path, body, o);
export const patch = (path, body, o) => api('PATCH', path, body, o);
export const del = (path, o) => api('DELETE', path, undefined, o);

export async function upload(file) {
  const form = new FormData();
  form.append('file', file, file.name || 'picture.png');
  return (await api('POST', '/files', form, { form: true })).file;
}

export async function importText(file) {
  const form = new FormData();
  form.append('file', file, file.name || 'scan.png');
  return api('POST', '/import/text', form, { form: true });
}

/** What the device list calls this browser. */
export function deviceName() {
  const ua = navigator.userAgent;
  const browser = /Edg\//.test(ua) ? 'Edge' : /OPR\//.test(ua) ? 'Opera' : /Firefox|FxiOS/.test(ua) ? 'Firefox'
    : /Chrome|CriOS/.test(ua) ? 'Chrome' : /Safari/.test(ua) ? 'Safari' : 'Browser';
  const touchMac = /Macintosh/.test(ua) && navigator.maxTouchPoints > 1;
  const os = /iPhone/.test(ua) ? 'iPhone' : /iPad/.test(ua) || touchMac ? 'iPad' : /Android/.test(ua) ? 'Android'
    : /Macintosh/.test(ua) ? 'Mac' : /Windows/.test(ua) ? 'Windows' : /Linux/.test(ua) ? 'Linux' : '';
  return os ? `${browser} on ${os}` : browser;
}
