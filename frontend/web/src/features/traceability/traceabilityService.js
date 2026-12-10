import { request } from '../../services/apiClient.js';
import { bool, listOf, num, pick, safeHttpsUrl, str, unwrap } from '../../lib/unwrap.js';
import { isJiraKey } from '../shared/executionModel.js';

// Requirements Traceability Engine. Base: /api/traceability/requirements
// Every metric and status is BACKEND-DRIVEN: this file only shapes it. Nothing is computed or inferred client-side
// (in particular "Jira Done" is carried as its own field and is never mapped to "Delivered").
export const TRACE_BASE = '/api/traceability/requirements';
const rid = (requirementId) => `${TRACE_BASE}/${encodeURIComponent(requirementId)}`;

// Paths below the requirement. GitHub candidates live in RequirementGitHubCandidatesController (path ASSUMED, see checklist).
export const TRACE_PATHS = Object.freeze({
  matrix: `${TRACE_BASE}/matrix`,
  history: (id) => `${rid(id)}/history`,
  jiraLinks: (id) => `${rid(id)}/jira-links`,
  jiraHierarchy: (id) => `${rid(id)}/jira-hierarchy`,
  githubLinks: (id) => `${rid(id)}/github-links`,
  githubCandidates: (id) => `${rid(id)}/github-candidates`,
  testCases: (id) => `${rid(id)}/test-cases`,
  defects: (id) => `${rid(id)}/defects`,
  coverage: (id) => `${rid(id)}/coverage`,
  impact: (id) => `${rid(id)}/impact`,
  delivery: (id) => `${rid(id)}/delivery`,
  decisions: (id) => `${rid(id)}/delivery/decisions`,
  graph: (id) => `${rid(id)}/graph`,
});

export const page = (payload) => {
  const data = unwrap(payload) || {};
  const items = listOf(payload, 'requirements', 'matrix', 'rows');
  return { items, total: num(pick(data, 'total', 'Total', 'totalCount', 'TotalCount'), items.length), nextCursor: str(pick(data, 'nextCursor', 'NextCursor')) || null, page: num(pick(data, 'page', 'Page'), 1), pageSize: num(pick(data, 'pageSize', 'PageSize'), items.length) };
};

export function normalizeRequirement(raw = {}) {
  return {
    id: str(pick(raw, 'requirementId', 'RequirementId', 'id', 'Id')),
    stableKey: str(pick(raw, 'stableKey', 'StableKey', 'key', 'Key', 'code', 'Code')), // stable identity across versions
    title: str(pick(raw, 'title', 'Title', 'text', 'Text')),
    version: str(pick(raw, 'version', 'Version', 'revision', 'Revision')),
    stale: bool(pick(raw, 'stale', 'Stale', 'isStale', 'IsStale')),
    approvedAt: str(pick(raw, 'approvedAtUtc', 'ApprovedAtUtc', 'approvedAt', 'ApprovedAt')),
    projectId: str(pick(raw, 'projectId', 'ProjectId')),
    deliveryStatus: str(pick(raw, 'deliveryStatus', 'DeliveryStatus', 'delivery', 'Delivery')),
    coverageStatus: str(pick(raw, 'coverageStatus', 'CoverageStatus')),
    coveragePercent: pick(raw, 'coveragePercent', 'CoveragePercent') === undefined ? null : num(pick(raw, 'coveragePercent', 'CoveragePercent')),
    jiraStatus: str(pick(raw, 'jiraStatus', 'JiraStatus')),
    jiraKeys: (pick(raw, 'jiraKeys', 'JiraKeys') || []).filter(isJiraKey),
    failedTests: num(pick(raw, 'failedTests', 'FailedTests'), 0),
    restricted: bool(pick(raw, 'restricted', 'Restricted', 'partial', 'Partial')),
  };
}

