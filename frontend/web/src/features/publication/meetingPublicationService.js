import { request } from '../../services/apiClient.js';
import { bool, listOf, num, pick, safeHttpsUrl, str, unwrap } from '../../lib/unwrap.js';
import { isJiraKey, normalizeStepState } from '../shared/executionModel.js';

const base = (meetingId, draftId) => `/api/meetings/${encodeURIComponent(meetingId)}/drafts/${encodeURIComponent(draftId)}`;

const normalizeIssueType = (raw = {}) => ({
  id: str(pick(raw, 'id', 'Id')),
  name: str(pick(raw, 'name', 'Name')),
});

const normalizeBlocker = (raw) => typeof raw === 'string'
  ? { code: raw, field: '', detail: '' }
  : { code: str(pick(raw, 'code', 'Code')), field: str(pick(raw, 'field', 'Field')), detail: str(pick(raw, 'detail', 'Detail')) };

export function normalizePublication(payload) {
  const data = unwrap(payload);
  if (!data || typeof data !== 'object') return null;
  const state = str(pick(data, 'state', 'State'), 'staged');
  const publicationEnabled = bool(pick(data, 'publicationEnabled', 'PublicationEnabled'));
  const steps = listOf(data, 'steps').map((raw, position) => {
    const key = str(pick(raw, 'resultIssueKey', 'ResultIssueKey'));
    const parentStepIndex = pick(raw, 'parentStepIndex', 'ParentStepIndex');
    const stepIndex = num(pick(raw, 'stepIndex', 'StepIndex'), position);
    return {
      index: stepIndex,
      kind: parentStepIndex === null || parentStepIndex === undefined ? 'parent' : 'subtask',
      ordinal: num(pick(raw, 'ordinal', 'Ordinal'), Math.max(0, stepIndex - 1)),
      title: str(pick(raw, 'operation', 'Operation'), stepIndex === 0 ? 'Parent issue' : `Subtask ${stepIndex}`),
      assigneeName: str(pick(raw, 'assigneeDisplayName', 'AssigneeDisplayName')),
      state: normalizeStepState(pick(raw, 'state', 'State')),
      jiraKey: isJiraKey(key) ? key : '',
      jiraUrl: safeHttpsUrl(pick(raw, 'url', 'Url', 'jiraUrl', 'JiraUrl')),
      error: pick(raw, 'httpStatus', 'HttpStatus') ? `HTTP ${pick(raw, 'httpStatus', 'HttpStatus')}` : '',
      recoveryEligible: bool(pick(raw, 'recoveryEligible', 'RecoveryEligible')),
      parentStepIndex,
    };
  });
  return {
    publicationId: str(pick(data, 'publicationId', 'PublicationId')),
    meetingId: str(pick(data, 'meetingId', 'MeetingId')),
    draftId: str(pick(data, 'draftId', 'DraftId')),
    approvedRevision: num(pick(data, 'approvedRevision', 'ApprovedRevision')),
    requestId: str(pick(data, 'requestId', 'RequestId')),
    payloadFingerprint: str(pick(data, 'payloadFingerprint', 'PayloadFingerprint')),
    status: state,
    publicationEnabled,
    dispatchLocked: !publicationEnabled,
    published: bool(pick(data, 'published', 'Published')),
    completed: state === 'completed',
    jiraKey: str(pick(data, 'jiraKey', 'JiraKey')),
    subtaskKeys: listOf(data, 'subtaskKeys').map((value) => String(value)),
    aiCompletionSynced: pick(data, 'aiCompletionSynced', 'AiCompletionSynced') === undefined
      ? null : bool(pick(data, 'aiCompletionSynced', 'AiCompletionSynced')),
    steps,
  };
}

