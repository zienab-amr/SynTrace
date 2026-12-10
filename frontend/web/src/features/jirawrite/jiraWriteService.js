import { request } from '../../services/apiClient.js';
import { bool, listOf, num, pick, str, unwrap } from '../../lib/unwrap.js';
import { normalizePublication } from '../publication/meetingPublicationService.js';
import { JW } from './jiraWriteContract.js';

export function normalizeOperation(raw = {}, position = 0) {
  const type = String(pick(raw, 'type', 'Type', 'operation', 'Operation') || 'edit').toLowerCase();
  const assignee = pick(raw, 'assignee', 'Assignee') || {};
  const transition = pick(raw, 'transition', 'Transition') || {};
  return {
    id: str(pick(raw, 'id', 'Id'), String(position)),
    type,
    issueKey: str(pick(raw, 'issueKey', 'IssueKey', 'key', 'Key')),
    summary: str(pick(raw, 'summary', 'Summary', 'title', 'Title', 'description', 'Description')),
    issueType: str(pick(raw, 'issueTypeName', 'IssueTypeName', 'issueType', 'IssueType')),
    comment: str(pick(raw, 'comment', 'Comment', 'body', 'Body')),
    assignee: { accountId: str(pick(assignee, 'accountId', 'AccountId')), name: str(pick(assignee, 'displayName', 'DisplayName', 'name', 'Name')), verified: bool(pick(assignee, 'verified', 'Verified')) },
    transition: { id: str(pick(transition, 'id', 'Id')), name: str(pick(transition, 'name', 'Name')) },
    targetCount: num(pick(raw, 'targetCount', 'TargetCount'), 1),
    blockers: (pick(raw, 'blockers', 'Blockers') || []).map((item) => (typeof item === 'string' ? item : str(pick(item, 'message', 'Message')))).filter(Boolean),
  };
}

export function normalizeJiraWritePreview(payload) {
  const data = unwrap(payload);
  if (!data || typeof data !== 'object') return null;
  const operations = (pick(data, 'operations', 'Operations') || []).map(normalizeOperation);
  const risk = String(pick(data, 'risk', 'Risk', 'riskLevel', 'RiskLevel') || '').toLowerCase();
  const destructive = operations.some((item) => item.type === 'delete');
  const bulk = operations.some((item) => item.type === 'bulk' || item.targetCount > 1) || operations.length > 5;
  return {
    id: str(pick(data, 'previewId', 'PreviewId', 'id', 'Id')),
    revision: str(pick(data, 'revision', 'Revision')),
    status: str(pick(data, 'status', 'Status'), 'draft').toLowerCase(),
    instruction: str(pick(data, 'instruction', 'Instruction')),
    projectKey: str(pick(data, 'projectKey', 'ProjectKey')),
    operations,
    blockers: [...(pick(data, 'blockers', 'Blockers') || []).map((item) => (typeof item === 'string' ? item : str(pick(item, 'message', 'Message')))), ...operations.flatMap((item) => item.blockers)].filter(Boolean),
    // Elevated confirmation is required for bulk / destructive work. The server flag wins; the client only ever adds.
    elevated: bool(pick(data, 'requiresElevatedConfirmation', 'RequiresElevatedConfirmation')) || risk === 'high' || destructive || bulk,
    destructive, bulk,
    confirmed: bool(pick(data, 'confirmed', 'Confirmed')),
    executionId: str(pick(data, 'executionId', 'ExecutionId')),
    expired: bool(pick(data, 'expired', 'Expired', 'stale', 'Stale')),
  };
}

export const createJiraWritePreview = ({ instruction, projectKey }) => request(JW.previews, { method: 'POST', body: { instruction, projectKey: projectKey || undefined }, timeoutMs: 120000, retryOn401: false }).then(normalizeJiraWritePreview);
export const getJiraWritePreview = (previewId) => request(JW.preview(previewId)).then(normalizeJiraWritePreview);
export const listJiraWritePreviews = async () => listOf(await request(JW.previews), 'previews').map(normalizeJiraWritePreview).filter(Boolean);
export const reviseJiraWritePreview = (previewId, { revision, instruction }) => request(JW.revisePreview(previewId), { method: 'POST', body: { revision, instruction }, timeoutMs: 120000, retryOn401: false }).then(normalizeJiraWritePreview);
// Confirmation records consent for exactly this revision. It does NOT execute anything.
export const confirmJiraWritePreview = (previewId, { revision, elevatedPhrase }) => request(JW.confirmPreview(previewId), { method: 'POST', body: { revision, confirmed: true, ...(elevatedPhrase ? { elevatedConfirmation: elevatedPhrase } : {}) }, retryOn401: false }).then(normalizeJiraWritePreview);
export const prepareJiraWriteExecution = (previewId, { revision }) => request(JW.prepareExecution(previewId), { method: 'POST', body: { revision }, retryOn401: false }).then(normalizePublication);
export const stageJiraWriteExecution = (executionId, body) => request(JW.stageExecution(executionId), { method: 'POST', body, retryOn401: false }).then(normalizePublication);
export const getJiraWriteExecution = async (executionId) => {
  const payload = await request(JW.execution(executionId));
  const execution = normalizePublication(payload);
  const data = unwrap(payload) || {};
  // Historical entries may be redacted server-side: the UI shows only what the server returned.
  return execution && { ...execution, redacted: bool(pick(data, 'redacted', 'Redacted')), previewId: str(pick(data, 'previewId', 'PreviewId')) };
};
export const executeJiraWriteStep = (executionId, stepIndex, body) => request(JW.executeStep(executionId, stepIndex), { method: 'POST', body, timeoutMs: 120000, retryOn401: false });
export const recoverJiraWriteStep = (executionId, stepIndex, body) => request(JW.recoverStep(executionId, stepIndex), { method: 'POST', body, timeoutMs: 120000, retryOn401: false });
export async function listJiraWriteLedger() {
  return listOf(await request(JW.ledger), 'executions').map((raw) => ({
    id: str(pick(raw, 'executionId', 'ExecutionId', 'id', 'Id')), status: str(pick(raw, 'status', 'Status')), createdAt: str(pick(raw, 'createdAtUtc', 'CreatedAtUtc', 'createdAt', 'CreatedAt')),
    redacted: bool(pick(raw, 'redacted', 'Redacted')), summary: bool(pick(raw, 'redacted', 'Redacted')) ? '' : str(pick(raw, 'summary', 'Summary')),
  })).filter((item) => item.id);
}
