import { request } from '../../services/apiClient.js';
import { bool, listOf, num, pick, str, unwrap } from '../../lib/unwrap.js';
import { secureUuid } from '../../lib/secureUuid.js';

const base = '/api/meeting-rooms';
const path = (id, suffix = '') => `${base}/${encodeURIComponent(id)}${suffix}`;
const query = (values) => {
  const params = new URLSearchParams();
  Object.entries(values).forEach(([key, value]) => {
    if (value !== undefined && value !== null && value !== '') params.set(key, String(value));
  });
  return params.toString();
};
const pageQuery = (page = 1, pageSize = 20) => `?${query({ page, pageSize })}`;

export const createSecureRequestId = () => secureUuid();

export function normalizeMeetingRoom(payload) {
  const raw = unwrap(payload) || {};
  return {
    id: str(pick(raw, 'id', 'Id')),
    projectId: str(pick(raw, 'projectId', 'ProjectId')),
    title: str(pick(raw, 'title', 'Title')),
    hostEmployeeId: str(pick(raw, 'hostEmployeeId', 'HostEmployeeId')),
    isHost: bool(pick(raw, 'isHost', 'IsHost')),
    status: str(pick(raw, 'status', 'Status')),
    processingStatus: str(pick(raw, 'processingStatus', 'ProcessingStatus')),
    createdAtUtc: str(pick(raw, 'createdAtUtc', 'CreatedAtUtc')),
    startedAtUtc: str(pick(raw, 'startedAtUtc', 'StartedAtUtc')),
    endedAtUtc: str(pick(raw, 'endedAtUtc', 'EndedAtUtc')),
  };
}
export function normalizeMeetingPage(payload) {
  const raw = unwrap(payload) || {};
  const items = listOf(raw, 'items').map(normalizeMeetingRoom);
  return {
    items,
    page: num(pick(raw, 'page', 'Page'), 1),
    pageSize: num(pick(raw, 'pageSize', 'PageSize'), 20),
    totalCount: num(pick(raw, 'totalCount', 'TotalCount'), items.length),
  };
}
export function normalizeJoinResponse(payload) {
  const raw = unwrap(payload) || {};
  const serverUrl = str(pick(raw, 'serverUrl', 'ServerUrl'));
  const participantToken = str(pick(raw, 'participantToken', 'ParticipantToken'));
  let mediaUrl;
  try { mediaUrl = new URL(serverUrl); } catch { /* handled below */ }
  if (!mediaUrl || mediaUrl.protocol !== 'wss:' || !mediaUrl.hostname || mediaUrl.username || mediaUrl.password || mediaUrl.search || mediaUrl.hash || !participantToken.trim()) {
    throw new Error('The meeting service returned an invalid media connection response.');
  }
  return {
    meetingId: str(pick(raw, 'meetingId', 'MeetingId')),
    participantId: str(pick(raw, 'participantId', 'ParticipantId')),
    participantIdentity: str(pick(raw, 'participantIdentity', 'ParticipantIdentity')),
    displayName: str(pick(raw, 'displayName', 'DisplayName')),
    isHost: bool(pick(raw, 'isHost', 'IsHost')),
    transcriptionConsent: pick(raw, 'transcriptionConsent', 'TranscriptionConsent') ?? null,
    serverUrl,
    participantToken,
    expiresAt: str(pick(raw, 'expiresAt', 'ExpiresAt')),
  };
}
export const normalizeCapabilities = (payload) => {
  const raw = unwrap(payload) || {};
  return {
    isHost: bool(pick(raw, 'isHost', 'IsHost')),
    canJoin: bool(pick(raw, 'canJoin', 'CanJoin')),
    canManageParticipants: bool(pick(raw, 'canManageParticipants', 'CanManageParticipants')),
    canManageInvitations: bool(pick(raw, 'canManageInvitations', 'CanManageInvitations')),
    canUseCopilot: bool(pick(raw, 'canUseCopilot', 'CanUseCopilot')),
    canReadTranscript: bool(pick(raw, 'canReadTranscript', 'CanReadTranscript')),
  };
};
export const normalizeInvitation = (payload) => {
  const raw = unwrap(payload) || {};
  const invitation = pick(raw, 'invitation', 'Invitation') || raw;
  return {
    id: str(pick(invitation, 'id', 'Id')),
    createdAtUtc: str(pick(invitation, 'createdAtUtc', 'CreatedAtUtc')),
    expiresAtUtc: str(pick(invitation, 'expiresAtUtc', 'ExpiresAtUtc')),
    revokedAtUtc: str(pick(invitation, 'revokedAtUtc', 'RevokedAtUtc')),
    maxUses: num(pick(invitation, 'maxUses', 'MaxUses')),
    useCount: num(pick(invitation, 'useCount', 'UseCount')),
    invitationToken: str(pick(raw, 'invitationToken', 'InvitationToken')),
  };
};
export const normalizeInvitationPage = (payload) => {
  const raw = unwrap(payload) || {};
  const items = listOf(raw, 'items').map((item) => normalizeInvitation({ invitation: item }));
  return { items, page: num(pick(raw, 'page', 'Page'), 1), pageSize: num(pick(raw, 'pageSize', 'PageSize'), 20), totalCount: num(pick(raw, 'totalCount', 'TotalCount'), items.length) };
};
export const normalizeParticipantPage = (payload) => {
  const raw = unwrap(payload) || {};
  const items = listOf(raw, 'items').map((item) => ({
    id: str(pick(item, 'id', 'Id')),
    participantIdentity: str(pick(item, 'participantIdentity', 'ParticipantIdentity')),
    displayName: str(pick(item, 'displayName', 'DisplayName')),
    kind: str(pick(item, 'kind', 'Kind')),
    isHost: bool(pick(item, 'isHost', 'IsHost')),
    firstJoinedAtUtc: str(pick(item, 'firstJoinedAtUtc', 'FirstJoinedAtUtc')),
    lastLeftAtUtc: str(pick(item, 'lastLeftAtUtc', 'LastLeftAtUtc')),
    removedAtUtc: str(pick(item, 'removedAtUtc', 'RemovedAtUtc')),
  }));
  return { items, page: num(pick(raw, 'page', 'Page'), 1), pageSize: num(pick(raw, 'pageSize', 'PageSize'), 50), totalCount: num(pick(raw, 'totalCount', 'TotalCount'), items.length) };
};
export const normalizeTranscript = (payload) => {
  const raw = unwrap(payload) || {};
  const items = listOf(raw, 'items').map((item) => ({
    id: str(pick(item, 'id', 'Id')),
    sequenceNumber: num(pick(item, 'sequenceNumber', 'SequenceNumber')),
    participantId: str(pick(item, 'participantId', 'ParticipantId')),
    displayName: str(pick(item, 'displayName', 'DisplayName')),
    startOffsetMs: num(pick(item, 'startOffsetMs', 'StartOffsetMs')),
    endOffsetMs: num(pick(item, 'endOffsetMs', 'EndOffsetMs')),
    text: str(pick(item, 'text', 'Text')),
    language: str(pick(item, 'language', 'Language')),
    receivedAtUtc: str(pick(item, 'receivedAtUtc', 'ReceivedAtUtc')),
  }));
  return { items, nextAfter: num(pick(raw, 'nextAfter', 'NextAfter')), hasMore: bool(pick(raw, 'hasMore', 'HasMore')) };
};
export const normalizeCopilot = (payload) => {
  const raw = unwrap(payload) || {};
  return {
    meetingId: str(pick(raw, 'meetingId', 'MeetingId')),
    meetingStatus: str(pick(raw, 'meetingStatus', 'MeetingStatus')),
    processingStatus: str(pick(raw, 'processingStatus', 'ProcessingStatus')),
    isBusy: bool(pick(raw, 'isBusy', 'IsBusy')),
    transcriptSequence: num(pick(raw, 'transcriptSequence', 'TranscriptSequence')),
    analyzedSequence: num(pick(raw, 'analyzedSequence', 'AnalyzedSequence')),
    recoveredAnswerOperationId: str(pick(raw, 'recoveredAnswerOperationId', 'RecoveredAnswerOperationId')),
    error: str(pick(raw, 'error', 'Error')),
    evidenceScopeId: str(pick(raw, 'evidenceScopeId', 'EvidenceScopeId')),
    suggestions: listOf(raw, 'suggestions').map((item) => ({
      id: str(pick(item, 'id', 'Id')),
      kind: str(pick(item, 'kind', 'Kind')),
      text: str(pick(item, 'text', 'Text')),
      quote: str(pick(item, 'quote', 'Quote')),
      lines: listOf(item, 'lines').map(Number),
      done: bool(pick(item, 'done', 'Done')),
      ref: pick(item, 'ref', 'Ref') ?? null,
    })),
  };
};
export const normalizeCopilotAnswer = (payload) => {
  const raw = unwrap(payload) || {};
  const answer = pick(raw, 'answer', 'Answer');
  const text = pick(answer, 'text', 'Text');
  return typeof text === 'string' && text.trim() ? text : '';
};
export const normalizeCopilotAction = (payload) => ({ ...normalizeCopilot(payload), answer: normalizeCopilotAnswer(payload) });
export const normalizeFinalization = (payload) => {
  const raw = unwrap(payload) || {};
  return {
    meetingId: str(pick(raw, 'meetingId', 'MeetingId')),
    meetingStatus: str(pick(raw, 'meetingStatus', 'MeetingStatus')),
    processingStatus: str(pick(raw, 'processingStatus', 'ProcessingStatus')),
    transcriptSequence: num(pick(raw, 'transcriptSequence', 'TranscriptSequence')),
    captureSealedAtUtc: str(pick(raw, 'captureSealedAtUtc', 'CaptureSealedAtUtc')),
    captureIncomplete: bool(pick(raw, 'captureIncomplete', 'CaptureIncomplete')),
    analysisSourceId: str(pick(raw, 'analysisSourceId', 'AnalysisSourceId')),
    isBusy: bool(pick(raw, 'isBusy', 'IsBusy')),
    error: str(pick(raw, 'error', 'Error')),
  };
};

