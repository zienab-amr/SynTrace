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
const pageOf = (payload) => {
  const data = unwrap(payload) || {};
  const items = listOf(payload, 'items', 'issues', 'tasks', 'bugs').map(normalizeIssue).filter((i) => i.key);
  return {
    items,
    total: num(pick(data, 'totalCount', 'TotalCount', 'total', 'Total'), items.length),
    pageSize: num(pick(data, 'limit', 'Limit', 'pageSize', 'PageSize'), items.length || 25),
    offset: num(pick(data, 'offset', 'Offset'), 0),
  };
};
// Match JiraTasksQuery exactly: Offset, Limit, Search, Status, Priority and AssigneeAccountId.
const query = ({ status, priority, assigneeAccountId, q, page = 1, pageSize = 25 }) => {
  const limit = Math.min(100, Math.max(1, Number(pageSize) || 25));
  const offset = Math.max(0, ((Number(page) || 1) - 1) * limit);
  const p = new URLSearchParams({ offset: String(offset), limit: String(limit) });
  if (status) p.set('status', status);
  if (priority) p.set('priority', priority);
  if (assigneeAccountId?.trim()) p.set('assigneeAccountId', assigneeAccountId.trim());
  if (q?.trim()) p.set('search', q.trim());
  return p;
};

// Filtering and pagination are SERVER-SIDE.
export const listTasks = (filters, options) => request(`/api/tasks?${query(filters)}`, options).then(pageOf);
export const listMyTasks = (filters, options) => request(`/api/tasks/me?${query(filters)}`, options).then(pageOf);
export const listBugs = (filters, options) => request(`/api/bugs?${query(filters)}`, options).then(pageOf);
export const listProjectIssues = (projectId, filters, options) => request(`/api/projects/${encodeURIComponent(projectId)}/jira/issues?${query(filters)}`, options).then(pageOf);
export const listProjectBugs = (projectId, filters, options) => request(`/api/projects/${encodeURIComponent(projectId)}/jira/bugs?${query(filters)}`, options).then(pageOf);
export const getTask = async (issueKey, options) => normalizeIssue(unwrap(await request(`/api/tasks/${encodeURIComponent(issueKey)}`, options)));
