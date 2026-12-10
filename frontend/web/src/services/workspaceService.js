import { ENDPOINTS } from '../config/api.js';
import { request } from './apiClient.js';

function unwrapPayload(value) {
  let current = value;
  for (let depth = 0; depth < 3; depth += 1) {
    if (!current || typeof current !== 'object' || Array.isArray(current)) break;
    const nested = current.data ?? current.result ?? current.payload;
    if (!nested || nested === current) break;
    current = nested;
  }
  return current;
}

function unwrapArray(value) {
  const current = unwrapPayload(value);
  if (Array.isArray(current)) return current;
  for (const key of ['items', 'results', 'projects', 'clients', 'employees', 'knowledgeSources', 'sources', 'sites']) {
    if (Array.isArray(current?.[key])) return current[key];
  }
  return [];
}

function statusOf(result) {
  return result.status === 'fulfilled' ? 'Available' : 'Unavailable';
}

function errorOf(result) {
  return result.status === 'rejected'
    ? (result.reason?.data?.detail || result.reason?.data?.message || result.reason?.message || 'Request failed')
    : '';
}


// The backend project list (GET /api/projects) returns at most 100 rows per `offset` page and does not
// include the lifecycle status; GET /api/projects/{id} does. Page through the list, then enrich each row.
const PROJECT_PAGE_SIZE = 100;
const PROJECT_DETAIL_CONCURRENCY = 6;

async function loadAllProjects() {
  const all = [];
  for (let offset = 0; offset < 10000; offset += PROJECT_PAGE_SIZE) {
    const page = unwrapArray(await request(`${ENDPOINTS.projects}?offset=${offset}`));
    all.push(...page);
    if (page.length < PROJECT_PAGE_SIZE) break;
  }
  const enriched = [...all];
  for (let i = 0; i < all.length; i += PROJECT_DETAIL_CONCURRENCY) {
    const batch = all.slice(i, i + PROJECT_DETAIL_CONCURRENCY);
    const details = await Promise.allSettled(batch.map((project) => {
      const id = project?.projectId ?? project?.ProjectId;
      return id ? request(ENDPOINTS.project(id)) : Promise.reject(new Error('missing id'));
    }));
    details.forEach((result, index) => {
      if (result.status !== 'fulfilled') return;
      const detail = unwrapPayload(result.value) || {};
      enriched[i + index] = { ...batch[index], status: detail.status ?? detail.Status, description: detail.description ?? batch[index].description };
    });
  }
  return enriched;
}

export const KNOWLEDGE_SNAPSHOT_CAP = 1000;
async function loadKnowledgeSnapshot() {
  const all = [];
  for (let skip = 0; skip < KNOWLEDGE_SNAPSHOT_CAP; skip += 100) {
    const page = unwrapArray(await request(`${ENDPOINTS.knowledgeSources}?skip=${skip}&take=100`));
    all.push(...page);
    if (page.length < 100) break;
  }
  return all;
}

