# SynTrace Chat

The AI Assistant is maintained as an isolated feature under `src/components/Chat/`.

## Structure

- `ChatPage.jsx` — page-level state, conversation selection, source context, reply state and backend orchestration.
- `chat.css` — chat-specific layout, responsive behavior, motion and styling.
- `components/ChatSidebar.jsx` — conversation history, search, All/Pinned filters and conversation actions.
- `components/ChatHeader.jsx` — workspace scope, source panel and chat actions.
- `components/MessageThread.jsx` — ordered message list and per-message action wiring.
- `components/MessageBubble.jsx` — user/assistant message actions, copy, reply and retry presentation.
- `components/MessageContent.jsx` — safe lightweight Markdown rendering for assistant answers.
- `components/ChatComposer.jsx` — bounded message input, reply preview and send behavior.
- `components/ContextPanel.jsx` — on-demand source inspector drawer.
- `components/ChatIcons.jsx` — local SVG icon set.
- `data/chatDemoData.js` — suggested prompt shortcuts only; history and answers come from the authenticated API.

## Chat behavior

- Conversation history is searchable and filterable by All or Pinned.
- Pinning and display-name overrides are stored locally in this browser. Rename is explicitly local-only because the current API has no conversation-rename endpoint.
- Any loaded conversation can be exported as Markdown. If a conversation is not loaded, its messages are fetched from the existing messages endpoint before export.
- Conversations can be deleted through the existing backend DELETE endpoint, with a confirmation step.
- Each user and assistant message has a Reply action. It opens a contextual reply preview in the composer and sends the follow-up inside the same backend conversation, preserving the existing server-side thread context. The API does not expose a distinct reply-to-message relationship, so the quote annotation is a client-side presentation detail.
- Assistant answers render headings, lists, tables, quotes, fenced code and safe HTTP(S) links without injecting HTML.
- Error replies can be retried through the normal assistant ask endpoint.
- The message reading column and composer share the same desktop width; on narrow screens both use the available width.

## Backend integration

The chat uses only the currently available endpoints:

- `GET /api/assistant/conversations`
- `GET /api/assistant/conversations/{id}/messages`
- `POST /api/assistant/ask`
- `DELETE /api/assistant/conversations/{id}`

No unverified message-reaction, attachment-upload, server-side rename, or cancel-generation endpoints are assumed. The frontend does not fabricate assistant answers. Source references come from the assistant service response.
