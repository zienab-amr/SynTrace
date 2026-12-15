import { request } from '../../services/apiClient.js';
import { bool, listOf, num, pick, str, unwrap } from '../../lib/unwrap.js';
import { JW } from './jiraWriteContract.js';

const mapChoice = (raw = {}) => ({
  id: str(pick(raw, 'id', 'Id')),
  name: str(pick(raw, 'name', 'Name')),
  destination: str(pick(raw, 'destination', 'Destination')),
  destinationId: str(pick(raw, 'destinationId', 'DestinationId')),
});

export function normalizeOperation(raw = {}, position = 0) {
  const assignee = pick(raw, 'assignee', 'Assignee') || {};
  const transition = pick(raw, 'transition', 'Transition') || {};
  const children = pick(raw, 'subtasks', 'Subtasks') || [];
  return {
    id: str(pick(raw, 'id', 'Id'), String(position)),
    type: str(pick(raw, 'operation', 'Operation', 'type', 'Type'), 'edit').toLowerCase(),
    issueKey: str(pick(raw, 'issueKey', 'IssueKey')),
    summary: str(pick(raw, 'summary', 'Summary', 'title', 'Title')),
    description: str(pick(raw, 'description', 'Description')),
    issueType: str(pick(raw, 'issueTypeName', 'IssueTypeName', 'issueType', 'IssueType')),
    comment: str(pick(raw, 'comment', 'Comment', 'body', 'Body')),
    assignee: {
      accountId: str(pick(assignee, 'accountId', 'AccountId')),
      name: str(pick(assignee, 'displayName', 'DisplayName', 'name', 'Name')),
      verified: bool(pick(assignee, 'verified', 'Verified')),
    },
    transition: { id: str(pick(transition, 'id', 'Id')), name: str(pick(transition, 'name', 'Name')) },
    subtasks: children.map((child, index) => ({
      ordinal: num(pick(child, 'ordinal', 'Ordinal'), index),
      title: str(pick(child, 'title', 'Title', 'summary', 'Summary')),
    })),
    blockers: (pick(raw, 'blockers', 'Blockers') || []).map((item) =>
      typeof item === 'string' ? item : str(pick(item, 'message', 'Message', 'code', 'Code'))).filter(Boolean),
  };
}

export function normalizeJiraWritePreview(payload) {
  const data = unwrap(payload);
  if (!data || typeof data !== 'object') return null;
  const actions = listOf(data, 'actions').map(normalizeOperation);
  return {
    id: str(pick(data, 'previewId', 'PreviewId')),
    projectId: str(pick(data, 'projectId', 'ProjectId')),
    projectKey: str(pick(data, 'projectKey', 'ProjectKey')),
    revision: num(pick(data, 'revision', 'Revision')),
    status: str(pick(data, 'status', 'Status'), 'preview').toLowerCase(),
    question: str(pick(data, 'question', 'Question')),
    expiresAt: str(pick(data, 'expiresAtUtc', 'ExpiresAtUtc')),
    operations: actions,
    blockers: actions.flatMap((item) => item.blockers),
    elevated: bool(pick(data, 'requiresExplicitBulkOrDestructiveConfirmation', 'RequiresExplicitBulkOrDestructiveConfirmation')),
    confirmationRequired: bool(pick(data, 'confirmationRequired', 'ConfirmationRequired')),
    persisted: bool(pick(data, 'persisted', 'Persisted')),
    executionEnabled: bool(pick(data, 'executionEnabled', 'ExecutionEnabled')),
    reviewToken: str(pick(data, 'reviewToken', 'ReviewToken')),
    explicitConfirmationText: str(pick(data, 'explicitConfirmationText', 'ExplicitConfirmationText')),
  };
}