export async function getWorkspaceSnapshot() {
  const results = await Promise.allSettled([
    loadAllProjects(),
    request(ENDPOINTS.clients),
    request(ENDPOINTS.employees),
    loadKnowledgeSnapshot(),
    request(ENDPOINTS.jiraSyncStatus),
    request(ENDPOINTS.githubCompany),
    request(ENDPOINTS.identitiesMe),
  ]);

  const [projectsResult, clientsResult, employeesResult, sourcesResult, jiraResult, githubResult, identitiesResult] = results;
  const projects = projectsResult.status === 'fulfilled' ? unwrapArray(projectsResult.value) : [];
  const clients = clientsResult.status === 'fulfilled' ? unwrapArray(clientsResult.value) : [];
  const employees = employeesResult.status === 'fulfilled' ? unwrapArray(employeesResult.value) : [];
  const knowledgeSources = sourcesResult.status === 'fulfilled' ? unwrapArray(sourcesResult.value) : [];

  let jiraStatus;
  let jiraState;
  if (jiraResult.status === 'fulfilled') {
    const status = unwrapPayload(jiraResult.value) || {};
    jiraStatus = { ...status, connected: typeof status.connected === 'boolean' ? status.connected : true };
    jiraState = jiraStatus.connected ? 'Connected' : 'Not connected';
  } else if (jiraResult.reason?.status === 404) {
    jiraStatus = { connected: false, syncStatus: 'NotConnected' };
    jiraState = 'Not connected';
  } else if (jiraResult.reason?.status === 403) {
    jiraStatus = { connected: null, error: 'Jira connection status is restricted by your organization’s permissions.' };
    jiraState = 'Restricted';
  } else {
    jiraStatus = { connected: null, error: errorOf(jiraResult) || 'Jira status unavailable' };
    jiraState = 'Unavailable';
  }

  let githubStatus;
  let githubState;
  if (githubResult.status === 'fulfilled') {
    const status = unwrapPayload(githubResult.value) || {};
    githubStatus = { ...status, connected: Boolean(status.connected), suspended: Boolean(status.suspended) };
    githubState = githubStatus.suspended ? 'Suspended' : githubStatus.connected ? 'Connected' : 'Not connected';
  } else if (githubResult.reason?.status === 404) {
    githubStatus = { connected: false, suspended: false };
    githubState = 'Not connected';
  } else if (githubResult.reason?.status === 403) {
    githubStatus = { connected: null, error: 'GitHub connection status is restricted by your organization’s permissions.' };
    githubState = 'Restricted';
  } else {
    githubStatus = { connected: null, error: errorOf(githubResult) || 'GitHub status unavailable' };
    githubState = 'Unavailable';
  }

  const identities = identitiesResult.status === 'fulfilled' ? unwrapPayload(identitiesResult.value) : null;

  const resourceStates = {
    projects: statusOf(projectsResult),
    clients: statusOf(clientsResult),
    employees: statusOf(employeesResult),
    knowledge: statusOf(sourcesResult),
    jira: jiraState,
    github: githubState,
  };
  const resourceErrors = {
    projects: errorOf(projectsResult),
    clients: errorOf(clientsResult),
    employees: errorOf(employeesResult),
    knowledge: errorOf(sourcesResult),
  };
  const failures = Object.entries(resourceErrors)
    .filter(([, message]) => Boolean(message))
    .map(([resource, message]) => `${resource}: ${message}`);

  return { projects, clients, employees, knowledgeSources, jiraStatus, githubStatus, personalIdentities: identities, resourceStates, resourceErrors, failures };
}

export async function connectJira() { return unwrapPayload(await request(ENDPOINTS.jiraConnect)); }
export async function connectPersonalJira() { return unwrapPayload(await request(ENDPOINTS.jiraEmployeeConnect)); }
export async function disconnectPersonalJira() { return request(ENDPOINTS.jiraEmployeeDisconnect, { method: 'DELETE' }); }
export async function connectPersonalGitHub() { return unwrapPayload(await request(ENDPOINTS.githubEmployeeConnect)); }
export async function disconnectPersonalGitHub() { return request(ENDPOINTS.githubEmployeeDisconnect, { method: 'DELETE' }); }
export async function getPersonalIdentities() { return unwrapPayload(await request(ENDPOINTS.identitiesMe)); }

export async function getPendingJiraSites(pendingId) {
  const query = new URLSearchParams({ pendingId });
  return unwrapArray(await request(`${ENDPOINTS.jiraPendingSites}?${query.toString()}`));
}

export function completeJiraConnection(pendingId, cloudId) {
  return request(ENDPOINTS.jiraComplete, {
    method: 'POST',
    body: { pendingId, cloudId },
  });
}

export function startJiraSync() {
  return request(ENDPOINTS.jiraSync, { method: 'POST' });
}

export function createProject(payload) {
  return request(ENDPOINTS.projects, { method: 'POST', body: payload });
}

export function createClient(payload) {
  return request(ENDPOINTS.clients, { method: 'POST', body: payload });
}

export function updateClient(clientId, payload) {
  if (!clientId) throw new Error('A client ID is required to update a client.');
  return request(`${ENDPOINTS.clients}/${encodeURIComponent(clientId)}`, { method: 'PUT', body: payload });
}

