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
  if (auth && platformSession.token()) headers.Authorization = `Bearer ${platformSession.token()}`;
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), 20000);
  signal?.addEventListener('abort', () => controller.abort(), { once: true });
  try {
    const response = await fetch(`${API_BASE_URL}${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body), credentials: 'omit', cache: 'no-store', redirect: 'error', referrerPolicy: 'no-referrer', signal: controller.signal });
    const isJson = (response.headers.get('content-type') || '').includes('json');
    const data = response.status === 204 || !isJson ? null : await response.json().catch(() => null);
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
  suspendedReason: str(pick(raw, 'suspensionReason', 'SuspensionReason')),
  revision: str(pick(raw, 'revision', 'Revision')),
});

export async function platformLogin({ email, password, mfaCode }) {
  const data = unwrap(await call('/api/platform/auth/login', { method: 'POST', auth: false, body: { email, password, ...(mfaCode ? { mfaCode } : {}) } })) || {};
  if (bool(pick(data, 'mfaRequired', 'MfaRequired'))) return { mfaRequired: true };
  const token = pick(data, 'accessToken', 'AccessToken', 'token', 'Token');
  if (!token) throw new Error('The platform login did not return a session.');
  platformSession.set(token);
  return { mfaRequired: false };
}
export async function platformMe() { const d = unwrap(await call('/api/platform/auth/me')) || {}; return { email: str(pick(d, 'email', 'Email')), name: str(pick(d, 'name', 'Name', 'displayName', 'DisplayName')), mfaEnabled: pick(d, 'mfaEnabled', 'MfaEnabled') === undefined ? null : bool(pick(d, 'mfaEnabled', 'MfaEnabled')) }; }
export async function platformLogout() { try { if (platformSession.isActive()) await call('/api/platform/auth/logout', { method: 'POST' }); } finally { platformSession.clear(); } }

export async function listOrganizations({ q = '', status = '', page = 1, pageSize = 25, signal } = {}) {
  const params = new URLSearchParams({ page: String(page), pageSize: String(pageSize) });
  if (q.trim()) params.set('q', q.trim());
  if (status) params.set('status', status);
  const payload = await call(`/api/platform/organizations?${params}`, { signal });
  const data = unwrap(payload) || {};
  const items = listOf(payload, 'organizations').map(normalizeOrg).filter((o) => o.id);
  return { items, total: num(pick(data, 'total', 'Total', 'totalCount', 'TotalCount'), items.length), pageSize: num(pick(data, 'pageSize', 'PageSize'), pageSize) };
}
export const getOrganization = async (companyId) => normalizeOrg(unwrap(await call(`/api/platform/organizations/${encodeURIComponent(companyId)}`)));
export const setOrganizationStatus = (companyId, { status, reason, revision }) => call(`/api/platform/organizations/${encodeURIComponent(companyId)}/status`, { method: 'PUT', body: { status, reason, revision: revision || undefined } });
export async function listPlatformAudit({ companyId = '', cursor = '', limit = 30 } = {}) {
  const params = new URLSearchParams({ limit: String(limit) });
  if (companyId) params.set('companyId', companyId);
  if (cursor) params.set('cursor', cursor);
  const payload = await call(`/api/platform/audit?${params}`);
  const data = unwrap(payload) || {};
  return { items: listOf(payload, 'entries').map((r) => ({ id: str(pick(r, 'id', 'Id')), action: str(pick(r, 'action', 'Action', 'operation', 'Operation')), actor: str(pick(r, 'actor', 'Actor', 'adminEmail', 'AdminEmail')), target: str(pick(r, 'target', 'Target', 'companyId', 'CompanyId')), at: str(pick(r, 'occurredAtUtc', 'OccurredAtUtc', 'at', 'At')), detail: str(pick(r, 'detail', 'Detail', 'reason', 'Reason')) })), nextCursor: str(pick(data, 'nextCursor', 'NextCursor')) || null };
}