export const listMeetingRooms = (projectId, page = 1, pageSize = 20) =>
  request(`${base}?${query({ projectId, page, pageSize })}`, {}).then(normalizeMeetingPage);
export const getMeetingRoom = (id) => request(path(id), {}).then(normalizeMeetingRoom);
export const createMeetingRoom = (projectId, title, requestId) => {
  if (!String(projectId || '').trim()) throw new Error('Choose a project before creating a meeting.');
  if (!String(title || '').trim()) throw new Error('Enter a meeting title before creating a meeting.');
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(String(requestId || ''))) {
    throw new Error('Create and retain one secure request ID for this meeting attempt before retrying.');
  }
  return request(base, { method: 'POST', body: { projectId, title: title.trim(), requestId }, retryOn401: false }).then(normalizeMeetingRoom);
};
export const startMeetingRoom = (id) => request(path(id, '/start'), { method: 'POST', retryOn401: false }).then(normalizeMeetingRoom);
export const cancelMeetingRoom = (id) => request(path(id, '/cancel'), { method: 'POST', retryOn401: false }).then(normalizeMeetingRoom);
export const joinMeetingRoom = (id, transcriptionConsent) => {
  if (transcriptionConsent !== true && transcriptionConsent !== false) throw new Error('Choose transcription consent explicitly before the first join.');
  return request(path(id, '/join'), { method: 'POST', body: { transcriptionConsent }, retryOn401: false }).then(normalizeJoinResponse);
};
// Reacquire an expired employee LiveKit participant token without changing the previously recorded consent.
export const rejoinMeetingRoom = (id) =>
  request(path(id, '/join'), { method: 'POST', body: { transcriptionConsent: null }, retryOn401: false }).then(normalizeJoinResponse);
