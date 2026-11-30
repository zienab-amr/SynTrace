# Assistant API handoff — SYNT-896

Scope: existing .NET backend contract for Flutter, React and the AI service. This document describes the implementation on sprint-4, not a new API proposal. Related: SYNT-780, SYNT-893, SYNT-894, SYNT-1111. Integration-owner sign-off and live verification are still required.

## 1. Public API (Flutter / React → .NET)

All routes below require the current user's SynTrace Bearer JWT. Never send a company ID, employee ID, provider identity, project grants or internal AI key from a frontend to establish authority.

| Method and route | Successful result |
| --- | --- |
| POST /api/assistant/ask | 200 with the final answer and persisted IDs |
| GET /api/assistant/conversations | 200, array of summaries, newest updated first |
| GET /api/assistant/conversations/{id}/messages | 200, array of messages ordered by sequenceNumber |
| DELETE /api/assistant/conversations/{id} | 204, no body |

An inaccessible, missing or other employee's conversation returns 404 on lookup/delete. A missing/invalid JWT can yield 401; project permission failures yield 403. The backend is authoritative for ownership and history.

### Start a turn

```json
{
  "question": "What is the status of SYNT-1111?",
  "clientMessageId": "a2bcfa2c-6a91-4ddb-8e54-1f0f5d772241"
}
```

Identifiers in this document illustrate the wire format only; use the actual IDs from the signed-in session and responses. Omit conversationId for a new chat. For a subsequent turn in an existing chat send its returned conversationId and generate a fresh UUID for clientMessageId. Legacy callers may omit clientMessageId, but then they cannot reliably append before the first response.

### Append before the answer arrives

```json
{
  "question": "ومين عليها؟",
  "clientMessageId": "ba64a0f7-7358-4a8a-bec7-7618f586e048",
  "appendToMessageId": "a2bcfa2c-6a91-4ddb-8e54-1f0f5d772241",
  "quotedExcerpts": ["Selected text from a previous answer"]
}
```

- appendToMessageId is the **first pending client UUID**, not a persisted messageId or a correlationId. Keep the same root for every append in that pending turn. Use the known conversationId if available; omit it if the new chat has not returned one.
- The backend persists the pending root before calling AI. A recognized pending append updates that same row, cancels the superseded generation, and sends prior questions in addedTo (oldest first), with the newest question in question.
- A recognized root already answered or failed is not replaced: a subsequent request creates a new turn in the resolved conversation. An unrecognized root can fall back to a new turn/chat. Do not treat append as a guaranteed exactly-once operation.
- Cancel or ignore superseded client responses and use a local request-generation guard. Cancellation of the HTTP connection alone does not prove that SQL was rolled back.
- At most six questions in one in-memory pending turn (root plus five appends). Each question is trimmed and limited to 1–2000 characters. Quoted excerpts are trimmed/deduplicated, at most five, each 1–1000 characters and 4000 characters total.
- Quoted excerpts are contextual text, not an authorization grant. They are passed to AI but are not stored as a separate field in the history DTO.

### Final answer

```json
{
  "conversationId": "3a0db66c-ecf0-4ed8-b74b-a110302fd781",
  "messageId": "e52720d3-1f79-4d6c-8dc8-22d2d14095ca",
  "status": "ok",
  "answer": "The ticket is In Review.",
  "links": [{"key": "SYNT-1111", "url": "<actual Jira issue URL>"}],
  "correlationId": "409093a457734267abb1e5a1f0f1bc26",
  "choices": [],
  "meeting": null
}
```

Use the returned conversationId and messageId for persistence and editing. The response is for the latest successful generation; it may represent merged questions. links are key/url pairs; do not require additional source metadata. choices can contain clarification options. meeting is an optional object for meeting-related replies. Render answer as text/Markdown in its language. A successful HTTP response can have an AI status such as no_results; do not confuse this with a transport error.

### Edit an answered turn

```json
{
  "conversationId": "3a0db66c-ecf0-4ed8-b74b-a110302fd781",
  "editedMessageId": "e52720d3-1f79-4d6c-8dc8-22d2d14095ca",
  "clientMessageId": "97be3bbf-cd19-47d5-9753-7bfbfba1e059",
  "question": "What remains for SYNT-1111?"
}
```

editedMessageId is a persisted answered message UUID. Requires conversationId, cannot be combined with appendToMessageId. History sent to AI includes only answered turns preceding the edited sequence. The old suffix is removed only when the new answer is saved successfully. Use the replacement messageId and reload history; sequence numbers are monotonic and can have gaps. Do not permanently erase the old UI history before a successful replacement. A failed edit can leave a pending/failed replacement row alongside the original history.

### History response

GET /api/assistant/conversations returns an array:

```json
[
  {
    "id": "3a0db66c-ecf0-4ed8-b74b-a110302fd781",
    "title": "What is the status of SYNT-1111?",
    "createdAt": "2026-11-30T08:00:00Z",
    "updatedAt": "2026-11-30T08:01:00Z",
    "preview": "The ticket is In Review."
  }
]
```

GET /api/assistant/conversations/{id}/messages returns an array:

```json
[
  {
    "id": "e52720d3-1f79-4d6c-8dc8-22d2d14095ca",
    "question": "What is the status of SYNT-1111?\nومين عليها؟",
    "answer": "The ticket is In Review.",
    "status": "answered",
    "links": [],
    "createdAt": "2026-11-30T08:00:00Z",
    "sequenceNumber": 1
  }
]
```

Persisted statuses: pending, answered, failed. These are distinct from the immediate AI response status. Render a pending or failed question without inventing an answer; preview comes from the latest answered row. History does not currently expose clientMessageId, correlationId, quotedExcerpts, choices or meeting metadata. Do not rely on these fields surviving a reload. SQL is the source of truth.

