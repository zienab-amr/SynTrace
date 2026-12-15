import { ENDPOINTS } from '../config/api.js';
import { request } from './apiClient.js';

// Complete request contract used by the current Assistant backend. Optional fields
// are omitted only when undefined; explicit null values are preserved.
export const chatService = {
  listConversations: () => request(ENDPOINTS.assistantConversations),
  getMessages: (id) => request(`${ENDPOINTS.assistantConversations}/${encodeURIComponent(id)}/messages`),
  ask: (payload, options = {}) => {
    const { signal: payloadSignal, ...input } = payload || {};
    const body = { question: input.question, conversationId: input.conversationId ?? null };
    for (const key of ['clientMessageId', 'appendToMessageId', 'editedMessageId', 'quotedExcerpts', 'transcript', 'meetingDate']) {
      if (input[key] !== undefined) body[key] = input[key];
    }
    return request(ENDPOINTS.assistantAsk, {
      method: 'POST', body, signal: options.signal || payloadSignal,
      timeoutMs: 100000, retryOn401: false,
    });
  },
  deleteConversation: (id) => request(`${ENDPOINTS.assistantConversations}/${encodeURIComponent(id)}`, { method: 'DELETE' }),
};
