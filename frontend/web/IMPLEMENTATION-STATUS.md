# SynTrace React Web — Implementation Status

**Source basis:** the React and Backend archives supplied in this conversation. This document separates source-level integration from deployed/runtime verification. It does not claim that a controller being present means its API is deployed or enabled.

## React feature coverage

| Scope | Current React state | Important conditions / remaining work |
|---|---|---|
| Dynamic RBAC & authorization | Integrated at source level | Uses `/api/permissions/me`, effective permission keys and revision invalidation; access fails closed. Delegation matches the Backend `CanDelegate` rule (the caller's `Roles.DelegateAll` grant or a permission already held by the caller). Backend remains authoritative. No dedicated actor-scoped assignable-role list endpoint was found. |
| Employees & organization | Integrated where contracts exist | Employee directory/create/edit/delete and multi-`roleIds` assignment, current profile, assigned roles and onboarding routes are represented. No Organization Settings controller/API exists in the supplied Backend archive; do not display editable controls as live without that contract. |
| Dashboard / Jira tasks / bugs | Integrated at source level | Uses server statistics and paginated `/api/tasks`, `/api/tasks/me`, `/api/bugs`, and project Jira issue/bug routes. Task detail fetch is gated by `Jira.Read`; otherwise only the authorized row projection is shown. |
| Jarvis Chat | Integrated at source level | Server history/title/pin/delete, ask + SSE, cancellation routes, quoted context, edit via `editedMessageId`, citations, background completion hint and protected REST reload. Pin body now uses the Backend-required `isPinned`. `assistantAnswerReady` payload is treated as IDs/status only. |
| Knowledge Graph | Integrated at source level | Uses `/api/knowledge-graph` and `/neighbors`; the gateway is the data source rather than `buildGraphData` from local workspace collections. |
| Requirements Traceability | Integrated at source level | Project/evidence-aware matrix, history, Jira/GitHub links/candidates, test cases/executions, defects, coverage, impact, delivery/decisions and graph routes are represented. Backend DTO/paging shapes were checked against the supplied controllers. Test-case, test-execution and delivery-decision retries now retain the same secure request ID for an identical in-memory payload after an ambiguous response. |
| Jira Write Agent | Workflow integrated; execution disabled | Preview, revision, metadata, validation, explicit confirmation, ledger/recovery state are present. The supplied Backend reports execution disabled, so React must not create Jira issues or claim success. No server-side preview list endpoint was found. |
| Meeting AI / Meeting Notes | Integrated at source level | Existing notes, online/offline transcript input, text-based PDF input, analysis, editing, review, approval, requirement memory and PDF export are retained. Draft save/approve uses expected revision. Jira publication uses prepare/stage/ledger/execute/recover/complete contracts; staging saves a plan only, and actual execution is disabled in the supplied Backend. |
| Notifications | Integrated at source level | In-app inbox, unread count, mark read/all, preferences and `notificationsChanged` hint on `/hubs/notifications`. |
| Platform Admin | Integrated at source level | Isolated `/platform` route/auth/session and cookie-based contract; it is not mounted inside Employee auth/permissions/realtime providers. Runtime MFA/session isolation still requires staging validation. |
| Personal/company OAuth integrations | Existing UI/API integration present | Jira/GitHub connect, callbacks, identity/mapping and reconnect paths need live regression with configured test integrations; none were supplied for this review. |


## Changes in this delivery

- Fixed ngrok detection for same-origin deployments: when `VITE_API_URL` is empty, the frontend now checks the browser hostname and applies `ngrok-skip-browser-warning: true` for recognized ngrok hostnames. Explicit API origins continue to be checked as before.
- Hardened Employee API response parsing so an HTTP 200 HTML gateway/interstitial response is surfaced as an API error instead of being treated as successful JSON data. Invalid JSON is also surfaced instead of silently becoming `null`.
- Applied equivalent non-JSON/HTML gateway validation to the separate guest and Platform Admin API clients. The guest client still accepts the backend's documented `204 No Content` leave response. The ngrok header is also configured for both SignalR clients where the transport supports custom headers.
- Added focused tests for ngrok hostname classification, HTML gateway response rejection, and guest leave response handling. These tests are added but could not be executed in this environment because the installed dependencies are incomplete and npm registry access timed out.

## Intelligent Live Meetings

The supplied Backend source contains these contract areas: Meeting Rooms create/get/list/start/join/leave/end/cancel; invitation create/list/revoke; anonymous Guest join/consent/leave; capabilities; participant list/removal; employee consent; transcript pagination; private Copilot get/ask/dismiss/wrap-up/recovered answer; Project Status Hub `WatchMeeting` / `UnwatchMeeting` and `meetingRoomChanged`; and finalization.

React currently has only service groundwork (`meetingRoomService`, `guestApiClient`, `guestLink`) for this scope. The meeting API service helpers now require a caller-retained secure UUID for room creation, enforce an explicit true/false consent on first employee join, and expose a separate null-consent token rejoin helper. The following are **not implemented as working React features yet**:

- `livekit-client` is not in `package.json` or `package-lock.json`.
- No employee Meeting Lobby / Live Room / video grid / participant control screen.
- No public `/meeting/join` route outside Employee auth.
- No Guest Lobby or Guest Live Room UI.
- No Meeting invitation management screen or copy/share workflow.
- No live transcript panel, private Copilot panel, active-meeting SignalR subscription lifecycle, or finalization-to-existing-Review navigation.
- No production guest URL has been tested. The intended shape after route implementation/deployment is `PUBLIC_ORIGIN/web/meeting/join#token=...`.

The existing Meeting AI text-input flow remains available and is not the same as a LiveKit meeting. Per the project's sequencing note, implement the LiveKit SDK and room UI after the existing React Web + Security scope is closed. Do not advertise invitations to external clients until the public route is deployed and verified.

## Security findings and deployment dependencies

- **P1 / Backend contract:** Employee refresh token is returned in JSON and currently stored by React in tab-scoped `sessionStorage`. The strong fix is a Backend-issued Secure/HttpOnly/SameSite cookie with matching CSRF/CORS behavior; React-only changes cannot provide equivalent protection while preserving the present API contract.
- **P1 / Validation:** no authorized staging URL, test tenant, test accounts, Platform Admin MFA account, or Jira/GitHub test connections were supplied. Cross-tenant, IDOR, privilege, OAuth and SignalR isolation tests are pending.
- **P1 / React + deployment:** public Guest Join route is missing; production `/web/meeting/join` reachability and HTTPS cannot be verified yet.
- **P1 / Build environment:** `oxlint`, `vitest` and `vite` are missing from the mounted `node_modules`; npm registry resolution failed. Production build, automated tests, Docker build and npm vulnerability audit remain unverified.
- **P2 / Backend contract:** no Organization Settings API and no actor-scoped assignable-role list endpoint were found.
- **P2 / SignalR:** no dedicated authorization-changed event exists in the supplied backend. Notification hints refresh the permission snapshot, and permission revision changes invalidate caches; backend enforcement remains the authority.
- **Backend feature switches:** actual Jira Write and Meeting Publication execution are disabled in the supplied Backend source. No frontend control can enable them safely.

## Checks run in this review environment

| Check | Result |
|---|---|
| TypeScript parser/transpile check for React `.js`/`.jsx` source plus Vite/Vitest config files | 128 files parsed; zero syntax diagnostics after fixing two malformed expressions in the working copy. |
| `node --check` on pure JavaScript source/config files | 67 files checked; zero syntax errors. |
| Relative import scan | 338 relative imports; zero unresolved local files after accounting for Vite query suffixes. |
| Secure UUID smoke check | 3 checks passed: UUID v4 shape, cryptographic fallback shape, and fail-closed when secure randomness is absent. |
| `npm run lint` | Blocked: `oxlint` not found. |
| `npm test` | Blocked: `vitest` not found. |
| `npm run build` | Blocked: `vite` not found. |
| `npm audit --omit=dev --audit-level=high` | Blocked: npm registry DNS resolution failed (`EAI_AGAIN`). |
| Docker build | Not run: Docker CLI/daemon unavailable in this environment. |
| Live API / E2E / penetration test | Not run: no authorized staging environment and test identities supplied. |

**Release state:** the React source has had contract corrections and static validation, but the project is not release-complete. Do not treat this archive as production-certified until dependencies are restored, tests/build/audit/Docker checks pass, the staging security matrix is executed, and the missing Live Meetings scope is implemented and verified.

## Latest backend coverage audit (current `sprint-5` HEAD)

The expanded matrix is in `FRONTEND-BACKEND-GAP-AUDIT.md`. The most important status changes are:

- **Live Meetings: Not implemented as a user-facing feature.** Backend room/guest/LiveKit contracts and frontend service groundwork exist, but the React host room, guest lobby/room, `/meeting/join` route, SDK integration and meeting event consumer are absent.
- **Employee self-profile editing: Implemented in this worktree at source level.** The profile popover now opens an edit form and saves first name, last name and phone through `PUT /api/Employee/me`; email is read-only. Runtime test is pending.
- **Company settings / workspace switching: Backend contract not found in the inspected public controllers.** Do not invent UI endpoints.
- **Browser push:** backend push-device support exists, but web push intent/support has not been confirmed; do not silently present it as available.
- **Realtime local development:** Vite `/hubs` WebSocket proxy was added; deployed CORS and gateway behavior still require environment verification.

Static syntax validation in this environment: 55 non-test JavaScript source files and `vite.config.js` passed `node --check`. Lint, tests and production build are blocked by incomplete mounted dependencies. No live backend, OAuth, SignalR or LiveKit runtime tests are claimed.

## Live Meetings frontend delivery update (2026-12-15)
Implemented the employee Live Meetings center and public guest join surface using the pre-existing meeting-room and guest API clients. Host UI covers room creation/lifecycle, capability-gated actions, participants/removal, invitations/revocation, transcript, Copilot suggestions and finalization status. Guest route is isolated from Employee authentication/permissions/SignalR and keeps the guest session in memory. Meeting realtime watch/unwatch is connected to the existing Project Status hub event.

The LiveKit media component is implemented against the official SDK's `Room`/track APIs and includes mic, camera, screen share, remote/local video and audio handling. It remains inactive until the official `livekit-client` dependency is installed and an approved module entry is configured. Npm registry access timed out during this session; the manifest and lockfile were deliberately left consistent rather than adding a missing dependency. Live media and backend runtime behavior remain unverified.