export function normalizePreparation(payload) {
  const data = unwrap(payload) || {};
  const subtasks = listOf(data, 'subtasks').map((raw, position) => ({
    ordinal: num(pick(raw, 'ordinal', 'Ordinal'), position),
    title: str(pick(raw, 'title', 'Title')),
    tag: str(pick(raw, 'tag', 'Tag')),
    assignee: str(pick(raw, 'assignee', 'Assignee')),
  }));
  const subtaskAssignees = listOf(data, 'subtaskAssignees').map((raw) => ({
    ordinal: num(pick(raw, 'ordinal', 'Ordinal')),
    suggestedName: str(pick(raw, 'suggestedName', 'SuggestedName')),
    selectedAccountId: str(pick(raw, 'selectedAccountId', 'SelectedAccountId')),
    options: listOf(raw, 'options').map((option) => ({
      accountId: str(pick(option, 'accountId', 'AccountId')),
      displayName: str(pick(option, 'displayName', 'DisplayName')),
    })).filter((option) => option.accountId),
    nextStartAt: pick(raw, 'nextStartAt', 'NextStartAt') ?? null,
    searchLimited: bool(pick(raw, 'searchLimited', 'SearchLimited')),
  }));
  return {
    contractVersion: num(pick(data, 'contractVersion', 'ContractVersion')),
    meetingId: str(pick(data, 'meetingId', 'MeetingId')),
    draftId: str(pick(data, 'draftId', 'DraftId')),
    expectedRevision: num(pick(data, 'expectedRevision', 'ExpectedRevision')),
    requestId: str(pick(data, 'requestId', 'RequestId')),
    projectKey: str(pick(data, 'projectKey', 'ProjectKey')),
    title: str(pick(data, 'title', 'Title')),
    description: str(pick(data, 'description', 'Description')),
    acceptance: listOf(data, 'acceptance').map((value) => String(value)),
    subtasks,
    parentIssueTypeId: str(pick(data, 'parentIssueTypeId', 'ParentIssueTypeId')),
    subtaskIssueTypeId: str(pick(data, 'subtaskIssueTypeId', 'SubtaskIssueTypeId')),
    parentIssueTypes: listOf(data, 'parentIssueTypes').map(normalizeIssueType),
    subtaskIssueTypes: listOf(data, 'subtaskIssueTypes').map(normalizeIssueType),
    blockers: listOf(data, 'blockers').map(normalizeBlocker).filter((item) => item.code),
    payloadFingerprint: str(pick(data, 'payloadFingerprint', 'PayloadFingerprint')),
    readyForStaging: bool(pick(data, 'readyForStaging', 'ReadyForStaging')),
    publicationEnabled: bool(pick(data, 'publicationEnabled', 'PublicationEnabled')),
    published: bool(pick(data, 'published', 'Published')),
    subtaskAssignees,
  };
}

export const reviewDraft = (meetingId, draftId, body) =>
  request(`${base(meetingId, draftId)}/review`, { method: 'POST', body, retryOn401: false });

export async function prepareDraftPublication(meetingId, draftId, body) {
  return normalizePreparation(await request(`${base(meetingId, draftId)}/publish/prepare`, {
    method: 'POST', body, timeoutMs: 120000, retryOn401: false,
  }));
}

export async function stageDraftPublication(meetingId, draftId, body) {
  return normalizePublication(await request(`${base(meetingId, draftId)}/publish/stage`, {
    method: 'POST', body, timeoutMs: 120000, retryOn401: false,
  }));
}

export async function getDraftPublication(meetingId, draftId) {
  try { return normalizePublication(await request(`${base(meetingId, draftId)}/publication`, { retryOn401: false })); }
  catch (error) { if (error?.status === 404) return null; throw error; }
}

// Mutations are never automatically retried. Every continuation uses the same expectedRevision,
// requestId and payloadFingerprint from the staged publication.
export const executeDraftStep = (meetingId, draftId, stepIndex, body) =>
  request(`${base(meetingId, draftId)}/publication/steps/${encodeURIComponent(stepIndex)}/execute`, {
    method: 'POST', body, timeoutMs: 120000, retryOn401: false,
  }).then(normalizePublication);

export async function recoverDraftStep(meetingId, draftId, stepIndex, body) {
  const response = unwrap(await request(`${base(meetingId, draftId)}/publication/steps/${encodeURIComponent(stepIndex)}/recover`, {
    method: 'POST', body, timeoutMs: 120000, retryOn401: false,
  })) || {};
  return {
    observation: str(pick(response, 'observation', 'Observation')),
    publication: normalizePublication(pick(response, 'publication', 'Publication') || response),
  };
}

export const completeDraftPublication = (meetingId, draftId, body) =>
  request(`${base(meetingId, draftId)}/publication/complete`, {
    method: 'POST', body, timeoutMs: 120000, retryOn401: false,
  }).then(normalizePublication);
