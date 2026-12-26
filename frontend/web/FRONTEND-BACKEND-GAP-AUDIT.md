# SynTrace Frontend ↔ Backend Gap Audit

**Repository:** `zienab-amr/SynTrace`  
**Branch inspected:** `sprint-5`  
**Branch HEAD inspected:** `b69a8aa79387342957d6faf880b2e85741b9d64d`  
**Scope:** Read-only backend inspection; frontend-only implementation changes.

## Executive result

The frontend already has substantial real API integration: authentication, effective permissions, employee/role management, projects/clients, dashboard statistics, tasks/bugs, Jarvis conversations and SSE, Knowledge Graph, requirements traceability, Jira/GitHub OAuth and repository mapping, Jira Write preview/execution/recovery, Meeting AI review/publication, notifications, onboarding, audit, and isolated Platform Admin.

It is **not yet production-verified as a complete frontend for the current backend**. The Live Meetings employee/guest UI and realtime event consumer have now been added in this worktree. The remaining confirmed gap is the official `livekit-client` dependency/lockfile and a configured LiveKit test environment; live audio/video has not been runtime-verified. These are integration/verification blockers, not evidence that the backend capability is absent.

## Confirmed backend capabilities and frontend coverage

| Backend capability | Frontend status | Evidence / notes |
|---|---|---|
| Auth login, refresh, logout, registration, OTP, password reset | Integrated in service/context layer | `AuthController` routes match `authService.js` and `registrationService.js`; refresh token is stored tab-scoped in `sessionStorage`, access token in memory because the API returns JSON tokens rather than an HttpOnly refresh cookie. Runtime verification still required. |
| Effective permissions | Integrated | `GET /api/permissions/me` is used by `PermissionsContext`; UI fails closed and uses effective permission keys rather than role-name bypasses. |
| Employees and role assignment | Integrated at source level | Employee list/create/update/delete and atomic role set endpoints are present in services/dialogs. Added a self-profile editor backed by `PUT /api/Employee/me` for first name, last name and phone; email remains read-only. |
| Roles and permission catalog | Integrated | Role CRUD, permission catalog, versioned role permission replacement and defaults are called by the Roles page. The dedicated meeting-permissions endpoint is a filtered view over the same role permission model; general role editor already covers the catalog. |
| Projects, clients, memberships, Jira project mapping | Integrated | Workspace services and project management dialogs call the corresponding APIs. |
| Dashboard statistics | Integrated | `/api/dashboard/statistics` is used; missing/forbidden data is shown as unavailable rather than fabricated. Some project lifecycle and meeting-note pipeline views are derived from actual returned records, not invented metrics. |
| Tasks and bugs | Integrated | `/api/tasks`, `/api/tasks/me`, `/api/bugs`, and project Jira issue/bug endpoints are represented in `tasksService.js`. |
| Jarvis conversations, history, rename, pin, delete, ask, SSE, cancel | Integrated in frontend code | Backend controller exposes matching routes. Draft IDs remain client-only; first ask omits `conversationId` until backend returns a real ID. The previously reported `options is not defined` reference is not present in the current `ChatPage.jsx`. Live backend verification remains outstanding. |
| Knowledge sources and Meeting AI | Integrated in frontend code | `/api/knowledge/sources` and `/api/meetings` contracts are used for sources, analysis, review, documents, live text-assist, PDF export and related project memory. |
| Knowledge Graph | Integrated | `KnowledgeGraphGatewayPage` calls the graph gateway/read service; no fabricated graph data is used as the production source. |
| Requirements traceability | Broadly integrated | Requirement list/matrix/detail/history, Jira/GitHub links, candidate picker, test cases/executions, defects, graph, coverage, impact and delivery decisions are present in the traceability service/page. |
| Jira and GitHub OAuth / repository integrations | Integrated in frontend code | Callback routes and provider allow-list validation exist; company/personal connections, pending completion, repositories, project mapping and sync status are wired. Provider configuration and live OAuth round-trips cannot be confirmed from source alone. |
| Jira Write Agent | Integrated in frontend code | Preview, revise, metadata, explicit confirm, prepare, stage, execute, recover and discard routes exist in `jiraWriteService.js` and the page. Execution must still be verified against a safe test Jira tenant. |
| Meeting draft publication | Integrated in frontend code | Prepare/stage/status/execute/recover/complete lifecycle exists and uses backend revision/request/fingerprint state. Needs test-environment execution to validate real response compatibility. |
| Notifications | Integrated | List, unread count, mark read, read all, preferences and `notificationsChanged` SignalR invalidation are present. |
| Platform Admin | Integrated and session-isolated | Separate platform API client uses backend HttpOnly cookie session; it does not share Employee bearer-token storage. |
| LiveKit live rooms and guests | **UI added; media dependency pending** | Employee room management, guest lobby, public `/meeting/join`, participant/invitation management, transcript/Copilot/finalization panels and a LiveKit media panel now use the existing service contracts. The official `livekit-client` dependency is still absent from the manifest/lockfile because npm registry access timed out; media cannot be marked runtime-ready until it is installed/configured and tested. |
| Meeting realtime updates | **Partially integrated** | Project hub supports `WatchMeeting`/`UnwatchMeeting`, backend emits `meetingRoomChanged`, and frontend has watch methods; no current React consumer subscribes to `meetingRoomChanged`. |
| Employee self-profile edit | Implemented in this worktree; runtime test pending | Profile popover now opens an edit form and saves first name, last name and phone through the backend's `PUT /api/Employee/me`; email is read-only. |
| Company settings / workspace switching | **No matching public contract found in inspected controllers** | Do not invent frontend endpoints. Treat as backend-blocked unless another supported contract exists outside the inspected API. |
| Browser push-device registration | Not surfaced in the web UI | Backend has push-device endpoints/services; confirm whether this is intended for the web client or only native/mobile clients before adding browser push. |