export function normalizeJiraMetadata(payload) {
  const data = unwrap(payload) || {};
  const actions = listOf(data, 'actions').map((raw) => ({
    actionIndex: num(pick(raw, 'actionIndex', 'ActionIndex')),
    operation: str(pick(raw, 'operation', 'Operation')).toLowerCase(),
    issueKey: str(pick(raw, 'issueKey', 'IssueKey')),
    issueTypeId: str(pick(raw, 'issueTypeId', 'IssueTypeId')),
    subtaskTypeId: str(pick(raw, 'subtaskTypeId', 'SubtaskTypeId')),
    assigneeAccountId: str(pick(raw, 'assigneeAccountId', 'AssigneeAccountId')),
    transitionId: str(pick(raw, 'transitionId', 'TransitionId')),
    issueTypes: listOf(raw, 'issueTypes').map(mapChoice),
    subtaskTypes: listOf(raw, 'subtaskTypes').map(mapChoice),
    assignees: listOf(raw, 'assignees').map(mapChoice),
    transitions: listOf(raw, 'transitions').map(mapChoice),
    blockers: listOf(raw, 'blockers').map((b) => str(pick(b, 'code', 'Code'))).filter(Boolean),
    assigneeSearchLimited: bool(pick(raw, 'assigneeSearchLimited', 'AssigneeSearchLimited')),
    assigneeSearch: str(pick(raw, 'assigneeSearch', 'AssigneeSearch')),
    nextAssigneeStartAt: pick(raw, 'nextAssigneeStartAt', 'NextAssigneeStartAt') ?? null,
    targetSummary: str(pick(raw, 'targetSummary', 'TargetSummary')),
  }));
  return {
    previewId: str(pick(data, 'previewId', 'PreviewId')),
    revision: num(pick(data, 'revision', 'Revision')),
    state: str(pick(data, 'state', 'State')),
    confirmationAvailable: bool(pick(data, 'confirmationAvailable', 'ConfirmationAvailable')),
    requiresExplicitConfirmation: bool(pick(data, 'requiresExplicitBulkOrDestructiveConfirmation', 'RequiresExplicitBulkOrDestructiveConfirmation')),
    explicitConfirmationText: str(pick(data, 'explicitConfirmationText', 'ExplicitConfirmationText')),
    reviewToken: str(pick(data, 'reviewToken', 'ReviewToken')),
    executionEnabled: bool(pick(data, 'executionEnabled', 'ExecutionEnabled')),
    actions,
  };
}

export function normalizeJiraExecution(payload) {
  const data = unwrap(payload);
  if (!data || typeof data !== 'object') return null;
  return {
    previewId: str(pick(data, 'previewId', 'PreviewId')),
    revision: num(pick(data, 'revision', 'Revision')),
    projectId: str(pick(data, 'projectId', 'ProjectId')),
    planFingerprint: str(pick(data, 'planFingerprint', 'PlanFingerprint')),
    state: str(pick(data, 'state', 'State')),
    executionState: str(pick(data, 'executionState', 'ExecutionState')),
    executionEnabled: bool(pick(data, 'executionEnabled', 'ExecutionEnabled')),
    historicalOnly: bool(pick(data, 'historicalOnly', 'HistoricalOnly')),
    steps: listOf(data, 'steps').map((raw) => ({
      index: num(pick(raw, 'stepIndex', 'StepIndex')),
      actionIndex: num(pick(raw, 'actionIndex', 'ActionIndex')),
      operation: str(pick(raw, 'operation', 'Operation')),
      parentStepIndex: pick(raw, 'parentStepIndex', 'ParentStepIndex') ?? null,
      issueKey: str(pick(raw, 'issueKey', 'IssueKey')),
      state: str(pick(raw, 'state', 'State')),
      recoveryEligible: bool(pick(raw, 'recoveryEligible', 'RecoveryEligible')),
      resultIssueKey: str(pick(raw, 'resultIssueKey', 'ResultIssueKey')),
      httpStatus: pick(raw, 'httpStatus', 'HttpStatus') ?? null,
    })),
  };
}

export const createJiraWritePreview = (body) =>
  request(JW.preview, { method: 'POST', body, timeoutMs: 120000, retryOn401: false }).then(normalizeJiraWritePreview);
export const getJiraWritePreview = (previewId) =>
  request(JW.getPreview(previewId), { retryOn401: false }).then(normalizeJiraWritePreview);
export const reviseJiraWritePreview = (previewId, body) =>
  request(JW.revisePreview(previewId), { method: 'POST', body, timeoutMs: 120000, retryOn401: false }).then(normalizeJiraWritePreview);
export const resolveJiraWriteMetadata = (previewId, body) =>
  request(JW.metadata(previewId), { method: 'POST', body, timeoutMs: 120000, retryOn401: false }).then(normalizeJiraMetadata);
export const confirmJiraWritePreview = (previewId, body) =>
  request(JW.confirmPreview(previewId), { method: 'POST', body, retryOn401: false }).then(normalizeJiraWritePreview);
export const prepareJiraWriteExecution = (previewId, body) =>
  request(JW.prepareExecution(previewId), { method: 'POST', body, retryOn401: false }).then(normalizeJiraExecution);
export const stageJiraWriteExecution = (previewId, body) =>
  request(JW.stageExecution(previewId), { method: 'POST', body, retryOn401: false }).then(normalizeJiraExecution);
export const getJiraWriteExecution = (previewId) =>
  request(JW.execution(previewId), { retryOn401: false }).then(normalizeJiraExecution);
export const executeJiraWriteStep = (previewId, stepIndex, body) =>
  request(JW.executeStep(previewId, stepIndex), { method: 'POST', body, timeoutMs: 120000, retryOn401: false }).then(normalizeJiraExecution);
export const recoverJiraWriteStep = (previewId, stepIndex, body) =>
  request(JW.recoverStep(previewId, stepIndex), { method: 'POST', body, timeoutMs: 120000, retryOn401: false }).then(normalizeJiraExecution);
export const discardJiraWritePreview = (previewId, body) =>
  request(JW.discard(previewId), { method: 'POST', body, retryOn401: false });