export async function listRequirements({ q = '', status = '', projectId = '', page: pageNo = 1, pageSize = 25, signal } = {}) {
  const params = new URLSearchParams({ page: String(pageNo), pageSize: String(pageSize) });
  if (q.trim()) params.set('q', q.trim());
  if (status) params.set('deliveryStatus', status);
  if (projectId) params.set('projectId', projectId);
  const result = page(await request(`${TRACE_BASE}?${params}`, { signal }));
  return { ...result, items: result.items.map(normalizeRequirement).filter((item) => item.id) };
}
export async function getRequirement(requirementId) {
  const data = unwrap(await request(rid(requirementId))) || {};
  return { ...normalizeRequirement(data), description: str(pick(data, 'description', 'Description', 'text', 'Text')), revision: str(pick(data, 'revision', 'Revision', 'etag', 'ETag')) };
}
export async function getMatrix({ projectId = '', page: pageNo = 1, pageSize = 25, q = '' } = {}) {
  const params = new URLSearchParams({ page: String(pageNo), pageSize: String(pageSize) });
  if (projectId) params.set('projectId', projectId);
  if (q.trim()) params.set('q', q.trim());
  const result = page(await request(`${TRACE_PATHS.matrix}?${params}`));
  return { ...result, items: result.items.map((raw) => ({ ...normalizeRequirement(raw), tests: num(pick(raw, 'testCount', 'TestCount', 'tests', 'Tests')), defects: num(pick(raw, 'defectCount', 'DefectCount', 'defects', 'Defects')), githubLinks: num(pick(raw, 'githubLinkCount', 'GitHubLinkCount', 'githubLinks')), jiraLinks: num(pick(raw, 'jiraLinkCount', 'JiraLinkCount', 'jiraLinks')) })) };
}

const row = (raw, fields) => Object.fromEntries(Object.entries(fields).map(([key, names]) => [key, str(pick(raw, ...names))]));
export const normalizers = {
  history: (raw) => ({ ...row(raw, { id: ['id', 'Id'], version: ['version', 'Version'], summary: ['summary', 'Summary', 'change', 'Change'], actor: ['actor', 'Actor', 'changedBy', 'ChangedBy'], at: ['changedAtUtc', 'ChangedAtUtc', 'at', 'At'] }) }),
  jiraLink: (raw) => ({ ...row(raw, { id: ['id', 'Id', 'linkId', 'LinkId'], key: ['issueKey', 'IssueKey', 'key', 'Key'], summary: ['summary', 'Summary'], status: ['status', 'Status'], type: ['issueType', 'IssueType', 'type', 'Type'], parentKey: ['parentKey', 'ParentKey'] }), missing: bool(pick(raw, 'missing', 'Missing', 'notFound', 'NotFound')), url: safeHttpsUrl(pick(raw, 'url', 'Url')) }),
  githubLink: (raw) => ({ ...row(raw, { id: ['id', 'Id', 'linkId', 'LinkId'], kind: ['kind', 'Kind', 'type', 'Type'], ref: ['ref', 'Ref', 'sha', 'Sha', 'number', 'Number'], title: ['title', 'Title'], repository: ['repository', 'Repository'], state: ['state', 'State', 'status', 'Status'] }), revoked: bool(pick(raw, 'revoked', 'Revoked', 'accessRevoked', 'AccessRevoked')), url: safeHttpsUrl(pick(raw, 'url', 'Url')) }),
  testCase: (raw) => ({ ...row(raw, { id: ['id', 'Id', 'testCaseId', 'TestCaseId'], title: ['title', 'Title'], lastResult: ['lastResult', 'LastResult', 'result', 'Result'], retest: ['retestStatus', 'RetestStatus'], lastRunAt: ['lastRunAtUtc', 'LastRunAtUtc'] }), executions: (pick(raw, 'executions', 'Executions') || []).map((e) => row(e, { id: ['id', 'Id'], result: ['result', 'Result', 'status', 'Status'], at: ['executedAtUtc', 'ExecutedAtUtc', 'at', 'At'], by: ['executedBy', 'ExecutedBy'] })) }),
  defect: (raw) => ({ ...row(raw, { id: ['id', 'Id'], key: ['issueKey', 'IssueKey', 'key', 'Key'], summary: ['summary', 'Summary'], status: ['status', 'Status'], retest: ['retestStatus', 'RetestStatus'] }), url: safeHttpsUrl(pick(raw, 'url', 'Url')) }),
};
export const getList = async (path, normalizer, signal) => listOf(await request(path, { signal }), 'items').map(normalizer);