### Errors, timeout and retry

| HTTP status | Meaning / client action |
| --- | --- |
| 400 | Invalid input or AI request rejected; correct input |
| 401 | Missing/expired authentication; use normal auth handling, not an unconditional ask replay |
| 403 | Access denied / no accessible projects |
| 404 | Missing or unowned conversation/message |
| 409 | Duplicate root, edit/concurrency conflict or AI cancellation; refresh history before deciding whether to send again |
| 429 | Rate limit / pending store capacity; avoid immediate retries |
| 500 | Internal or AI configuration failure |
| 503 | AI unavailable or backend AI timeout |
| 502 / 504 | Possible upstream gateway failures; treat as service errors |

Application exceptions use application/problem+json with status, title and traceId (validation errors may include errors). Authentication, rate limiting and proxy errors need not have the same body. Do not require a custom message property.

Default backend AI timeout is 90 seconds (clamped to 1–180); AI deadline defaults to 75 seconds. Flutter currently uses a dedicated 110-second receive timeout and allow_retry=false for chat mutations. Keep client timeout above the actual backend budget and do not automatically retry ask. After uncertain delivery, refresh server history first. A deliberate new attempt uses a new client UUID; replay of a persisted root returns 409. Neither replay nor network cancellation is an exactly-once guarantee for append requests.

## 2. Internal contract (.NET → AI)

POST /ask with X-Internal-Api-Key and X-Correlation-Id. Only the backend supplies trusted identity and project grants. This is not a public frontend route.

```json
{
  "question": "ومين عليها؟",
  "companyId": "<authenticated company>",
  "employeeId": "<authenticated employee>",
  "employeeDisplayName": "<profile name>",
  "jiraAccountId": "<verified personal Jira account ID>",
  "githubUserId": 123456789,
  "githubLogin": "<verified personal GitHub login>",
  "conversationId": "3a0db66c-ecf0-4ed8-b74b-a110302fd781",
  "allowedProjects": ["SYNT"],
  "allowedSynTraceProjectIds": ["<authorized SynTrace project ID>"],
  "history": [],
  "addedTo": ["What is the status of SYNT-1111?"],
  "quotedExcerpts": ["Selected text from a previous answer"],
  "editedTurns": 50
}
```

- history contains answered question/answer pairs in chronological order; it is always sent, including an explicit empty array. Treat a supplied array as authoritative, never load unrelated process history. Backend sends the last three answered turns by default; meeting contract uses configured history count (default 20, clamped 1–30). Questions and answers are truncated to 2000 and 8000 characters respectively. AI schema limits must accommodate the configured count.
- editedTurns=50 is sent when history is empty for legacy memory reset compatibility. Do not reinterpret it as a user action or delete SQL data.
- addedTo has preceding pending questions only; it is not history. Merge it with question in order. Do not answer or save each superseded request separately.
- jiraAccountId, githubUserId and githubLogin may be null. Use verified personal identities, not organization connection or names. As of SYNT-1111 the backend emits the two GitHub fields; the AI AskRequest on the reviewed revision has not yet consumed them. AI owner must complete ID-based resolution and identity-aware caching in the separate AI bug.
- allowedSynTraceProjectIds is emitted when project-scope or meeting contract is enabled. allowedProjects normally contains Jira keys; when EnableMeetingContract is enabled it includes the combined meeting project scope.
- With EnableMeetingContract, backend also sends permissions with explicit canReadApprovedMeetings, canUseMeetingAgent, canApproveMeeting, canPublishJiraTasks (default deny). Optional transcript (up to 400000 characters) and meetingDate (up to 40 characters; requires transcript) are forwarded in that mode. Do not merge live transcript submissions into ordinary pending questions.

AI response: {status, answer, links:[{key,url}], correlationId, choices?, meeting?}. AI may include source, which the backend does not expose. For cancellation, DELETE /ask/{correlationId} with X-Internal-Api-Key returns 204; cancelled in-flight generation returns 409 when it can still respond. Backend cancellation is best-effort with a separate three-second timeout. AI 400/422 maps to backend 400, AI 401 to backend 500, AI 409 to backend 409, other failures to 503.

## 3. Review and live verification

Use the running SynTrace project and existing authorized accounts. No new automated test files, fixtures, dummy database or external deployment changes are required for this handoff.

1. Open a chat, ask about a real accessible ticket, confirm returned IDs and reopen the chat.
2. Send two or three rapid follow-ups before the first answer; confirm the newest answer and one merged history row when the root was recognized.
3. Send a follow-up after completion; confirm a new ordered row.
4. Edit an answered question; confirm prefix retained and suffix replaced only after success.
5. Interrupt a request or simulate a normal connectivity failure; refresh history, then deliberately retry if necessary. Confirm no automatic replay and clear error display.
6. Use existing separate authorized accounts to check that another employee/tenant cannot read, edit or delete the first user's history.
7. Ask a personal Jira/GitHub question after connecting personal accounts; confirm identity resolution. GitHub end-to-end acceptance depends on the AI owner's separate implementation.

Known implementation limits: pending coordination and cancellation registry are single-instance/in-memory; SQL stores pending roots. Restart recovery does not restore all original append/quote/edit metadata. Root insertion/append timing is not an unconditional delivery guarantee. Stale pending rows older than 15 minutes are marked failed by a five-minute cleanup loop. Native SQL Server concurrency and end-to-end behavior still need live verification.

Review owners: backend, Flutter and AI (React consumes the same public contract). Acceptance is pending their acknowledgment of payloads, timeouts, retry rules and edge cases. This document is not proof that live tests passed.