export function updateProject(projectId, payload) {
  if (!projectId) throw new Error('A project ID is required to update a project.');
  return request(ENDPOINTS.project(projectId), { method: 'PUT', body: payload });
}

export function createMeetingNote(payload) { return request(ENDPOINTS.knowledgeSources, { method: 'POST', body: payload }); }
// Version updates preserve the same meetingMode / meetingAt / meetingSourceType contract.
export function addKnowledgeSourceVersion(sourceId, payload) { return request(`${ENDPOINTS.knowledgeSource(sourceId)}/versions`, { method: 'POST', body: payload }); }
export function deleteKnowledgeSource(sourceId) {
  if (!sourceId) throw new Error('A meeting note ID is required.');
  return request(ENDPOINTS.knowledgeSource(sourceId), { method: 'DELETE' });
}
export function getKnowledgeSources(filters = {}) {
  const params = new URLSearchParams();
  for (const [key, value] of Object.entries(filters)) if (value !== undefined && value !== null && value !== '') params.set(key, String(value));
  return request(`${ENDPOINTS.knowledgeSources}?${params.toString()}`);
}

export async function getKnowledgeSource(sourceId, version) {
  const query = version ? `?version=${encodeURIComponent(version)}` : '';
  return unwrapPayload(await request(`${ENDPOINTS.knowledgeSource(sourceId)}${query}`));
}

export function retryKnowledgeExtraction(sourceId, version) {
  return request(`${ENDPOINTS.knowledgeSource(sourceId)}/versions/${encodeURIComponent(version)}/retry`, { method: 'POST' });
}

export function reviewKnowledgeSource(sourceId, version, decisions, publish = true) {
  return request(`${ENDPOINTS.knowledgeSource(sourceId)}/versions/${encodeURIComponent(version)}/review`, {
    method: 'POST', body: { decisions, publish },
  });
}

export async function connectGitHub() { return unwrapPayload(await request(ENDPOINTS.githubConnect)); }
export async function authorizeCompanyGitHub() { return unwrapPayload(await request(ENDPOINTS.githubAuthorizeCompany)); }
export async function getGitHubPending(completionId) { return unwrapPayload(await request(ENDPOINTS.githubPending(completionId))); }
export function completeGitHubConnection(payload) { return request(ENDPOINTS.githubComplete, { method: 'POST', body: payload }); }
export async function getGitHubRepositories() { return unwrapArray(await request(ENDPOINTS.githubRepositories)); }
export async function getGitHubProjectStatus(projectId) { return unwrapPayload(await request(ENDPOINTS.githubProject(projectId))); }
export function mapGitHubRepository(projectId, repositoryId) { return request(ENDPOINTS.githubProjectRepository(projectId), { method: 'PUT', body: { repositoryId } }); }
export function unmapGitHubRepository(projectId) { return request(ENDPOINTS.githubProjectRepository(projectId), { method: 'DELETE' }); }
export function syncGitHubProject(projectId) { return request(ENDPOINTS.githubProjectSync(projectId), { method: 'POST' }); }

export function listConversations() { return request(ENDPOINTS.assistantConversations); }
export function getConversationMessages(conversationId) { return request(ENDPOINTS.assistantMessages(conversationId)); }
// The API allows the AI provider up to 90 seconds; leave headroom for retrieval and persistence.
export function askAssistant(payload, options = {}) { return request(ENDPOINTS.assistantAsk, { method: 'POST', body: payload, timeoutMs: 100000, signal: options.signal, retryOn401: false }); }
export function deleteConversation(conversationId) { return request(ENDPOINTS.assistantConversation(conversationId), { method: 'DELETE' }); }

export function createEmployee(payload) {
  return request(ENDPOINTS.createEmployee, { method: 'POST', body: payload });
}

export async function getCompanyRoles() {
  const value = unwrapPayload(await request(ENDPOINTS.roles));
  if (Array.isArray(value)) return value;
  return Array.isArray(value?.items) ? value.items : Array.isArray(value?.roles) ? value.roles : [];
}