## Internal backend endpoints that should not become browser UI/API calls

Internal service-to-service controllers, webhook receivers, background workers, capture ingestion endpoints, and internal assistant/knowledge/traceability endpoints are not ordinary end-user UI capabilities. They should remain protected backend integration surfaces; the frontend should use the public controllers and services already provided.

## Production and realtime findings

- `VITE_BASE_PATH=/web/` and origin-only `VITE_API_URL` are represented in the frontend configuration. API routes are rooted at `/api`, independently of the React mount path.
- Same-origin ngrok detection is present in `src/config/api.js`; the normal API client, guest client, platform client, downloads, SSE and SignalR setup use the ngrok header where the browser transport supports custom headers.
- HTML gateway/interstitial responses are rejected instead of being treated as successful JSON API responses.
- Backend global CORS policy allows headers for normal API calls. The `ProjectStatusFrontend` SignalR policy is origin-allow-listed via `Cors:FrontendOrigins` and allows headers; the deployed frontend origin must be present in that backend configuration. This cannot be verified without the deployed configuration.
- **A local development integration defect was found and fixed in this worktree:** Vite proxied `/api` but not `/hubs`; SignalR negotiation/WebSocket requests therefore went to the Vite server instead of the backend when using the same-origin development configuration. `vite.config.js` now proxies `/hubs` to `VITE_API_PROXY_TARGET` with `ws: true`.
- The frontend centralizes ProjectStatusHub event names and the Live Meetings page now subscribes to `meetingRoomChanged`, watches/unwatches the active meeting and refreshes room/transcript/Copilot/finalization state.

## Verification performed

- Inspected current `sprint-5` branch HEAD and relevant backend controllers, contracts, services, SignalR hub and notifier source.
- Reviewed the frontend routes, service layer, auth/permission contexts, realtime clients and major feature pages.
- Node syntax checks passed for all non-test `.js` source files and `vite.config.js`. TypeScript `transpileModule` parsed all 64 JSX/TSX files with zero syntax diagnostics (syntax-only; not a full type check or browser execution).
- The existing `node_modules` copy is incomplete for this Linux environment: `oxlint` and `vitest` binaries are missing, and Vite/Rolldown cannot load its Linux native binding. Therefore lint, unit tests and production build did **not** run successfully.
- Attempting to resolve/install the LiveKit client package failed because this environment could not resolve `registry.npmjs.org` (`EAI_AGAIN`). The package and lockfile were not changed to an unverified/incomplete dependency graph.
- No live backend URL, test account, provider sandbox, or LiveKit deployment credentials were available to perform actual API/OAuth/SignalR/media integration tests. No production or destructive requests were made.

## Remaining blockers to call this complete

1. Install the official `livekit-client` dependency in a network-enabled environment, update the lockfile, and configure an approved same-origin/self-hosted ESM module entry for the media panel.
2. Obtain a non-production backend URL and test account with representative permissions, plus a configured LiveKit test room service and Jira/GitHub sandboxes, to validate real API payloads, CORS, OAuth, guest invitation lifecycle and media behavior.
3. Decide whether browser push is in scope; if yes, implement only against the existing push-device contract and supported browser permission model.
4. Restore/install the exact lockfile dependencies in a network-enabled environment and run `npm ci`, `npm run lint`, `npm test`, `npm run build`, and the configured production-base-path smoke tests.

**No backend files, mobile files, shared infrastructure files, Git commits, pushes, merges or deployments were changed.**

## Live Meetings UI implementation update — 2026-12-15

Added frontend-only surfaces under `src/features/meetings/`:
- Employee Live Meetings navigation is gated by `Meetings.ManageLiveSessions`.
- Project-scoped room listing and creation use the existing `/api/meeting-rooms` service contract and secure request IDs.
- Room details expose capability-gated start/cancel/end, explicit transcription consent, join/leave, participants and participant removal, invitation creation/revocation, guest-link generation, transcript retrieval, Copilot ask/dismiss, and finalization status.
- The employee room watches/unwatches the existing Project Status hub meeting channel and refreshes backend room/transcript/Copilot/finalization state on `meetingRoomChanged`.
- Public `/meeting/join` is mounted outside Employee Auth, Permissions, Notifications and SignalR providers. It consumes the invitation from the URL fragment, strips it from browser history, keeps the guest session token in component memory, uses the separate unauthenticated guest API client, and calls guest leave explicitly.
- A LiveKit media panel now supports room connect, local microphone/camera, screen share, and subscribed remote/local media tracks when the official LiveKit SDK module is configured.

**Remaining integration blocker:** the current frontend package manifest/lockfile still does not contain `livekit-client`. Registry access was unavailable during this task, so no unverified dependency or partial lockfile entry was added. Media UI therefore remains intentionally fail-closed until the official SDK is installed and `VITE_LIVEKIT_CLIENT_MODULE_URL` is configured to an approved ESM module. Backend-issued participant tokens are used; no LiveKit API secret is present in the browser. A production browser build and actual LiveKit media session still require dependency installation and an enabled non-production LiveKit environment.
