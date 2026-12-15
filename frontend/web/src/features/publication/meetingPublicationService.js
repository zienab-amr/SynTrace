import { request } from '../../services/apiClient.js';
import { bool, listOf, num, pick, safeHttpsUrl, str, unwrap } from '../../lib/unwrap.js';
import { isJiraKey, normalizeStepState } from '../shared/executionModel.js';

// Durable Publication Workflow (replaces the old POST .../publish):
//   review -> prepare -> stage -> publication (GET) -> steps/{n}/execute -> steps/{n}/recover -> complete
// "stage" only SAVES the plan. No Jira issue exists until an individual step is executed.
const base = (meetingId, draftId) => `/api/meetings/${encodeURIComponent(meetingId)}/drafts/${encodeURIComponent(draftId)}`;

export function normalizePublication(payload) {
  const data = unwrap(payload);
  if (!data || typeof data !== 'object') return null;
  const steps = (pick(data, 'steps', 'Steps') || []).map((raw, position) => {
    const key = str(pick(raw, 'jiraKey', 'JiraKey', 'issueKey', 'IssueKey'));
    return {
      index: num(pick(raw, 'stepIndex', 'StepIndex', 'index', 'Index'), position),
      kind: String(pick(raw, 'kind', 'Kind', 'type', 'Type') || (position === 0 ? 'parent' : 'subtask')).toLowerCase().includes('sub') ? 'subtask' : 'parent',
      ordinal: num(pick(raw, 'ordinal', 'Ordinal'), position),
      title: str(pick(raw, 'title', 'Title', 'summary', 'Summary'), `Step ${position + 1}`),
      assigneeName: str(pick(raw, 'assigneeDisplayName', 'AssigneeDisplayName', 'assigneeName', 'AssigneeName')),
      state: normalizeStepState(pick(raw, 'state', 'State', 'status', 'Status', 'outcome', 'Outcome')),
      jiraKey: isJiraKey(key) ? key : '',
      jiraUrl: isJiraKey(key) ? safeHttpsUrl(pick(raw, 'jiraUrl', 'JiraUrl', 'url', 'Url', 'browseUrl', 'BrowseUrl')) : '',
      error: str(pick(raw, 'error', 'Error', 'message', 'Message')),
    };
  });
  return {
    requestId: str(pick(data, 'requestId', 'RequestId')),
    payloadFingerprint: str(pick(data, 'payloadFingerprint', 'PayloadFingerprint')),
    draftRevision: str(pick(data, 'draftRevision', 'DraftRevision', 'revision', 'Revision')),
    status: str(pick(data, 'status', 'Status'), 'staged'),
    // Dispatch not approved / execution disabled by the backend release gate.
    dispatchLocked: bool(pick(data, 'dispatchLocked', 'DispatchLocked')) || pick(data, 'dispatchApproved', 'DispatchApproved') === false,
    completed: bool(pick(data, 'completed', 'Completed', 'isCompleted', 'IsCompleted')),
    aiCompletionSynced: pick(data, 'aiCompletionSynced', 'AiCompletionSynced') === undefined ? null : bool(pick(data, 'aiCompletionSynced', 'AiCompletionSynced')),
    steps,
  };
}

export function normalizePreparation(payload) {
  const data = unwrap(payload) || {};
  const meta = pick(data, 'jiraMetadata', 'JiraMetadata', 'metadata', 'Metadata') || {};
  const assignees = pick(data, 'assignees', 'Assignees') || {};
  return {
    requestId: str(pick(data, 'requestId', 'RequestId')),
    payloadFingerprint: str(pick(data, 'payloadFingerprint', 'PayloadFingerprint')),
    draftRevision: str(pick(data, 'draftRevision', 'DraftRevision', 'revision', 'Revision')),
    parent: { title: str(pick(data.parent || data.Parent || {}, 'title', 'Title', 'summary', 'Summary')), description: str(pick(data.parent || data.Parent || {}, 'description', 'Description')) },
    subtasks: (pick(data, 'subtasks', 'Subtasks') || []).map((raw, position) => ({ ordinal: num(pick(raw, 'ordinal', 'Ordinal'), position), title: str(pick(raw, 'title', 'Title', 'summary', 'Summary')), assigneeAccountId: str(pick(raw, 'assigneeAccountId', 'AssigneeAccountId')) })),
    issueTypes: listOf(meta, 'issueTypes').map((raw) => ({ id: str(pick(raw, 'id', 'Id')), name: str(pick(raw, 'name', 'Name')), subtask: bool(pick(raw, 'subtask', 'Subtask')) })).filter((item) => item.id),
    blockers: (pick(data, 'blockers', 'Blockers', 'validationBlockers', 'ValidationBlockers') || []).map((item) => (typeof item === 'string' ? item : str(pick(item, 'message', 'Message', 'code', 'Code')))).filter(Boolean),
    assignees: {
      items: listOf(assignees, 'users').map((raw) => ({ accountId: str(pick(raw, 'accountId', 'AccountId')), name: str(pick(raw, 'displayName', 'DisplayName', 'name', 'Name')), verified: pick(raw, 'verified', 'Verified') === undefined ? true : bool(pick(raw, 'verified', 'Verified')) })).filter((item) => item.accountId && item.verified),
      nextCursor: str(pick(assignees, 'nextCursor', 'NextCursor')) || null,
    },
  };
}

export const reviewDraft = (meetingId, draftId, body) => request(`${base(meetingId, draftId)}/review`, { method: 'POST', body, timeoutMs: 60000 });
export async function prepareDraftPublication(meetingId, draftId, body = {}) { return normalizePreparation(await request(`${base(meetingId, draftId)}/publish/prepare`, { method: 'POST', body, timeoutMs: 60000 })); }
export async function stageDraftPublication(meetingId, draftId, body) { return normalizePublication(await request(`${base(meetingId, draftId)}/publish/stage`, { method: 'POST', body, timeoutMs: 60000, retryOn401: false })); }
export async function getDraftPublication(meetingId, draftId) {
  try { return normalizePublication(await request(`${base(meetingId, draftId)}/publication`)); }
  catch (error) { if (error?.status === 404) return null; throw error; } // 404 = nothing staged yet
}
// Execution calls are NEVER retried automatically: a timeout leaves the outcome "unknown" and the UI must reconcile.
export const executeDraftStep = (meetingId, draftId, stepIndex, body) => request(`${base(meetingId, draftId)}/publication/steps/${encodeURIComponent(stepIndex)}/execute`, { method: 'POST', body, timeoutMs: 120000, retryOn401: false });
export const recoverDraftStep = (meetingId, draftId, stepIndex, body) => request(`${base(meetingId, draftId)}/publication/steps/${encodeURIComponent(stepIndex)}/recover`, { method: 'POST', body, timeoutMs: 120000, retryOn401: false });
export const completeDraftPublication = (meetingId, draftId, body) => request(`${base(meetingId, draftId)}/publication/complete`, { method: 'POST', body, timeoutMs: 60000, retryOn401: false });