// ---- Employees (EmployeeController) -------------------------------------------------------------
export function updateEmployee(payload) {
  return request('/api/Employee/update-employee', { method: 'PUT', body: payload });
}
export function deleteEmployee(employeeId) {
  if (!employeeId) throw new Error('An employee ID is required.');
  return request('/api/Employee/delete-employee', { method: 'DELETE', body: { employeeId } });
}
// Role sets are versioned: read the current set (with its 64-char revision), then replace it.
export async function getEmployeeRoleSet(employeeId) {
  return unwrapPayload(await request(`/api/employees/${encodeURIComponent(employeeId)}/roles`));
}
export function replaceEmployeeRoleSet(employeeId, roleIds, revision) {
  return request(`/api/employees/${encodeURIComponent(employeeId)}/roles`, { method: 'PUT', body: { roleIds, revision } });
}

// ---- Project members and Jira mapping (ProjectIntegrationsController) ---------------------------
export async function getProjectMembers(projectId) {
  return unwrapArray(await request(`${ENDPOINTS.project(projectId)}/members`));
}
export function setProjectMember(projectId, employeeId, role = 'Member') {
  return request(`${ENDPOINTS.project(projectId)}/members/${encodeURIComponent(employeeId)}?role=${encodeURIComponent(role)}`, { method: 'PUT' });
}
export function removeProjectMember(projectId, employeeId) {
  return request(`${ENDPOINTS.project(projectId)}/members/${encodeURIComponent(employeeId)}`, { method: 'DELETE' });
}
export async function getJiraProjectOptions() {
  const all = [];
  for (let offset = 0; offset < 10000; offset += 100) {
    const page = unwrapArray(await request(`${ENDPOINTS.project('jira-options')}?offset=${offset}`));
    all.push(...page);
    if (page.length < 100) break;
  }
  return all;
}
export function mapProjectJira(projectId, jiraProjectId) {
  return request(ENDPOINTS.projectJira(projectId), { method: 'PUT', body: { jiraProjectId: jiraProjectId || null } });
}

// ---- Knowledge sources: file upload and project linking -----------------------------------------
export function uploadMeetingNote(fields, file) {
  const form = new FormData();
  for (const [key, value] of Object.entries(fields)) if (value !== undefined && value !== null && value !== '') form.append(key, String(value));
  form.append('file', file);
  return request(`${ENDPOINTS.knowledgeSources}/upload`, { method: 'POST', body: form, timeoutMs: 60000 });
}
export function linkKnowledgeSourceProject(sourceId, projectId) {
  return request(`${ENDPOINTS.knowledgeSource(sourceId)}/project`, { method: 'PUT', body: { projectId } });
}

// ---- GitHub activity for a project (GitHubProjectActivityController) ----------------------------
// kind: 'pull_request' | 'commit'. Pages hold up to 50 items; `nextOffset` is null on the last page.
export async function getProjectGitHubActivity(projectId, kind = 'pull_request', offset = 0) {
  const query = `kind=${encodeURIComponent(kind)}&offset=${Number(offset) || 0}`;
  const payload = unwrapPayload(await request(`${ENDPOINTS.project(projectId)}/github/activity?${query}`)) || {};
  return {
    source: payload.source || null,
    items: Array.isArray(payload.items) ? payload.items : [],
    nextOffset: Number.isInteger(payload.nextOffset) ? payload.nextOffset : null,
  };
}

// ---- Roles (RoleController) ----------------------------------------------------------------------
export function createRole(name) {
  return request('/api/Role/create-role', { method: 'POST', body: { role: name } });
}
export function renameRole(roleId, newRoleName) {
  return request('/api/Role/update-role', { method: 'PUT', body: { roleId, newRoleName } });
}
export function deleteRole(roleId) {
  return request('/api/Role/delete-role', { method: 'DELETE', body: { roleId } });
}

// Jira Write needs the write OAuth scope. Re-authorizing re-runs the personal Jira connect flow asking for it
// (query parameter `scope=write` is ASSUMED: confirm with the backend, see docs/API-INTEGRATION-CHECKLIST.md).
export async function reauthorizeJiraWriteScope() { return unwrapPayload(await request(`${ENDPOINTS.jiraEmployeeConnect}&scope=write`)); }
