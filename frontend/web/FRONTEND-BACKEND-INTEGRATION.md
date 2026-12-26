# SynTrace React ↔ ASP.NET API integration

This folder contains the React web client only. The Backend, AI service, Flutter app, and shared edge gateway are separate deliverables and were not modified.

## API origin and deployment base

- The browser API client appends `/api/...` to the configured API origin.
- `VITE_API_URL` is an origin only. Do not append `/api`, `/web`, `/scalar`, a path, query, or fragment.
- For same-origin deployment behind the shared gateway, leave `VITE_API_URL` empty.
- For React under the shared gateway, build with `VITE_BASE_PATH=/web/`. The gateway must serve the built files at `/web/` and use an SPA fallback to `/web/index.html` for browser routes.
- Keep machine-specific values in ignored `.env.development.local` / `.env.production`; do not put server secrets in Vite variables.

## Current API areas wired in React

| Area | Backend route family | React source |
|---|---|---|
| Employee auth | `/api/auth/*` | `services/authService.js`, `services/apiClient.js` |
| Effective permissions and roles | `/api/permissions/*`, `/api/roles/*` | `services/permissionsService.js`, `context/PermissionsContext.jsx` |
| Employee and onboarding | `/api/Employee/*`, `/api/employees/*`, `/api/onboarding/*` | `services/workspaceService.js`, `features/onboarding/` |
| Dashboard, tasks and bugs | `/api/dashboard/*`, `/api/tasks/*`, `/api/bugs/*`, project Jira routes | `features/tasks/`, workspace pages |
| Jarvis | `/api/assistant/*` | `services/chatService.js`, `components/Chat/` |
| Knowledge Graph | `/api/knowledge-graph/*` | `components/Workspace/pages/KnowledgeGraph/` |
| Traceability | `/api/traceability/requirements/*`, GitHub candidate routes | `features/traceability/` |
| Jira Write | `/api/integrations/jira/write/*` | `features/jirawrite/` |
| Meeting Notes / AI review | `/api/meetings/*` | `services/meetingAIService.js`, Meeting AI component |
| Meeting draft publication | `/api/meetings/{id}/drafts/{draftId}/publish/*`, `/publication/*` | `features/publication/` |
| In-app notifications | `/api/notifications/*` | `features/notifications/` |
| Platform Admin | `/api/platform/auth/*`, `/api/platform/organizations/*`, `/api/platform/audit` | `features/platform/` |

The supplied Backend archive is the source of truth for endpoint shapes. `IMPLEMENTATION-STATUS.md` records the reviewed gaps; this table does not imply every endpoint has been exercised against a live deployment.

## Meeting AI and Jira draft publication

Meeting Notes / Meeting AI remains separate from LiveKit calls. It supports the existing source submission, offline analysis, document editing, review/approval, and the newer revision-bound draft review and publication preparation workflow.

The current publication sequence is:

1. `POST /api/meetings/{id}/drafts/{draftId}/publish/prepare` using the current `expectedRevision`, a stable `requestId`, selected issue type IDs, and explicit assignee choices by Jira `accountId` where required.
2. `POST .../publish/stage` with the matching preparation fingerprint and same operation identity. Stage persists a plan only; it does not create Jira issues.
3. Read `GET .../publication` after conflicts/reloads and render the durable state.
4. Execute/recover individual steps and call `POST .../publication/complete` only when the Backend enables those operations.

Never auto-retry `sending` or `outcomeUnknown`. On 409, reload the meeting and prepare again instead of submitting stale revisions. If `published=true` but `aiCompletionSynced=false`, call the completion synchronization endpoint; do not recreate issues. The supplied Backend currently disables actual publication execution.

The existing Meeting AI review endpoint is `POST /api/meetings/{id}/drafts/{draftId}/review`, with `expectedRevision` and `action` (`save` / `approve`). Review/approval and Jira publication are separate operations.

## Intelligent Live Meetings contracts (service groundwork only)

The Backend exposes:

- Authenticated employee Meeting Room APIs under `/api/meeting-rooms` for create/list/get/start/join/leave/end/cancel.
- Host invitation create/list/revoke under `/api/meeting-rooms/{id}/invitations`.
- Meeting capabilities, participant list/removal, own consent, transcript, Copilot state/actions/recovered answer, and finalization under `/api/meeting-rooms/{id}`.
- Anonymous Guest join/consent/leave under `/api/meeting-guests`.

React has an independent `guestApiClient.js` that omits Employee authorization and browser cookies, plus secure 32-byte guest session token generation and fragment-only invitation helpers. However, this is not a delivered user flow: no LiveKit client SDK, public `/meeting/join` route, Guest Lobby/Room, Host Room, invitation management UI, transcript/Copilot UI, or finalization screen flow is present yet. Do not create or share production invitation links until the LiveKit phase is completed and the deployed guest path is verified.

The guest token must be read from `window.location.hash`, removed from the URL immediately, kept only in component memory, and never stored in `localStorage` / `sessionStorage`, query parameters, analytics or logs. Guest requests must remain anonymous and isolated even if the same browser has an Employee session. The LiveKit access token is short-lived and must be held only in memory; LiveKit API secrets never belong in React.

## SignalR contract

- `/hubs/notifications`: `notificationsChanged` indicates inbox state should refresh.
- `/hubs/project-status`: `WatchProject`, `UnwatchProject`, `WatchMeeting`, `UnwatchMeeting`; events include `ProjectStatusChanged`, `meetingRoomChanged`, and ID/status-only `assistantAnswerReady`.

SignalR payloads are hints. Load authoritative data from protected REST endpoints after checking the current effective permissions. After reconnect, re-watch the active project/meeting and refresh the inbox/history that may have changed while disconnected. Disconnect both hubs when the Employee session is reset.

## Security constraints and known Backend contract gaps

- The Employee auth API currently returns the rotating refresh token in JSON; browser storage is less safe than a Secure/HttpOnly/SameSite refresh cookie. React keeps it tab-scoped in `sessionStorage` pending a Backend contract change.
- Platform Admin has a separate cookie-based session and must not share Employee tokens or permission context.
- Guest APIs are anonymous by contract and must not inherit Employee Authorization headers or ambient cookies.
- No dedicated organization settings API or actor-scoped assignable-role list endpoint was found in the supplied Backend.
- No dedicated authorization-changed hub event was found; Backend request authorization remains authoritative.
- Jira Write and Meeting publication execution are disabled in the supplied Backend; React cannot override this.

## Validation

The source review and failed-to-run commands are reported in `SECURITY-TEST-EVIDENCE.md` and `SECURITY-VALIDATION-REPORT.md`. A successful parser/import pass does not substitute for `npm run lint`, `npm test`, `npm run build`, a Docker build, live contract checks, or a staging penetration test.
