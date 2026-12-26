import { API_BASE_URL, ENDPOINTS, NEEDS_NGROK_HEADER } from '../config/api.js';
import { tokenStore } from './tokenStore.js';
import { sessionScope, StaleSessionError } from '../lib/sessionScope.js';

const TIMEOUT_MS = 20000;

export class HttpError extends Error {
  constructor(status, data, headers) {
    super(typeof data === 'object' && data ? (data.detail || data.message || data.title || `HTTP ${status}`) : `HTTP ${status}`);
    this.name = 'HttpError';
    this.status = status;
    this.data = data;
    this.headers = headers;
  }
}

function buildHeaders({ auth, body, accept }) {
  const headers = {
    Accept: accept || 'application/json, text/plain;q=0.9, */*;q=0.8',
    'X-Requested-With': 'XMLHttpRequest', // CSRF defence-in-depth: forces a CORS preflight for cross-site callers
  };
  if (NEEDS_NGROK_HEADER) headers['ngrok-skip-browser-warning'] = 'true';
  const isForm = typeof FormData !== 'undefined' && body instanceof FormData;
  if (body !== undefined && !isForm) headers['Content-Type'] = 'application/json';
  const token = tokenStore.get();
  if (auth && token) headers.Authorization = `Bearer ${token}`;
  return headers;
}

/** Combines the caller's signal, the timeout and the session scope into one AbortController. */
function createScopedController(signal, timeoutMs) {
  const controller = new AbortController();
  const untrack = sessionScope.track(controller);
  const timer = window.setTimeout(() => controller.abort(new DOMException('Request timed out', 'TimeoutError')), timeoutMs);
  const onCallerAbort = () => controller.abort(signal?.reason);
  signal?.addEventListener('abort', onCallerAbort, { once: true });
  if (signal?.aborted) onCallerAbort();
  const dispose = () => {
    window.clearTimeout(timer);
    signal?.removeEventListener('abort', onCallerAbort);
    untrack();
  };
  return { controller, dispose };
}

function abortReason(controller, fallback) {
  const reason = controller.signal.reason;
  return reason instanceof Error || reason instanceof DOMException ? reason : fallback;
}

function looksLikeHtml(contentType, body = '') {
  return /text\/html|application\/xhtml\+xml/i.test(contentType)
    || /^\s*(?:<!doctype\s+html|<html[\s>])/i.test(String(body).slice(0, 500));
}

async function parseBody(response) {
  const contentType = response.headers.get('content-type') || '';
  if (contentType.includes('json')) {
    try { return await response.json(); }
    catch { throw new HttpError(response.status, { message: 'The API returned an invalid JSON response.' }, response.headers); }
  }
  // A gateway/interstitial can return HTTP 200 with HTML. Never treat that as a successful API response.
  const text = await response.text().catch(() => '');
  if (looksLikeHtml(contentType, text)) {
    throw new HttpError(response.status, { message: 'The server returned an HTML gateway page instead of the expected API response. Check the API origin and ngrok gateway configuration.' }, response.headers);
  }
  // OAuth connect endpoints may intentionally return a plain-text URL.
  return text || null;
}


async function send(path, { method = 'GET', body, auth = true, signal, timeoutMs = TIMEOUT_MS, headers: extraHeaders } = {}) {
  const startedInEpoch = sessionScope.epoch();
  const { controller, dispose } = createScopedController(signal, timeoutMs);
  const isForm = typeof FormData !== 'undefined' && body instanceof FormData;

  try {
    let response;
    try {
      response = await fetch(`${API_BASE_URL}${path}`, {
        method,
        headers: { ...buildHeaders({ auth, body }), ...(extraHeaders || {}) },
        body: body === undefined ? undefined : isForm ? body : JSON.stringify(body),
        credentials: 'omit', // the API uses bearer tokens, not cookies: ambient cookies must never authenticate a request
        cache: 'no-store',
        redirect: 'error',
        referrerPolicy: 'no-referrer',
        signal: controller.signal,
      });
    } catch (error) {
      if (controller.signal.aborted) throw abortReason(controller, error);
      throw error;
    }

    const data = response.status === 204 ? null : await parseBody(response);
    // A response that finished after logout / account switch / permission change is never delivered.
    if (!sessionScope.isCurrent(startedInEpoch)) throw new StaleSessionError();

    if (!response.ok) {
      // A 403 can mean the effective permissions changed; GET /api/permissions/me itself is excluded to avoid a loop.
      if (response.status === 403 && auth && !path.startsWith('/api/permissions/me')) window.dispatchEvent(new Event('st:permissions-stale'));
      throw new HttpError(response.status, data, response.headers);
    }
    return data;
  } finally {
    dispose();
  }
}

function unwrapTokens(response) {
  let data = response;
  for (let depth = 0; depth < 5 && data && typeof data === 'object' && !Array.isArray(data); depth += 1) {
    const nested = data.data ?? data.Data ?? data.result ?? data.Result ?? data.value ?? data.Value;
    if (!nested || typeof nested !== 'object') break;
    data = nested;
  }
  return {
    accessToken: data?.accessToken ?? data?.AccessToken,
    refreshToken: data?.refreshToken ?? data?.RefreshToken,
  };
}

