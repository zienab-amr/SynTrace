import { ENDPOINTS } from '../config/api.js';
import { openStream, request } from './apiClient.js';
import { readSseStream } from '../lib/sse.js';

// Assistant ("Jarvis") contract. Everything that used to be a local preference (rename, pin) is server-side now, so
// it persists after logout/login and across devices. Browser AbortController only stops READING a response; it does
// NOT stop the backend: use cancelRequest / cancelMessage for that.
const ASK_FIELDS = ['clientMessageId', 'appendToMessageId', 'editedMessageId', 'quotedExcerpts', 'transcript', 'meetingDate'];

function askBody(input = {}) {
  const body = { question: input.question, conversationId: input.conversationId ?? null };
  for (const key of ASK_FIELDS) if (input[key] !== undefined) body[key] = input[key];
  return body;
}

const conversationPath = (id) => `${ENDPOINTS.assistantConversations}/${encodeURIComponent(id)}`;

export const chatService = {
  listConversations: (options = {}) => request(ENDPOINTS.assistantConversations, options),
  getMessages: (id, options = {}) => request(`${conversationPath(id)}/messages`, options),

  /** Non-streaming ask. Retrying with the SAME clientMessageId is safe: the backend de-duplicates it. */
  ask: (payload, options = {}) => request(ENDPOINTS.assistantAsk, {
    method: 'POST', body: askBody(payload), signal: options.signal, timeoutMs: 100000, retryOn401: false,
  }),

  /**
   * SSE ask. Calls onEvent({ name, json, data }) for each event and resolves when the stream ends.
   * Rejects with HttpError for non-2xx (e.g. 404/405/501 on older gateways: caller may fall back to ask()).
   */
  async askStream(payload, { signal, onEvent } = {}) {
    const stream = await openStream(`${ENDPOINTS.assistantAsk}/stream`, { method: 'POST', body: askBody(payload), signal });
    try { await readSseStream(stream.response, onEvent, { signal }); }
    finally { stream.release(); }
  },

  // Backend cancellation (stops generation server-side and releases the pending message).
  cancelRequest: (clientMessageId) => request(`${ENDPOINTS.assistantAsk.replace(/\/ask$/, '')}/requests/${encodeURIComponent(clientMessageId)}/cancel`, { method: 'POST' }),
  cancelMessage: (conversationId, messageId) => request(`${conversationPath(conversationId)}/messages/${encodeURIComponent(messageId)}/cancel`, { method: 'POST' }),

  renameConversation: (id, title) => request(`${conversationPath(id)}/title`, { method: 'PUT', body: { title } }),
  setPinned: (id, pinned) => request(`${conversationPath(id)}/pin`, { method: 'PUT', body: { isPinned: Boolean(pinned) } }),
  deleteConversation: (id) => request(conversationPath(id), { method: 'DELETE' }),
};

/**
 * Normalizes the different stream event names a gateway version may use into one small vocabulary:
 *   accepted  { conversationId, messageId }
 *   status    { text }                     live generation status ("Searching Jira…")
 *   delta     { text }                     answer text to append
 *   sources   { links }
 *   done      { result }                   final message payload (same shape as POST /ask)
 *   cancelled {}
 *   error     { message }
 */
export function interpretStreamEvent(event) {
  const name = String(event?.name || '').toLowerCase().replace(/[^a-z]/g, '');
  const json = event?.json && typeof event.json === 'object' ? event.json : null;
  const text = typeof json?.text === 'string' ? json.text : typeof json?.delta === 'string' ? json.delta : typeof json?.content === 'string' ? json.content : typeof event?.data === 'string' && !json ? event.data : '';
  if (['accepted', 'started', 'start', 'created', 'meta', 'init'].includes(name)) return { type: 'accepted', conversationId: json?.conversationId ?? json?.ConversationId, messageId: json?.messageId ?? json?.MessageId ?? json?.id };
  if (['status', 'generationstatus', 'progress', 'phase', 'thinking'].includes(name)) return { type: 'status', text: json?.status && typeof json.status === 'string' ? json.status : json?.message || text };
  if (['delta', 'token', 'chunk', 'content', 'message', 'answerdelta', 'text'].includes(name)) return { type: 'delta', text };
  if (['sources', 'links', 'citations'].includes(name)) return { type: 'sources', links: json?.links ?? json?.sources ?? (Array.isArray(json) ? json : []) };
  if (['done', 'complete', 'completed', 'final', 'end', 'answer'].includes(name)) return { type: 'done', result: json };
  if (['cancelled', 'canceled'].includes(name)) return { type: 'cancelled' };
  if (['error', 'failed', 'failure'].includes(name)) return { type: 'error', message: json?.message || json?.detail || text || 'The assistant could not complete this request.', status: json?.status };
  return { type: 'ignored' };
}
