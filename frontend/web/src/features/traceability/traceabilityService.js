import { request } from '../../services/apiClient.js';
import { bool, listOf, num, pick, safeHttpsUrl, str, unwrap } from '../../lib/unwrap.js';

export const TRACE_BASE = '/api/traceability/requirements';
const rid = (requirementId) => `${TRACE_BASE}/${encodeURIComponent(requirementId)}`;
const query = (values) => {
  const params = new URLSearchParams();
  Object.entries(values).forEach(([key, value]) => {
    if (value !== undefined && value !== null && value !== '') params.set(key, String(value));
  });
  return params.toString();
};
const withProject = (projectId, values = {}) => `?${query({ projectId, ...values })}`;
export function createRequestId() {
  if (!globalThis.crypto?.getRandomValues) throw new Error('Secure random generation is unavailable in this browser.');
  if (typeof globalThis.crypto.randomUUID === 'function') return globalThis.crypto.randomUUID();
  const bytes = globalThis.crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = [...bytes].map((value) => value.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

export const TRACE_PATHS = Object.freeze({
  matrix: `${TRACE_BASE}/matrix`,
  history: (id) => `${rid(id)}/history`,
  jiraLinks: (id) => `${rid(id)}/jira-links`,
  jiraHierarchy: (id) => `${rid(id)}/jira-hierarchy`,
  githubLinks: (id) => `${rid(id)}/github-links`,
  githubCandidates: (id) => `${rid(id)}/github-candidates`,
  testCases: (id) => `${rid(id)}/test-cases`,
  testExecutions: (id, testCaseId) => `${rid(id)}/test-cases/${encodeURIComponent(testCaseId)}/executions`,
  defects: (id) => `${rid(id)}/defects`,
  coverage: (id) => `${rid(id)}/coverage`,
  impact: (id) => `${rid(id)}/impact`,
  delivery: (id) => `${rid(id)}/delivery`,
  decisions: (id) => `${rid(id)}/delivery/decisions`,
  graph: (id) => `${rid(id)}/graph`,
});

export function normalizeRequirement(raw = {}) {
  return {
    id: str(pick(raw, 'requirementId', 'RequirementId', 'id', 'Id')),
    evidenceId: str(pick(raw, 'evidenceId', 'EvidenceId')),
    sourceId: str(pick(raw, 'sourceId', 'SourceId')),
    projectId: str(pick(raw, 'projectId', 'ProjectId')),
    stableKey: str(pick(raw, 'stableKey', 'StableKey', 'requirementId', 'RequirementId', 'id', 'Id')),
    title: str(pick(raw, 'requirement', 'Requirement', 'title', 'Title', 'text', 'Text')),
    description: str(pick(raw, 'quote', 'Quote', 'description', 'Description')),
    quoteOffset: num(pick(raw, 'quoteOffset', 'QuoteOffset')),
    sourceVersion: num(pick(raw, 'sourceVersion', 'SourceVersion')),
    version: num(pick(raw, 'sourceVersion', 'SourceVersion', 'version', 'Version')),
    sourceKind: str(pick(raw, 'sourceKind', 'SourceKind')),
    sourceTitle: str(pick(raw, 'sourceTitle', 'SourceTitle')),
    approvedAt: str(pick(raw, 'approvedAtUtc', 'ApprovedAtUtc')),
    approvedBy: str(pick(raw, 'approvedByEmployeeId', 'ApprovedByEmployeeId')),
  };
}

export function normalizeMatrixRow(raw = {}) {
  const base = normalizeRequirement(raw);
  const jira = pick(raw, 'jira', 'Jira') || {};
  const github = pick(raw, 'github', 'GitHub') || {};
  const testing = pick(raw, 'testing', 'Testing') || {};
  const decision = pick(raw, 'latestRecordedDecision', 'LatestRecordedDecision') || null;
  return {
    ...base,
    jira: {
      state: str(pick(jira, 'state', 'State')),
      linkedWorkItems: pick(jira, 'linkedWorkItems', 'LinkedWorkItems') ?? null,
      doneWorkItems: pick(jira, 'doneWorkItems', 'DoneWorkItems') ?? null,
      openWorkItems: pick(jira, 'openWorkItems', 'OpenWorkItems') ?? null,
      linkedDefects: pick(jira, 'linkedDefects', 'LinkedDefects') ?? null,
      openDefects: pick(jira, 'openDefects', 'OpenDefects') ?? null,
      unknownWorkItemStatus: pick(jira, 'unknownWorkItemStatus', 'UnknownWorkItemStatus') ?? null,
      unclassifiedIssues: pick(jira, 'unclassifiedIssues', 'UnclassifiedIssues') ?? null,
      closedInJiraDefects: pick(jira, 'closedInJiraDefects', 'ClosedInJiraDefects') ?? null,
      unknownDefectStatus: pick(jira, 'unknownDefectStatus', 'UnknownDefectStatus') ?? null,
      needsReviewLinks: pick(jira, 'needsReviewLinks', 'NeedsReviewLinks') ?? null,
    },
    github: {
      state: str(pick(github, 'state', 'State')),
      canReadActivity: bool(pick(github, 'canReadActivity', 'CanReadActivity')),
      canReadCode: bool(pick(github, 'canReadCode', 'CanReadCode')),
      confirmedCommits: pick(github, 'confirmedCommits', 'ConfirmedCommits') ?? null,
      confirmedPullRequests: pick(github, 'confirmedPullRequests', 'ConfirmedPullRequests') ?? null,
      confirmedFiles: pick(github, 'confirmedFiles', 'ConfirmedFiles') ?? null,
      needsReviewLinks: pick(github, 'needsReviewLinks', 'NeedsReviewLinks') ?? null,
    },
    testing: {
      state: str(pick(testing, 'state', 'State')),
      currentCases: num(pick(testing, 'currentCases', 'CurrentCases')),
      priorRevisionCases: num(pick(testing, 'priorRevisionCases', 'PriorRevisionCases')),
      executedCases: num(pick(testing, 'executedCases', 'ExecutedCases')),
      reportedPassed: num(pick(testing, 'reportedPassed', 'ReportedPassed')),
      reportedFailed: num(pick(testing, 'reportedFailed', 'ReportedFailed')),
      blocked: num(pick(testing, 'blocked', 'Blocked')),
      notExecuted: num(pick(testing, 'notExecuted', 'NotExecuted')),
      unknownOutcome: num(pick(testing, 'unknownOutcome', 'UnknownOutcome')),
      executionCoveragePercent: pick(testing, 'executionCoveragePercent', 'ExecutionCoveragePercent') ?? null,
      reportedPassCoveragePercent: pick(testing, 'reportedPassCoveragePercent', 'ReportedPassCoveragePercent') ?? null,
      evidenceType: str(pick(testing, 'evidenceType', 'EvidenceType')),
    },
    deliveryEvaluationState: str(pick(raw, 'deliveryEvaluationState', 'DeliveryEvaluationState')),
    latestDecision: decision ? {
      id: str(pick(decision, 'decisionId', 'DecisionId')),
      decision: str(pick(decision, 'decision', 'Decision')),
      evidenceId: str(pick(decision, 'evidenceId', 'EvidenceId')),
      sourceVersion: num(pick(decision, 'sourceVersion', 'SourceVersion')),
      reviewedAt: str(pick(decision, 'reviewedAtUtc', 'ReviewedAtUtc')),
      matchesCurrent: bool(pick(decision, 'matchesCurrentRequirementRevision', 'MatchesCurrentRequirementRevision')),
    } : null,
  };
}

export function page(payload, mapper = (x) => x) {
  const data = unwrap(payload) || {};
  const items = listOf(data, 'items').map(mapper);
  const limit = num(pick(data, 'limit', 'Limit'), 30);
  const offset = num(pick(data, 'offset', 'Offset'), 0);
  return {
    items,
    total: num(pick(data, 'total', 'Total', 'totalCount', 'TotalCount'), items.length),
    offset,
    limit,
    page: Math.floor(offset / Math.max(1, limit)) + 1,
    pageSize: limit,
    nextOffset: pick(data, 'nextOffset', 'NextOffset') ?? null,
  };
}

export async function listRequirements({ projectId, q = '', page: pageNo = 1, pageSize = 30, sourceKind = '' } = {}) {
  const limit = Math.min(100, Math.max(1, Number(pageSize) || 30));
  const offset = Math.max(0, (Number(pageNo) - 1) * limit);
  const params = query({ projectId, search: q.trim(), sourceKind, offset, limit });
  return page(await request(`${TRACE_BASE}?${params}`), normalizeRequirement);
}
export async function getRequirement(requirementId, projectId) {
  return normalizeRequirement(await request(`${rid(requirementId)}${withProject(projectId)}`));
}
export async function getMatrix({ projectId, page: pageNo = 1, pageSize = 30, q = '' } = {}) {
  const limit = Math.min(100, Math.max(1, Number(pageSize) || 30));
  const offset = Math.max(0, (Number(pageNo) - 1) * limit);
  return page(await request(`${TRACE_PATHS.matrix}${withProject(projectId, { search: q.trim(), offset, limit })}`), normalizeMatrixRow);
}

const row = (raw, fields) => Object.fromEntries(Object.entries(fields).map(([key, names]) => [key, str(pick(raw, ...names))]));
export const normalizers = {
  history: normalizeRequirement,
  jiraLink: (raw) => ({
    ...row(raw, { id: ['linkId', 'LinkId', 'id', 'Id'], key: ['issueKey', 'IssueKey'], summary: ['summary', 'Summary'], status: ['status', 'Status'], type: ['issueType', 'IssueType'], state: ['state', 'State'] }),
    url: safeHttpsUrl(pick(raw, 'url', 'Url')),
  }),
  githubLink: (raw) => ({
    ...row(raw, { id: ['linkId', 'LinkId', 'id', 'Id'], kind: ['kind', 'Kind'], ref: ['entityId', 'EntityId'], title: ['label', 'Label'], repository: ['repository', 'Repository'], state: ['state', 'State'] }),
    revoked: /revoked/i.test(str(pick(raw, 'state', 'State'))),
    confirmedSourceVersion: num(pick(raw, 'confirmedGitHubSourceVersion', 'ConfirmedGitHubSourceVersion')),
    currentSourceVersion: num(pick(raw, 'currentGitHubSourceVersion', 'CurrentGitHubSourceVersion')),
    activityState: str(pick(raw, 'activityState', 'ActivityState')),
    mergedAt: str(pick(raw, 'mergedAt', 'MergedAt')),
    changedFiles: listOf(raw, 'changedFiles').map((value) => String(value)),
    filesMayBeIncomplete: pick(raw, 'filesMayBeIncomplete', 'FilesMayBeIncomplete') ?? null,
    url: safeHttpsUrl(pick(raw, 'url', 'Url')),
  }),
  testCase: (raw) => {
    const latest = pick(raw, 'latestExecution', 'LatestExecution') || {};
    return {
      id: str(pick(raw, 'testCaseId', 'TestCaseId')),
      title: str(pick(raw, 'title', 'Title')),
      steps: str(pick(raw, 'steps', 'Steps')),
      expectedResult: str(pick(raw, 'expectedResult', 'ExpectedResult')),
      state: str(pick(raw, 'state', 'State')),
      lastResult: str(pick(latest, 'outcome', 'Outcome')),
      latestExecution: {
        id: str(pick(latest, 'executionId', 'ExecutionId')),
        outcome: str(pick(latest, 'outcome', 'Outcome')),
        observedResult: str(pick(latest, 'observedResult', 'ObservedResult')),
        evidenceNote: str(pick(latest, 'evidenceNote', 'EvidenceNote')),
        at: str(pick(latest, 'recordedAtUtc', 'RecordedAtUtc')),
      },
    };
  },
  execution: (raw) => ({
    id: str(pick(raw, 'executionId', 'ExecutionId')),
    outcome: str(pick(raw, 'outcome', 'Outcome')),
    observedResult: str(pick(raw, 'observedResult', 'ObservedResult')),
    evidenceNote: str(pick(raw, 'evidenceNote', 'EvidenceNote')),
    at: str(pick(raw, 'recordedAtUtc', 'RecordedAtUtc')),
    by: str(pick(raw, 'recordedByEmployeeId', 'RecordedByEmployeeId')),
  }),
  defect: (raw) => ({
    id: str(pick(raw, 'linkId', 'LinkId')),
    key: str(pick(raw, 'issueKey', 'IssueKey')),
    summary: str(pick(raw, 'summary', 'Summary')),
    status: str(pick(raw, 'status', 'Status')),
    defectState: str(pick(raw, 'defectState', 'DefectState')),
    retest: str(pick(raw, 'retestState', 'RetestState')),
    linkState: str(pick(raw, 'linkState', 'LinkState')),
    priority: str(pick(raw, 'priority', 'Priority')),
    statusCategory: str(pick(raw, 'statusCategory', 'StatusCategory')),
    latestOutcome: str(pick(raw, 'latestTestOutcome', 'LatestTestOutcome')),
    testExecutionId: str(pick(raw, 'testExecutionId', 'TestExecutionId')),
    url: safeHttpsUrl(pick(raw, 'url', 'Url')),
  }),
};

const pageQuery = (projectId, offset = 0, limit = 30) => withProject(projectId, { offset, limit });
export const getHistory = (id, projectId, offset = 0, limit = 30) =>
  request(`${TRACE_PATHS.history(id)}${pageQuery(projectId, offset, limit)}`).then((payload) => page(payload, normalizers.history));
export const getJiraLinks = (id, projectId, offset = 0, limit = 30) =>
  request(`${TRACE_PATHS.jiraLinks(id)}${pageQuery(projectId, offset, limit)}`).then((payload) => page(payload, normalizers.jiraLink));
export const getJiraHierarchy = async (id, projectId, depth = 3, limit = 100) => {
  const data = unwrap(await request(`${TRACE_PATHS.jiraHierarchy(id)}${withProject(projectId, { depth, limit })}`)) || {};
  return {
    state: str(pick(data, 'state', 'State')),
    limited: bool(pick(data, 'limited', 'Limited')),
    nodes: listOf(data, 'nodes').map(normalizers.jiraLink),
    edges: listOf(data, 'edges').map((edge) => ({ parentId: str(pick(edge, 'parentId', 'ParentId')), childId: str(pick(edge, 'childId', 'ChildId')) })),
  };
};
export const getGitHubLinks = (id, projectId, offset = 0, limit = 30) =>
  request(`${TRACE_PATHS.githubLinks(id)}${pageQuery(projectId, offset, limit)}`).then((payload) => page(payload, normalizers.githubLink));
export const getTestCases = (id, projectId, offset = 0, limit = 30) =>
  request(`${TRACE_PATHS.testCases(id)}${pageQuery(projectId, offset, limit)}`).then((payload) => page(payload, normalizers.testCase));
export const getTestExecutions = (id, testCaseId, projectId, offset = 0, limit = 30) =>
  request(`${TRACE_PATHS.testExecutions(id, testCaseId)}${pageQuery(projectId, offset, limit)}`).then((payload) => page(payload, normalizers.execution));
export const getDefects = (id, projectId, offset = 0, limit = 30) =>
  request(`${TRACE_PATHS.defects(id)}${pageQuery(projectId, offset, limit)}`).then((payload) => page(payload, normalizers.defect));

export async function getCoverage(id, projectId) {
  const data = unwrap(await request(`${TRACE_PATHS.coverage(id)}${withProject(projectId)}`)) || {};
  const map = (raw = {}) => ({
    state: str(pick(raw, 'state', 'State')),
    canReadActivity: bool(pick(raw, 'canReadActivity', 'CanReadActivity')),
    canReadCode: bool(pick(raw, 'canReadCode', 'CanReadCode')),
    linkedWorkItems: pick(raw, 'linkedWorkItems', 'LinkedWorkItems') ?? null,
    doneWorkItems: pick(raw, 'doneWorkItems', 'DoneWorkItems') ?? null,
    openWorkItems: pick(raw, 'openWorkItems', 'OpenWorkItems') ?? null,
    linkedDefects: pick(raw, 'linkedDefects', 'LinkedDefects') ?? null,
    openDefects: pick(raw, 'openDefects', 'OpenDefects') ?? null,
    confirmedCommits: pick(raw, 'confirmedCommits', 'ConfirmedCommits') ?? null,
    confirmedPullRequests: pick(raw, 'confirmedPullRequests', 'ConfirmedPullRequests') ?? null,
    confirmedFiles: pick(raw, 'confirmedFiles', 'ConfirmedFiles') ?? null,
    unknownWorkItemStatus: pick(raw, 'unknownWorkItemStatus', 'UnknownWorkItemStatus') ?? null,
    unclassifiedIssues: pick(raw, 'unclassifiedIssues', 'UnclassifiedIssues') ?? null,
    closedInJiraDefects: pick(raw, 'closedInJiraDefects', 'ClosedInJiraDefects') ?? null,
    unknownDefectStatus: pick(raw, 'unknownDefectStatus', 'UnknownDefectStatus') ?? null,
    needsReviewLinks: pick(raw, 'needsReviewLinks', 'NeedsReviewLinks') ?? null,
    currentCases: num(pick(raw, 'currentCases', 'CurrentCases')),
    priorRevisionCases: num(pick(raw, 'priorRevisionCases', 'PriorRevisionCases')),
    executedCases: num(pick(raw, 'executedCases', 'ExecutedCases')),
    reportedPassed: num(pick(raw, 'reportedPassed', 'ReportedPassed')),
    reportedFailed: num(pick(raw, 'reportedFailed', 'ReportedFailed')),
    blocked: num(pick(raw, 'blocked', 'Blocked')),
    notExecuted: num(pick(raw, 'notExecuted', 'NotExecuted')),
    unknownOutcome: num(pick(raw, 'unknownOutcome', 'UnknownOutcome')),
    executionCoveragePercent: pick(raw, 'executionCoveragePercent', 'ExecutionCoveragePercent') ?? null,
    reportedPassCoveragePercent: pick(raw, 'reportedPassCoveragePercent', 'ReportedPassCoveragePercent') ?? null,
    evidenceType: str(pick(raw, 'evidenceType', 'EvidenceType')),
  });
  return {
    requirementId: str(pick(data, 'requirementId', 'RequirementId')),
    evidenceId: str(pick(data, 'evidenceId', 'EvidenceId')),
    sourceVersion: num(pick(data, 'sourceVersion', 'SourceVersion')),
    jira: map(pick(data, 'jira', 'Jira')),
    github: map(pick(data, 'github', 'GitHub')),
    testing: map(pick(data, 'testing', 'Testing')),
    calculatedAt: str(pick(data, 'calculatedAtUtc', 'CalculatedAtUtc')),
  };
}

export async function getImpact(id, projectId, limit = 30) {
  const data = unwrap(await request(`${TRACE_PATHS.impact(id)}${withProject(projectId, { limit })}`)) || {};
  const change = pick(data, 'change', 'Change') || {};
  const jira = pick(data, 'jira', 'Jira') || {};
  const github = pick(data, 'github', 'GitHub') || {};
  const testing = pick(data, 'testing', 'Testing') || {};
  return {
    state: str(pick(data, 'state', 'State')),
    change: {
      previousSourceVersion: pick(change, 'previousSourceVersion', 'PreviousSourceVersion') ?? null,
      previousRequirement: str(pick(change, 'previousRequirement', 'PreviousRequirement')),
      currentRequirement: str(pick(change, 'currentRequirement', 'CurrentRequirement')),
      textChanged: pick(change, 'textChanged', 'TextChanged') ?? null,
      quoteChanged: pick(change, 'quoteChanged', 'QuoteChanged') ?? null,
      state: str(pick(change, 'state', 'State')),
    },
    jira: { state: str(pick(jira, 'state', 'State')), total: pick(jira, 'total', 'Total') ?? null, items: listOf(jira, 'items').map((raw) => ({ key: str(pick(raw, 'issueKey', 'IssueKey')), summary: str(pick(raw, 'summary', 'Summary')), status: str(pick(raw, 'status', 'Status')), reason: str(pick(raw, 'reason', 'Reason')), isDefect: bool(pick(raw, 'isDefect', 'IsDefect')) })) },
    github: { state: str(pick(github, 'state', 'State')), canReadActivity: bool(pick(github, 'canReadActivity', 'CanReadActivity')), canReadCode: bool(pick(github, 'canReadCode', 'CanReadCode')), total: pick(github, 'total', 'Total') ?? null, items: listOf(github, 'items').map((raw) => ({ repository: str(pick(raw, 'repository', 'Repository')), kind: str(pick(raw, 'kind', 'Kind')), entityId: str(pick(raw, 'entityId', 'EntityId')), reason: str(pick(raw, 'reason', 'Reason')) })) },
    testing: { total: num(pick(testing, 'total', 'Total')), items: listOf(testing, 'items').map((raw) => ({ title: str(pick(raw, 'title', 'Title')), latestOutcome: str(pick(raw, 'latestOutcome', 'LatestOutcome')), reason: str(pick(raw, 'reason', 'Reason')) })) },
    calculatedAt: str(pick(data, 'calculatedAtUtc', 'CalculatedAtUtc')),
  };
}

export async function getDelivery(id, projectId) {
  const data = unwrap(await request(`${TRACE_PATHS.delivery(id)}${withProject(projectId)}`)) || {};
  const latest = pick(data, 'latestDecision', 'LatestDecision') || null;
  return {
    requirementId: str(pick(data, 'requirementId', 'RequirementId')),
    evidenceId: str(pick(data, 'evidenceId', 'EvidenceId')),
    sourceVersion: num(pick(data, 'sourceVersion', 'SourceVersion')),
    status: str(pick(data, 'state', 'State')),
    fingerprint: str(pick(data, 'evidenceFingerprint', 'EvidenceFingerprint')),
    reasons: listOf(data, 'blockers').map((item) => String(item)),
    verificationType: str(pick(data, 'verificationType', 'VerificationType')),
    latestDecision: latest ? {
      id: str(pick(latest, 'decisionId', 'DecisionId')),
      decision: str(pick(latest, 'decision', 'Decision')),
      note: str(pick(latest, 'note', 'Note')),
      reviewedAt: str(pick(latest, 'reviewedAtUtc', 'ReviewedAtUtc')),
      reviewer: str(pick(latest, 'reviewedByEmployeeId', 'ReviewedByEmployeeId')),
      evidenceId: str(pick(latest, 'evidenceId', 'EvidenceId')),
      sourceVersion: num(pick(latest, 'sourceVersion', 'SourceVersion')),
      sequence: num(pick(latest, 'sequence', 'Sequence')),
    } : null,
  };
}

export async function getGraph(id, projectId, { section = 'all', offset = 0, limit = 20, depth = 2, expectedGraphRevision = '' } = {}) {
  const data = unwrap(await request(`${TRACE_PATHS.graph(id)}${withProject(projectId, { section, offset, limit, depth, expectedGraphRevision })}`)) || {};
  const nodes = listOf(data, 'nodes').map((raw) => {
    const details = pick(raw, 'data', 'Data') || {};
    return {
      id: str(pick(raw, 'id', 'Id')),
      type: str(pick(raw, 'type', 'Type')),
      title: str(pick(raw, 'label', 'Label')),
      description: str(pick(details, 'description', 'Description', 'summary', 'Summary', 'quote', 'Quote', 'text', 'Text')),
      url: safeHttpsUrl(pick(details, 'url', 'Url')),
      citations: [],
      expandable: true,
      restricted: false,
      data: details,
    };
  });
  const edges = listOf(data, 'edges').map((raw) => ({
    id: str(pick(raw, 'id', 'Id')),
    from: str(pick(raw, 'source', 'Source')),
    to: str(pick(raw, 'target', 'Target')),
    label: `${str(pick(raw, 'type', 'Type'))} · ${str(pick(raw, 'state', 'State'))}`,
  }));
  return {
    graphRevision: str(pick(data, 'graphRevision', 'GraphRevision')),
    evidenceId: str(pick(data, 'evidenceId', 'EvidenceId')),
    sourceVersion: num(pick(data, 'sourceVersion', 'SourceVersion')),
    calculatedAt: str(pick(data, 'calculatedAtUtc', 'CalculatedAtUtc')),
    sections: listOf(data, 'sections').map((raw) => ({
      section: str(pick(raw, 'section', 'Section')),
      state: str(pick(raw, 'state', 'State')),
      total: pick(raw, 'total', 'Total') ?? null,
      offset: num(pick(raw, 'offset', 'Offset')),
      limit: num(pick(raw, 'limit', 'Limit')),
      nextOffset: pick(raw, 'nextOffset', 'NextOffset') ?? null,
      limited: bool(pick(raw, 'limited', 'Limited')),
    })),
    nodes, edges,
  };
}

// Mutations are revision-bound to the immutable evidence ID. The server rejects stale evidence with 409.
export const addJiraLink = (id, projectId, { issueKey, evidenceId }) =>
  request(`${TRACE_PATHS.jiraLinks(id)}${withProject(projectId)}`, {
    method: 'POST', body: { expectedEvidenceId: evidenceId, issueKey }, retryOn401: false,
  });
export const removeJiraLink = (id, projectId, linkId, evidenceId) =>
  request(`${TRACE_PATHS.jiraLinks(id)}/${encodeURIComponent(linkId)}${withProject(projectId, { expectedEvidenceId: evidenceId })}`, {
    method: 'DELETE', retryOn401: false,
  });
export const addGithubLink = (id, projectId, { candidate, evidenceId }) =>
  request(`${TRACE_PATHS.githubLinks(id)}${withProject(projectId)}`, {
    method: 'POST', body: {
      expectedEvidenceId: evidenceId,
      bindingId: candidate.bindingId,
      kind: candidate.kind,
      entityId: candidate.entityId,
      expectedGitHubSourceVersion: candidate.gitHubSourceVersion,
    }, retryOn401: false,
  });
export const removeGithubLink = (id, projectId, linkId, evidenceId) =>
  request(`${TRACE_PATHS.githubLinks(id)}/${encodeURIComponent(linkId)}${withProject(projectId, { expectedEvidenceId: evidenceId })}`, {
    method: 'DELETE', retryOn401: false,
  });
export async function searchGithubCandidates(id, projectId, { kind = 'pull_request', offset = 0, limit = 30 } = {}) {
  const data = unwrap(await request(`${TRACE_PATHS.githubCandidates(id)}${withProject(projectId, { kind, offset, limit })}`)) || {};
  return {
    evidenceId: str(pick(data, 'evidenceId', 'EvidenceId')),
    items: listOf(data, 'items').map((raw) => ({
      bindingId: str(pick(raw, 'bindingId', 'BindingId')),
      repository: str(pick(raw, 'repository', 'Repository')),
      kind: str(pick(raw, 'kind', 'Kind')),
      entityId: str(pick(raw, 'entityId', 'EntityId')),
      gitHubSourceVersion: num(pick(raw, 'gitHubSourceVersion', 'GitHubSourceVersion')),
      label: str(pick(raw, 'label', 'Label')),
    })),
    offset: num(pick(data, 'offset', 'Offset')),
    limit: num(pick(data, 'limit', 'Limit')),
    total: num(pick(data, 'total', 'Total')),
    nextOffset: pick(data, 'nextOffset', 'NextOffset') ?? null,
  };
}
export const createTestCase = (id, projectId, { requestId, evidenceId, title, steps, expectedResult }) => {
  if (!requestId) throw new Error('A stable request ID is required for test-case creation.');
  return request(`${TRACE_PATHS.testCases(id)}${withProject(projectId)}`, {
    method: 'POST', body: { requestId, expectedEvidenceId: evidenceId, title, steps, expectedResult }, retryOn401: false,
  });
};
export const recordExecution = (id, testCaseId, projectId, { requestId, evidenceId, outcome, observedResult, evidenceNote }) => {
  if (!requestId) throw new Error('A stable request ID is required for test-execution recording.');
  return request(`${TRACE_PATHS.testExecutions(id, testCaseId)}${withProject(projectId)}`, {
    method: 'POST', body: { requestId, expectedEvidenceId: evidenceId, outcome, observedResult, evidenceNote }, retryOn401: false,
  });
};
export const linkDefect = (id, projectId, { evidenceId, issueKey, testExecutionId = null }) =>
  request(`${TRACE_PATHS.defects(id)}${withProject(projectId)}`, {
    method: 'POST', body: { expectedEvidenceId: evidenceId, issueKey, ...(testExecutionId ? { testExecutionId } : {}) }, retryOn401: false,
  });
export const submitDecision = (id, projectId, { requestId, evidenceId, decisionId = null, decision, fingerprint, note }) => {
  if (!requestId) throw new Error('A stable request ID is required for delivery decisions.');
  return request(`${TRACE_PATHS.decisions(id)}${withProject(projectId)}`, {
    method: 'POST', body: {
      requestId,
      expectedEvidenceId: evidenceId,
      expectedDecisionId: decisionId,
      decision,
      expectedFingerprint: fingerprint || null,
      note,
    }, retryOn401: false,
  });
};