export async function getCoverage(requirementId) {
  const data = unwrap(await request(TRACE_PATHS.coverage(requirementId))) || {};
  return { percent: pick(data, 'percent', 'Percent', 'coveragePercent', 'CoveragePercent') === undefined ? null : num(pick(data, 'percent', 'Percent', 'coveragePercent', 'CoveragePercent')), status: str(pick(data, 'status', 'Status')), partial: bool(pick(data, 'partial', 'Partial', 'restricted', 'Restricted')), covered: num(pick(data, 'covered', 'Covered')), total: num(pick(data, 'total', 'Total')), notes: (pick(data, 'notes', 'Notes', 'gaps', 'Gaps') || []).filter((x) => typeof x === 'string') };
}
export async function getImpact(requirementId) {
  const data = unwrap(await request(TRACE_PATHS.impact(requirementId))) || {};
  return { summary: str(pick(data, 'summary', 'Summary')), level: str(pick(data, 'level', 'Level', 'severity', 'Severity')), items: listOf(data, 'impacted', 'impactedItems').map((raw) => row(raw, { kind: ['kind', 'Kind', 'type', 'Type'], ref: ['ref', 'Ref', 'key', 'Key', 'id', 'Id'], reason: ['reason', 'Reason'] })), partial: bool(pick(data, 'partial', 'Partial')) };
}
export async function getDelivery(requirementId) {
  const data = unwrap(await request(TRACE_PATHS.delivery(requirementId))) || {};
  return {
    status: str(pick(data, 'status', 'Status', 'deliveryStatus', 'DeliveryStatus')),
    jiraStatus: str(pick(data, 'jiraStatus', 'JiraStatus')),
    assessment: str(pick(data, 'assessment', 'Assessment', 'summary', 'Summary')),
    reasons: (pick(data, 'reasons', 'Reasons', 'blockers', 'Blockers') || []).map((x) => (typeof x === 'string' ? x : str(pick(x, 'message', 'Message')))).filter(Boolean),
    revision: str(pick(data, 'revision', 'Revision', 'evidenceRevision', 'EvidenceRevision')),
    canDecide: bool(pick(data, 'canDecide', 'CanDecide')),
    decisions: listOf(data, 'decisions').map((raw) => ({ ...row(raw, { id: ['id', 'Id'], decision: ['decision', 'Decision'], reviewer: ['reviewer', 'Reviewer', 'decidedBy', 'DecidedBy'], at: ['decidedAtUtc', 'DecidedAtUtc'], note: ['note', 'Note', 'comment', 'Comment'] }), invalidated: bool(pick(raw, 'invalidated', 'Invalidated', 'stale', 'Stale', 'superseded', 'Superseded')) })),
  };
}
export async function getGraph(requirementId) { return unwrap(await request(TRACE_PATHS.graph(requirementId))); }

// Mutations. Each carries the revision the user saw; the server answers 409 when it moved (the UI reloads, never retries).
export const addJiraLink = (id, { issueKey, revision }) => request(TRACE_PATHS.jiraLinks(id), { method: 'POST', body: { issueKey, revision }, retryOn401: false });
export const removeJiraLink = (id, linkId, revision) => request(`${TRACE_PATHS.jiraLinks(id)}/${encodeURIComponent(linkId)}`, { method: 'DELETE', body: { revision }, retryOn401: false });
export const addGithubLink = (id, { candidateId, kind, ref, revision }) => request(TRACE_PATHS.githubLinks(id), { method: 'POST', body: { candidateId, kind, ref, revision }, retryOn401: false });
export const removeGithubLink = (id, linkId, revision) => request(`${TRACE_PATHS.githubLinks(id)}/${encodeURIComponent(linkId)}`, { method: 'DELETE', body: { revision }, retryOn401: false });
export const searchGithubCandidates = async (id, { q = '', kind = 'pull_request', cursor = '' } = {}) => {
  const params = new URLSearchParams({ kind });
  if (q.trim()) params.set('q', q.trim());
  if (cursor) params.set('cursor', cursor);
  const payload = await request(`${TRACE_PATHS.githubCandidates(id)}?${params}`);
  return { items: listOf(payload, 'candidates').map((raw) => ({ id: str(pick(raw, 'candidateId', 'CandidateId', 'id', 'Id')), kind: str(pick(raw, 'kind', 'Kind'), kind), ref: str(pick(raw, 'ref', 'Ref', 'sha', 'Sha', 'number', 'Number')), title: str(pick(raw, 'title', 'Title', 'message', 'Message')), repository: str(pick(raw, 'repository', 'Repository')), url: safeHttpsUrl(pick(raw, 'url', 'Url')) })).filter((x) => x.id || x.ref), nextCursor: str(pick(unwrap(payload), 'nextCursor', 'NextCursor')) || null };
};
export const createTestCase = (id, { title, revision }) => request(TRACE_PATHS.testCases(id), { method: 'POST', body: { title, revision }, retryOn401: false });
export const recordExecution = (id, testCaseId, { result, notes }) => request(`${TRACE_PATHS.testCases(id)}/${encodeURIComponent(testCaseId)}/executions`, { method: 'POST', body: { result, notes: notes || undefined }, retryOn401: false });
export const linkDefect = (id, { issueKey, revision }) => request(TRACE_PATHS.defects(id), { method: 'POST', body: { issueKey, revision }, retryOn401: false });
export const submitDecision = (id, { decision, note, evidenceRevision }) => request(TRACE_PATHS.decisions(id), { method: 'POST', body: { decision, note: note || undefined, evidenceRevision }, retryOn401: false });
