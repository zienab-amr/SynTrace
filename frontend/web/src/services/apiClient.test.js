import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { request, HttpError } from './apiClient.js';
import { tokenStore } from './tokenStore.js';
import { sessionScope, StaleSessionError } from '../lib/sessionScope.js';

const json = (status, body, headers = {}) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });

describe('apiClient', () => {
  beforeEach(() => { tokenStore.clear(); tokenStore.setPair({ accessToken: 'a1', refreshToken: 'r1' }); });
  afterEach(() => { vi.unstubAllGlobals(); tokenStore.clear(); });

  it('sends bearer auth, never cookies, and no referrer', async () => {
    const fetchMock = vi.fn(async () => json(200, { ok: true }));
    vi.stubGlobal('fetch', fetchMock);
    await request('/api/x');
    const [, init] = fetchMock.mock.calls[0];
    expect(init.headers.Authorization).toBe('Bearer a1');
    expect(init.credentials).toBe('omit');
    expect(init.referrerPolicy).toBe('no-referrer');
    expect(init.headers['X-Requested-With']).toBe('XMLHttpRequest');
  });

  it('discards a response that arrives after the session was reset (stale-response protection)', async () => {
    let release;
    vi.stubGlobal('fetch', vi.fn(() => new Promise((resolve) => { release = () => resolve(json(200, { secret: 'org-A data' })); })));
    const pending = request('/api/projects');
    sessionScope.reset('account-switched');
    release();
    await expect(pending).rejects.toBeInstanceOf(Error);
    await expect(pending).rejects.toSatisfy((e) => e instanceof StaleSessionError || e?.name === 'StaleSessionError' || e?.name === 'AbortError');
  });

  it('refreshes once on 401 and retries the request', async () => {
    const calls = [];
    vi.stubGlobal('fetch', vi.fn(async (url) => {
      calls.push(String(url));
      if (String(url).endsWith('/api/refresh') || /refresh/i.test(String(url))) return json(200, { accessToken: 'a2', refreshToken: 'r2' });
      return calls.filter((c) => c.endsWith('/api/data')).length === 1 ? json(401, {}) : json(200, { ok: 1 });
    }));
    await expect(request('/api/data')).resolves.toEqual({ ok: 1 });
    expect(tokenStore.get()).toBe('a2');
  });

  it('does not log the user out when the refresh fails because of a network error', async () => {
    vi.stubGlobal('fetch', vi.fn(async (url) => { if (/refresh/i.test(String(url))) throw new TypeError('offline'); return json(401, {}); }));
    await expect(request('/api/data')).rejects.toBeDefined();
    expect(tokenStore.getRefresh()).toBe('r1');
  });

  it('ends the session when the refresh token is rejected', async () => {
    const expired = vi.fn();
    window.addEventListener('auth:expired', expired);
    vi.stubGlobal('fetch', vi.fn(async (url) => (/refresh/i.test(String(url)) ? json(401, {}) : json(401, {}))));
    await expect(request('/api/data')).rejects.toBeInstanceOf(HttpError);
    expect(expired).toHaveBeenCalled();
    expect(tokenStore.get()).toBeNull();
    window.removeEventListener('auth:expired', expired);
  });

  it('signals permission staleness on 403 (not for the permissions endpoint itself)', async () => {
    const stale = vi.fn();
    window.addEventListener('st:permissions-stale', stale);
    vi.stubGlobal('fetch', vi.fn(async () => json(403, { message: 'no' })));
    await expect(request('/api/roles')).rejects.toMatchObject({ status: 403 });
    expect(stale).toHaveBeenCalledTimes(1);
    await expect(request('/api/permissions/me')).rejects.toMatchObject({ status: 403 });
    expect(stale).toHaveBeenCalledTimes(1);
    window.removeEventListener('st:permissions-stale', stale);
  });
});

it('rejects an HTTP 200 HTML gateway page instead of treating it as API success', async () => {
  vi.stubGlobal('fetch', vi.fn(async () => new Response('<!doctype html><html><body>ERR_NGROK_6024</body></html>', {
    status: 200,
    headers: { 'content-type': 'text/html; charset=utf-8' },
  })));
  await expect(request('/api/Employee/me', { retryOn401: false })).rejects.toMatchObject({
    status: 200,
    message: expect.stringContaining('HTML gateway page'),
  });
});
