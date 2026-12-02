import { API_BASE_URL, ENDPOINTS } from '../config/api.js';
import { tokenStore } from './tokenStore.js';

const TIMEOUT_MS = 20000;

export class HttpError extends Error {
  constructor(status, data, headers) {
    super(data?.detail || data?.message || data?.title || `HTTP ${status}`);
    this.name = 'HttpError';
    this.status = status;
    this.data = data;
    this.headers = headers;
  }
}

async function send(path, { method = 'GET', body, auth = true, signal, timeoutMs = TIMEOUT_MS, retryOn401 = true } = {}) {
  // An empty API_BASE_URL is intentional in production: fetch('/api/...')
  // reaches the shared domain root, independently of the React '/web/' mount.

  const controller = new AbortController();
  const abortFromCaller = () => controller.abort(signal?.reason);
  const timer = window.setTimeout(() => controller.abort(new DOMException('Request timed out', 'TimeoutError')), timeoutMs);
  signal?.addEventListener('abort', abortFromCaller, { once: true });
  if (signal?.aborted) abortFromCaller();

  // Match the Flutter client: ngrok's browser interstitial must not be returned
  // as the API payload when an OAuth authorization URL is requested.
  const headers = {
    Accept: 'application/json, text/plain;q=0.9, */*;q=0.8',
    'X-Requested-With': 'XMLHttpRequest',
    'ngrok-skip-browser-warning': 'true',
  };
  const isForm = typeof FormData !== 'undefined' && body instanceof FormData;
  // For multipart bodies the browser must set Content-Type (with the boundary) itself.
  if (body !== undefined && !isForm) headers['Content-Type'] = 'application/json';
  const token = tokenStore.get();
  if (auth && token) headers.Authorization = `Bearer ${token}`;

  try {
    const response = await fetch(`${API_BASE_URL}${path}`, {
      method,
      headers,
      body: body === undefined ? undefined : isForm ? body : JSON.stringify(body),
      // The current API returns refresh tokens in JSON, not cookies. Omitting credentials
      // also matches the API's non-credentialed CORS policy.
      credentials: 'omit',
      cache: 'no-store',
      redirect: 'error',
      signal: controller.signal,
    });

    if (response.status === 204) return null;
    const contentType = response.headers.get('content-type') || '';
    let data = null;
    if (contentType.includes('json')) data = await response.json().catch(() => null);
    else {
      // OAuth connect endpoints may intentionally return a plain-text URL.
      // Preserve the string instead of wrapping it in { message }, otherwise
      // the integration layer cannot navigate to the authorization page.
      const text = await response.text().catch(() => '');
      data = text || null;
    }
    if (!response.ok) {
      // A 403 can mean the effective permissions changed since the last snapshot; GET /api/permissions/me itself is excluded to avoid a loop.
      if (response.status === 403 && !path.startsWith('/api/permissions/me')) window.dispatchEvent(new Event('st:permissions-stale'));
      throw new HttpError(response.status, data, response.headers);
    }
    return data;
  } finally {
    window.clearTimeout(timer);
    signal?.removeEventListener('abort', abortFromCaller);
  }
}

let refreshing = null;
export function refreshSession() {
  if (!refreshing) {
    const refreshToken = tokenStore.getRefresh();
    if (!refreshToken) return Promise.reject(new HttpError(401, { message: 'No refresh token is available.' }, null));
    refreshing = send(ENDPOINTS.refresh, {
      method: 'POST',
      auth: false,
      body: { refreshToken },
    }).then((response) => {
      let data = response;
      for (let depth = 0; depth < 5 && data && typeof data === 'object' && !Array.isArray(data); depth += 1) {
        const nested = data.data ?? data.Data ?? data.result ?? data.Result ?? data.value ?? data.Value;
        if (!nested || typeof nested !== 'object') break;
        data = nested;
      }
      const accessToken = data?.accessToken ?? data?.AccessToken;
      const nextRefreshToken = data?.refreshToken ?? data?.RefreshToken;
      if (!accessToken || !nextRefreshToken) throw new Error('The refresh endpoint returned an incomplete token response.');
      tokenStore.setPair({ accessToken, refreshToken: nextRefreshToken });
      return { accessToken, refreshToken: nextRefreshToken };
    }).finally(() => { refreshing = null; });
  }
  return refreshing;
}

export async function request(path, options = {}) {
  try {
    return await send(path, options);
  } catch (error) {
    if (error instanceof HttpError && error.status === 401 && options.auth !== false && options.retryOn401 !== false) {
      try {
        await refreshSession();
      } catch (refreshError) {
        tokenStore.clear();
        window.dispatchEvent(new Event('auth:expired'));
        throw refreshError instanceof HttpError ? refreshError : error;
      }
      return send(path, options);
    }
    throw error;
  }
}
