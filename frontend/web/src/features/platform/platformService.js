import { API_BASE_URL, NEEDS_NGROK_HEADER } from '../../config/api.js';
import { HttpError } from '../../services/apiClient.js';
import { bool, listOf, num, pick, str, unwrap } from '../../lib/unwrap.js';
import { platformSession } from './platformSession.js';

// Dedicated client for /api/platform/*. It never reads or writes the employee tokenStore, and the employee client
// never attaches the platform token, so the two sessions cannot be mixed.
async function call(path, { method = 'GET', body, auth = true, signal } = {}) {
  const startedIn = platformSession.epoch();
  const headers = { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' };
  if (NEEDS_NGROK_HEADER) headers['ngrok-skip-browser-warning'] = 'true';
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  headers['X-SynTrace-Platform'] = '1';
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), 20000);
  signal?.addEventListener('abort', () => controller.abort(), { once: true });
  try {
    const response = await fetch(`${API_BASE_URL}${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body), credentials: 'include', cache: 'no-store', redirect: 'error', referrerPolicy: 'no-referrer', signal: controller.signal });
    const contentType = response.headers.get('content-type') || '';
    const isJson = contentType.toLowerCase().includes('json');
    let data = null;
    if (response.status !== 204 && isJson) {
      try { data = await response.json(); }
      catch { throw new HttpError(response.status, { message: 'The platform API returned invalid JSON.' }, response.headers); }
    } else if (response.status !== 204) {
      const bodyText = await response.text().catch(() => '');
      const isHtml = /text\/html|application\/xhtml\+xml/i.test(contentType)
        || /^\s*(?:<!doctype\s+html|<html[\s>])/i.test(bodyText.slice(0, 500));
      if (isHtml || response.ok) {
        throw new HttpError(response.status >= 400 ? response.status : 502, {
          message: isHtml ? 'The platform API returned an HTML gateway page instead of JSON.' : 'The platform API returned an unexpected response format.',
        }, response.headers);
      }
    }
    if (auth && platformSession.epoch() !== startedIn) throw Object.assign(new Error('Platform session changed.'), { name: 'StaleSessionError' });
    if (response.status === 401 && auth) platformSession.clear(); // expired or revoked: back to the platform login
    if (!response.ok) throw new HttpError(response.status, data, response.headers);
    return data;
  } finally { window.clearTimeout(timer); }
}

const normalizeOrg = (raw = {}) => ({
  id: str(pick(raw, 'companyId', 'CompanyId', 'id', 'Id')),
  name: str(pick(raw, 'name', 'Name', 'companyName', 'CompanyName')),
  status: str(pick(raw, 'status', 'Status'), 'active').toLowerCase(),
  employees: num(pick(raw, 'employeeCount', 'EmployeeCount')),
  projects: num(pick(raw, 'projectCount', 'ProjectCount')),
  createdAt: str(pick(raw, 'createdAtUtc', 'CreatedAtUtc', 'createdAt', 'CreatedAt')),
  manager: str(pick(raw, 'managerEmail', 'ManagerEmail', 'ownerEmail', 'OwnerEmail')),
  hasCompanyJira: bool(pick(raw, 'hasCompanyJira', 'HasCompanyJira')),
  hasCompanyGitHub: bool(pick(raw, 'hasCompanyGitHub', 'HasCompanyGitHub')),
  jiraSyncStatus: str(pick(raw, 'jiraSyncStatus', 'JiraSyncStatus')),
  suspendedReason: str(pick(raw, 'suspensionReason', 'SuspensionReason')),
  revision: str(pick(raw, 'revision', 'Revision')),
});

export async function platformLogin({ operatorId, password, code }) {
  await call('/api/platform/auth/login', {
    method: 'POST', auth: false,
    body: { operatorId: operatorId.trim().toLowerCase(), password, code: String(code).trim() },
  });
  // The server sets an HttpOnly cookie. No bearer token is returned to JavaScript.
  platformSession.set();
  return { authenticated: true };
}
export async function platformMe() {
  const d = unwrap(await call('/api/platform/auth/me')) || {};
  return {
    operatorId: str(pick(d, 'operatorId', 'OperatorId')),
    role: str(pick(d, 'role', 'Role')),
    expiresAtUtc: str(pick(d, 'expiresAtUtc', 'ExpiresAtUtc')),
  };
}
export async function platformLogout() {
  try { if (platformSession.isActive()) await call('/api/platform/auth/logout', { method: 'POST' }); }
  finally { platformSession.clear(); }
}

export async function listOrganizations({ q = '', status = '', page = 1, pageSize = 25, signal } = {}) {
  const limit = Math.min(100, Math.max(1, Number(pageSize) || 25));
  const offset = Math.max(0, (Number(page) - 1) * limit);
  const params = new URLSearchParams({ offset: String(offset), limit: String(limit) });
  if (q.trim()) params.set('search', q.trim());
  if (status) params.set('status', status);
  const payload = await call(`/api/platform/organizations?${params}`, { signal });
  const data = unwrap(payload) || {};
  const items = listOf(payload, 'organizations').map(normalizeOrg).filter((o) => o.id);
  return { items, total: num(pick(data, 'totalCount', 'TotalCount'), items.length), offset: num(pick(data, 'offset', 'Offset'), offset), nextOffset: pick(data, 'nextOffset', 'NextOffset') ?? null, pageSize: num(pick(data, 'limit', 'Limit'), limit) };
}
export const getOrganization = async (companyId) => normalizeOrg(unwrap(await call(`/api/platform/organizations/${encodeURIComponent(companyId)}`)));
export const setOrganizationStatus = (companyId, { status, reason, revision }) => call(`/api/platform/organizations/${encodeURIComponent(companyId)}/status`, { method: 'PUT', body: { status, reason, revision, confirmCompanyId: companyId } });
export async function listPlatformAudit({ companyId = '', offset = 0, limit = 30 } = {}) {
  const params = new URLSearchParams({ offset: String(Math.max(0, Number(offset) || 0)), limit: String(Math.min(100, Math.max(1, Number(limit) || 30))) });
  if (companyId) params.set('companyId', companyId);
  const payload = unwrap(await call(`/api/platform/audit?${params}`)) || [];
  const items = (Array.isArray(payload) ? payload : listOf(payload, 'items')).map((raw) => ({
    id: str(pick(raw, 'id', 'Id')),
    action: str(pick(raw, 'operation', 'Operation', 'action', 'Action')),
    detail: str(pick(raw, 'reason', 'Reason', 'detail', 'Detail')),
    actor: str(pick(raw, 'operatorId', 'OperatorId', 'actor', 'Actor')),
    target: str(pick(raw, 'companyId', 'CompanyId', 'target', 'Target')),
    at: str(pick(raw, 'occurredAtUtc', 'OccurredAtUtc', 'at', 'At')),
  }));
  return { items, nextOffset: items.length === limit ? offset + items.length : null };
}
