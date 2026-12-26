# SynTrace React ↔ Backend integration status

This report is based on the supplied `frontend/web` and ASP.NET Backend archives. It describes source-level integration only; it does not certify a deployed environment or a completed security release.

## Verified React integrations present in the supplied source

- **Authentication and authorization:** employee session handling, `GET /api/permissions/me`, permission-aware navigation/actions/routes, fail-closed permission loading, permission-revision cache invalidation, role permission editing, multi-role employee assignment, and isolated Platform Admin browser sessions.
- **Workspace:** dashboard statistics, clients, projects, employee directory, project membership, task/bug views, Jira mapping, GitHub activity, and onboarding flows where the supplied controllers expose matching endpoints.
- **Jarvis Chat:** authenticated history and message APIs, conversation title/pin/delete, SSE, cancellation, citations, request IDs, and Project Status Hub completion hints. The `assistantAnswerReady` event carries identifiers/status only; React must fetch protected conversation data through REST.
- **Knowledge Graph:** backend graph and neighbor APIs; React does not synthesize a production graph from unrelated client-side data.
- **Traceability:** project/evidence-scoped matrix and requirement detail/history, Jira/GitHub evidence, tests, defects, coverage, impact, delivery decisions and graph endpoints.
- **Jira Write:** preview/revision/metadata/confirmation/ledger workflow. Backend currently returns execution disabled; React must keep mutation execution unavailable.
- **Meeting AI:** existing notes, text/PDF source analysis, editing, review/approval and revision-bound Jira draft publication preparation/staging/recovery/completion. Staging stores a plan, not Jira issues. Actual publication execution remains disabled by the supplied Backend.
- **Notifications:** in-app inbox/read state/preferences via `/api/notifications`; `notificationsChanged` is a hint from `/hubs/notifications`.
- **Platform Admin:** separate operator login/session, cookie-based browser authentication, organization status and audit views. This is separate from Employee auth.
- **Meeting API groundwork:** `meetingRoomService.js`, `guestApiClient.js` and guest invitation helpers exist, but there is no completed live room UI.

## Exact SignalR split

| Hub | Purpose | Events / methods |
|---|---|---|
| `/hubs/notifications` | Employee notification refresh | `notificationsChanged` |
| `/hubs/project-status` | Project and meeting status; assistant completion hints | `WatchProject`, `UnwatchProject`, `WatchMeeting`, `UnwatchMeeting`, `ProjectStatusChanged`, `meetingRoomChanged`, `assistantAnswerReady` |

The signal payloads are refresh hints, not trusted business records. React fetches protected state from REST after receiving a hint. Reconnect must replay the active watches and refresh missed notification/history state.

## Intelligent Live Meetings — not implemented as a user flow yet

The Backend includes authenticated Meeting Room endpoints, anonymous Guest endpoints, invitation management, capabilities, participant management, consent, transcript, private Copilot, recovered answers, SignalR meeting events and finalization. React currently has service/token helper groundwork only. The supplied React source has no `livekit-client` dependency, no public `/meeting/join` route, no Guest Lobby/Room, no Employee/Host Room, no participant/invitation UI, and no finalization-to-existing-review navigation.

Do not expose invitation links as usable until the route is implemented outside the Employee auth guard, the LiveKit integration is built and tested, and the deployed `/web/meeting/join` route is verified over HTTPS. The intended URL shape is `/web/meeting/join#token=...`; never put the invitation token in a query string or browser storage.

## Confirmed backend-controlled limits / missing contracts

- Jira Write execution and Meeting publication execution are disabled by the supplied Backend. The React UI must not claim a mutation occurred.
- Employee refresh credentials are returned in JSON by the current auth API; React stores the rotating refresh token in `sessionStorage`. A Secure/HttpOnly/SameSite refresh cookie requires a Backend contract change.
- No dedicated Organization Settings controller/API was found.
- No dedicated actor-scoped assignable-role listing endpoint was found. Backend delegation remains authoritative; React does not invent a role list contract.
- No dedicated authorization-changed SignalR event was found. The UI refreshes its effective-permission snapshot on available hints and relies on Backend enforcement for every request.
- No server-side paginated Jira Write preview list endpoint was found; preview recovery is by known preview ID.
- The Backend invitation response contains the one-time token; no `PUBLIC_REACT_URL` configuration was found in the supplied Backend. React must construct the URL from the actual deployed origin and Vite base path after the public route exists.

## Source review and execution status

- JavaScript/JSX parser pass: 128 `.js`/`.jsx` source/config files, zero syntax diagnostics after two syntax repairs.
- Relative import resolution: 338 relative imports checked, zero unresolved local targets.
- Secure UUID helper smoke checks: 3/3 passed.
- `npm run lint`, `npm test`, and `npm run build` were attempted but the supplied `node_modules` does not contain the `oxlint`, `vitest`, or `vite` executables.
- Offline dependency installation could not complete because a required package was not cached; npm registry audit was blocked by DNS (`EAI_AGAIN`).
- Docker CLI was unavailable in this environment. No Docker build was run.
- No authorized staging URL, tenant, employee/Platform Admin test accounts, or connected test Jira/GitHub identities were supplied. No live API, E2E, cross-tenant, IDOR, or penetration test is claimed.

See [IMPLEMENTATION-STATUS.md](./IMPLEMENTATION-STATUS.md), [SECURITY-VALIDATION-REPORT.md](./SECURITY-VALIDATION-REPORT.md), and [SECURITY-RISK-REGISTER.md](./SECURITY-RISK-REGISTER.md) for the detailed handoff and release blockers.
