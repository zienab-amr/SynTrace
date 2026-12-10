import { request } from './apiClient.js';

const unwrap = (payload) => {
  let data = payload;
  for (let depth = 0; depth < 4 && data && typeof data === 'object' && !Array.isArray(data); depth += 1) {
    const nested = data.data ?? data.Data ?? data.result ?? data.Result;
    if (!nested || typeof nested !== 'object') break;
    data = nested;
  }
  return data;
};
const pick = (record, ...keys) => keys.map((key) => record?.[key]).find((value) => value !== undefined && value !== null);
const keyOf = (item) => (typeof item === 'string' ? item : pick(item, 'key', 'Key', 'permission', 'Permission', 'name', 'Name'));

// GET /api/permissions/me — effective permissions from every role assigned to the employee.
export async function getMyPermissions() {
  const data = unwrap(await request('/api/permissions/me')) || {};
  const roles = pick(data, 'roles', 'Roles') || [];
  return {
    companyId: pick(data, 'companyId', 'CompanyId') ?? '',
    employeeId: pick(data, 'employeeId', 'EmployeeId') ?? '',
    // Informational only (display / "you are the organization manager" hints). Never used for access decisions.
    isOrganizationManager: Boolean(pick(data, 'isCompanyAdmin', 'IsCompanyAdmin', 'isOrganizationManager', 'IsOrganizationManager')),
    roles: roles.map((role) => ({ id: String(pick(role, 'id', 'Id') ?? ''), name: pick(role, 'name', 'Name') ?? '' })),
    permissions: (pick(data, 'permissions', 'Permissions') || []).map(keyOf).filter(Boolean),
    // Permissions this caller may delegate to a role (server-computed). Empty when the backend does not send it.
    delegatable: (pick(data, 'delegatablePermissions', 'DelegatablePermissions', 'delegatable', 'Delegatable') || []).map(keyOf).filter(Boolean),
    revision: String(pick(data, 'revision', 'Revision') ?? ''),
  };
}

// GET /api/permissions/catalog — permissions grouped by module. Tolerates an array of modules, a
// { modules: [...] } wrapper, or a flat list that carries a module field.
export async function getPermissionCatalog() {
  const raw = unwrap(await request('/api/permissions/catalog'));
  const list = Array.isArray(raw) ? raw : pick(raw, 'modules', 'Modules', 'groups', 'Groups', 'items', 'Items') || [];
  const modules = new Map();
  const add = (moduleName, permission) => {
    const key = keyOf(permission);
    if (!key) return;
    const name = moduleName || String(key).split('.')[0];
    if (!modules.has(name)) modules.set(name, []);
    // `delegatable` (current contract) supersedes the older `assignable`. When neither is sent the permission is
    // treated as NOT delegatable: an unknown permission must never become grantable by default.
    const delegatable = pick(permission, 'delegatable', 'Delegatable', 'assignable', 'Assignable');
    modules.get(name).push({
      key,
      label: (typeof permission === 'object' && pick(permission, 'label', 'Label', 'displayName', 'DisplayName', 'description', 'Description')) || key,
      assignable: delegatable === undefined ? false : Boolean(delegatable),
    });
  };
  list.forEach((entry) => {
    const nested = entry && typeof entry === 'object' ? pick(entry, 'permissions', 'Permissions') : null;
    if (Array.isArray(nested)) nested.forEach((permission) => add(pick(entry, 'module', 'Module', 'name', 'Name'), permission));
    else add(pick(entry, 'module', 'Module'), entry);
  });
  return [...modules.entries()].map(([module, permissions]) => ({ module, permissions }));
}

// GET /api/roles/{roleId}/permissions → { roleId, roleName, permissions, revision }
export async function getRolePermissions(roleId) {
  const data = unwrap(await request(`/api/roles/${encodeURIComponent(roleId)}/permissions`)) || {};
  return {
    roleId: String(pick(data, 'roleId', 'RoleId') ?? roleId),
    roleName: pick(data, 'roleName', 'RoleName') ?? '',
    permissions: (pick(data, 'permissions', 'Permissions') || []).map(keyOf).filter(Boolean),
    revision: String(pick(data, 'revision', 'Revision') ?? ''),
  };
}

// PUT /api/roles/{roleId}/permissions. Module mode edits one module; Full replaces everything (no module sent).
export function saveRolePermissions(roleId, { mode = 'Module', module, permissions, revision }) {
  const body = mode === 'Full' ? { mode: 'Full', permissions, revision } : { mode: 'Module', module, permissions, revision };
  return request(`/api/roles/${encodeURIComponent(roleId)}/permissions`, { method: 'PUT', body });
}

// GET /api/roles/{roleId}/permission-defaults — optional: suggested additions an admin may accept.
export async function getRolePermissionDefaults(roleId) {
  const data = unwrap(await request(`/api/roles/${encodeURIComponent(roleId)}/permission-defaults`)) || {};
  return {
    currentPermissions: (pick(data, 'currentPermissions', 'CurrentPermissions') || []).map(keyOf).filter(Boolean),
    suggestedAdditions: (pick(data, 'suggestedAdditions', 'SuggestedAdditions') || []).map(keyOf).filter(Boolean),
    revision: String(pick(data, 'revision', 'Revision') ?? ''),
    requiresExplicitApproval: Boolean(pick(data, 'requiresExplicitApproval', 'RequiresExplicitApproval')),
  };
}

// GET /api/audit — newest first; `nextBeforeId` continues the listing. New fields are null on older records.
export async function getAuditPage({ beforeId = null, limit = 30 } = {}) {
  const query = new URLSearchParams({ limit: String(limit) });
  if (beforeId !== null && beforeId !== undefined) query.set('beforeId', String(beforeId));
  const data = unwrap(await request(`/api/audit?${query}`)) || {};
  const items = pick(data, 'items', 'Items') || [];
  const next = pick(data, 'nextBeforeId', 'NextBeforeId');
  return {
    items: items.map((entry) => ({
      id: pick(entry, 'id', 'Id'),
      employeeId: pick(entry, 'employeeId', 'EmployeeId') ?? null,
      operation: pick(entry, 'operation', 'Operation') ?? '',
      statusCode: pick(entry, 'statusCode', 'StatusCode') ?? null,
      occurredAtUtc: pick(entry, 'occurredAtUtc', 'OccurredAtUtc') ?? null,
      targetType: pick(entry, 'targetType', 'TargetType') ?? null,
      targetId: pick(entry, 'targetId', 'TargetId') ?? null,
      details: pick(entry, 'details', 'Details') ?? null,
    })),
    nextBeforeId: next === undefined || next === null ? null : next,
  };
}