export const leaveMeetingRoom = (id) => request(path(id, '/leave'), { method: 'POST', retryOn401: false });
export const endMeetingRoom = (id) => request(path(id, '/end'), { method: 'POST', retryOn401: false }).then(normalizeMeetingRoom);

export const getMeetingCapabilities = (id) => request(path(id, '/capabilities'), {}).then(normalizeCapabilities);
export const listMeetingParticipants = (id, page = 1, pageSize = 50) => request(path(id, `/participants${pageQuery(page, pageSize)}`), {}).then(normalizeParticipantPage);
export const removeMeetingParticipant = (id, participantId) => request(path(id, `/participants/${encodeURIComponent(participantId)}/remove`), { method: 'POST', retryOn401: false });
export const updateOwnMeetingConsent = (id, transcriptionConsent) => request(path(id, '/consent'), { method: 'PUT', body: { transcriptionConsent }, retryOn401: false });

export const createMeetingInvitation = (id, { expiresInMinutes, maxUses }) =>
  request(path(id, '/invitations'), { method: 'POST', body: { expiresInMinutes, maxUses }, retryOn401: false }).then(normalizeInvitation);
export const listMeetingInvitations = (id, page = 1, pageSize = 20) => request(path(id, `/invitations${pageQuery(page, pageSize)}`), {}).then(normalizeInvitationPage);
export const revokeMeetingInvitation = (id, invitationId) => request(path(id, `/invitations/${encodeURIComponent(invitationId)}/revoke`), { method: 'POST', retryOn401: false });

export const getMeetingTranscript = (id, after = 0, take = 100) => request(path(id, `/transcript?${query({ after, take })}`), {}).then(normalizeTranscript);
export const getMeetingCopilot = (id) => request(path(id, '/copilot'), {}).then(normalizeCopilot);
export const askMeetingCopilot = (id, question) => request(path(id, '/copilot/ask'), { method: 'POST', body: { question }, timeoutMs: 180000, retryOn401: false }).then(normalizeCopilotAction);
export const dismissMeetingSuggestion = (id, suggestionId) => request(path(id, '/copilot/dismiss'), { method: 'POST', body: { suggestionId }, retryOn401: false }).then(normalizeCopilotAction);
export const wrapUpMeetingCopilot = (id) => request(path(id, '/copilot/wrap-up'), { method: 'POST', timeoutMs: 180000, retryOn401: false }).then(normalizeCopilotAction);
export const getRecoveredCopilotAnswer = (id, operationId) => request(path(id, `/copilot/recovered-answer/${encodeURIComponent(operationId)}`), {});

export const getMeetingFinalization = (id) => request(path(id, '/finalization'), {}).then(normalizeFinalization);

