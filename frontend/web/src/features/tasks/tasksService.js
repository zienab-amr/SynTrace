import { request } from '../../services/apiClient.js';
import { listOf, num, pick, safeHttpsUrl, str, unwrap } from '../../lib/unwrap.js';
import { isJiraKey } from '../shared/executionModel.js';

// Backend-authoritative work metrics. The UI NEVER derives dashboard numbers from locally loaded lists.
const humanize = (key) => key.replace(/([a-z])([A-Z])/g, '$1 $2').replace(/[_-]/g, ' ').replace(/^./, (c) => c.toUpperCase());

export async function getDashboardStatistics({ signal } = {}) {
  const data = unwrap(await request('/api/dashboard/statistics', { signal })) || {};
  const declared = pick(data, 'metrics', 'Metrics', 'cards', 'Cards');
  const base = { scope: str(pick(data, 'scope', 'Scope')), partial: Boolean(pick(data, 'partial', 'Partial')), generatedAt: str(pick(data, 'generatedAtUtc', 'GeneratedAtUtc')) };
  if (Array.isArray(declared)) {
    return { ...base, metrics: declared.map((m) => ({ id: str(pick(m, 'key', 'Key', 'id', 'Id', 'label', 'Label')), label: str(pick(m, 'label', 'Label', 'name', 'Name')), value: pick(m, 'value', 'Value'), caption: str(pick(m, 'caption', 'Caption', 'description', 'Description')) })).filter((m) => m.id && m.value !== undefined) };
  }
  return { ...base, metrics: Object.entries(data).filter(([, value]) => typeof value === 'number').map(([key, value]) => ({ id: key, label: humanize(key), value, caption: '' })) };
}

export function normalizeIssue(raw = {}) {
  const key = str(pick(raw, 'issueKey', 'IssueKey', 'key', 'Key'));
  return {
    key: isJiraKey(key) ? key : '', title: str(pick(raw, 'summary', 'Summary', 'title', 'Title')), status: str(pick(raw, 'status', 'Status')),
    priority: str(pick(raw, 'priority', 'Priority')), assignee: str(pick(raw, 'assigneeName', 'AssigneeName', 'assignee', 'Assignee')),
    type: str(pick(raw, 'issueType', 'IssueType', 'type', 'Type')), projectId: str(pick(raw, 'projectId', 'ProjectId')), updatedAt: str(pick(raw, 'updatedAtUtc', 'UpdatedAtUtc', 'updated', 'Updated')),
    description: str(pick(raw, 'description', 'Description')), url: safeHttpsUrl(pick(raw, 'url', 'Url', 'browseUrl', 'BrowseUrl')),
  };
}
const pageOf = (payload) => { const data = unwrap(payload) || {}; const items = listOf(payload, 'issues', 'tasks', 'bugs').map(normalizeIssue).filter((i) => i.key); return { items, total: num(pick(data, 'total', 'Total', 'totalCount', 'TotalCount'), items.length), pageSize: num(pick(data, 'pageSize', 'PageSize'), items.length || 25) }; };
const query = ({ status, priority, assignee, q, page = 1, pageSize = 25 }) => { const p = new URLSearchParams({ page: String(page), pageSize: String(pageSize) }); if (status) p.set('status', status); if (priority) p.set('priority', priority); if (assignee) p.set('assignee', assignee); if (q?.trim()) p.set('q', q.trim()); return p; };

// Filtering and pagination are SERVER-SIDE.
export const listTasks = (filters, options) => request(`/api/tasks?${query(filters)}`, options).then(pageOf);
export const listMyTasks = (filters, options) => request(`/api/tasks/me?${query(filters)}`, options).then(pageOf);
export const listBugs = (filters, options) => request(`/api/bugs?${query(filters)}`, options).then(pageOf);
export const listProjectIssues = (projectId, filters, options) => request(`/api/projects/${encodeURIComponent(projectId)}/jira/issues?${query(filters)}`, options).then(pageOf);
export const listProjectBugs = (projectId, filters, options) => request(`/api/projects/${encodeURIComponent(projectId)}/jira/bugs?${query(filters)}`, options).then(pageOf);
export const getTask = async (issueKey, options) => normalizeIssue(unwrap(await request(`/api/tasks/${encodeURIComponent(issueKey)}`, options)));