let refreshing = null;
/** Single-flight refresh. Tokens are only stored if the session did not change while the call was running. */
export function refreshSession() {
  if (!refreshing) {
    const refreshToken = tokenStore.getRefresh();
    if (!refreshToken) return Promise.reject(new HttpError(401, { message: 'No refresh token is available.' }, null));
    const epoch = sessionScope.epoch();
    refreshing = send(ENDPOINTS.refresh, { method: 'POST', auth: false, body: { refreshToken } })
      .then((response) => {
        const { accessToken, refreshToken: nextRefreshToken } = unwrapTokens(response);
        if (!accessToken || !nextRefreshToken) throw new Error('The refresh endpoint returned an incomplete token response.');
        if (!sessionScope.isCurrent(epoch)) throw new StaleSessionError();
        tokenStore.setPair({ accessToken, refreshToken: nextRefreshToken });
        window.dispatchEvent(new CustomEvent('st:token-refreshed'));
        return { accessToken, refreshToken: nextRefreshToken };
      })
      .finally(() => { refreshing = null; });
  }
  return refreshing;
}

const isAuthRejection = (error) => error instanceof HttpError && (error.status === 400 || error.status === 401 || error.status === 403);

function expireSession(reason = 'expired') {
  tokenStore.clear();
  sessionScope.reset(reason);
  window.dispatchEvent(new Event('auth:expired'));
}

export async function request(path, options = {}) {
  try {
    return await send(path, options);
  } catch (error) {
    const canRetry = error instanceof HttpError && error.status === 401 && options.auth !== false && options.retryOn401 !== false;
    if (!canRetry) throw error;
    try {
      await refreshSession();
    } catch (refreshError) {
      // Only a definitive rejection ends the session. A network failure keeps the tokens so a flaky link does not log people out.
      if (isAuthRejection(refreshError)) expireSession('refresh-rejected');
      throw refreshError instanceof HttpError ? refreshError : error;
    }
    return send(path, options);
  }
}

/**
 * Authenticated streaming fetch (SSE). Returns the raw Response once headers arrive; the caller reads response.body.
 * The caller's signal and the session scope both abort the stream. One 401 refresh is attempted before the stream starts.
 */
export async function openStream(path, { method = 'POST', body, signal, accept = 'text/event-stream' } = {}) {
  const startedInEpoch = sessionScope.epoch();
  const controller = new AbortController();
  const untrack = sessionScope.track(controller);
  const onCallerAbort = () => controller.abort(signal?.reason);
  signal?.addEventListener('abort', onCallerAbort, { once: true });
  if (signal?.aborted) onCallerAbort();
  const cleanup = () => { signal?.removeEventListener('abort', onCallerAbort); untrack(); };

  const attempt = () => fetch(`${API_BASE_URL}${path}`, {
    method,
    headers: buildHeaders({ auth: true, body, accept }),
    body: body === undefined ? undefined : JSON.stringify(body),
    credentials: 'omit', cache: 'no-store', redirect: 'error', referrerPolicy: 'no-referrer', signal: controller.signal,
  });

  try {
    let response = await attempt();
    if (response.status === 401) {
      try { await refreshSession(); } catch (error) { if (isAuthRejection(error)) expireSession('refresh-rejected'); throw error; }
      response = await attempt();
    }
    if (!sessionScope.isCurrent(startedInEpoch)) { controller.abort(); throw new StaleSessionError(); }
    if (response.ok && !String(response.headers.get('content-type') || '').toLowerCase().includes('text/event-stream')) {
      await parseBody(response);
      throw new HttpError(response.status, { message: 'The server did not return an SSE stream.' }, response.headers);
    }
    if (!response.ok) {
      const data = await parseBody(response);
      if (response.status === 403) window.dispatchEvent(new Event('st:permissions-stale'));
      throw new HttpError(response.status, data, response.headers);
    }
    return { response, release: cleanup, abort: () => controller.abort() };
  } catch (error) {
    cleanup();
    throw error;
  }
}

/** Binary download with the same auth/refresh behaviour. Returns a Blob. */
export async function downloadBlob(path, { accept = '*/*', signal } = {}) {
  const startedInEpoch = sessionScope.epoch();
  const { controller, dispose } = createScopedController(signal, 60000);
  const attempt = () => fetch(`${API_BASE_URL}${path}`, {
    headers: buildHeaders({ auth: true, accept }), credentials: 'omit', cache: 'no-store', redirect: 'error', referrerPolicy: 'no-referrer', signal: controller.signal,
  });
  try {
    let response = await attempt();
    if (response.status === 401) { await refreshSession(); response = await attempt(); }
    if (!sessionScope.isCurrent(startedInEpoch)) throw new StaleSessionError();
    if (!response.ok) throw new HttpError(response.status, await parseBody(response), response.headers);
    const contentType = response.headers.get('content-type') || '';
    if (looksLikeHtml(contentType, await response.clone().text().catch(() => ''))) {
      throw new HttpError(response.status, { message: 'The server returned an HTML gateway page instead of the requested file.' }, response.headers);
    }
    const blob = await response.blob();
    if (!blob.size) throw new Error('The server returned an empty file.');
    return blob;
  } finally { dispose(); }
}

export const getAccessToken = () => tokenStore.get() || '';
