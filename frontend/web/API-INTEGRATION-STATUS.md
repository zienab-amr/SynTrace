# SynTrace React Web — API Integration Status

**Review target:** `sprint-5` at `b69a8aa79387342957d6faf880b2e85741b9d64d` (checked at the start of this delivery). **Frontend scope:** `frontend/web` only. Backend source was read as a contract reference; no backend file was changed and no live backend environment was available.

## Verified source-level contracts

| Area | Backend source contract inspected | React implementation state | Runtime verification |
|---|---|---|---|
| Employee API / auth | `AuthController`, `EmployeeController`, `CurrentPermissionsController` | Existing shared API client, auth services and effective-permission context; same-origin ngrok detection and HTML-response validation hardened in this delivery | Not run: no authorized staging URL or test account |
| Jarvis Chat | `AssistantController` and assistant services | Server conversation history, ask/SSE, cancellation, citations and protected history reload are implemented at source level; no synthetic `local-*` conversation IDs are used as backend resource IDs in the current flow | Not run against a live backend |
| Knowledge Graph | `KnowledgeGraphController` and graph DTO/contracts | Existing gateway-backed service and graph pages | Not run against a live backend |
| Traceability | `RequirementTraceabilityController` and related controllers/contracts | Existing project/evidence-scoped services and UI | Not run against a live backend |
| Jira Write / Meeting publication | Jira write authorization and meeting publication endpoints/services | Review/prepare/stage/recovery UI exists; source contract disables actual execution in the supplied backend state. UI must not claim a Jira issue was created or a publication executed when backend says execution is disabled | Not run; no Jira test tenant/provider authorization |
| Meeting AI | `MeetingsController` | Existing meeting analysis, notes, review and publication integration | Not run against a live backend |
| Live Meeting Rooms | `MeetingRoomsController` | `meetingRoomService.js` maps create/get/list/start/join/leave/end/cancel, capabilities, participants, invitations, consent, transcript, Copilot and finalization routes | Contract paths inspected; not runtime tested |
| Public Guest API | `MeetingGuestsController` (`AllowAnonymous`, rate-limited) | Separate `guestApiClient.js` maps join/consent/leave and does not attach Employee Authorization; URL/token helper keeps invitation in fragment. **No public React `/meeting/join` route or guest UI is wired yet.** | Not runtime tested |
| Meeting SignalR | `ProjectStatusHub` at `/hubs/project-status` | Project status client supports `WatchMeeting` / `UnwatchMeeting`; `meetingRoomChanged` contract is present in source | Not runtime tested; WebSocket/gateway behavior unverified |
| Notifications | Notification controller and Notification Hub contracts | Existing list/read/realtime integration | Not runtime tested |
| Platform Admin | Platform auth/admin controllers | Separate Platform session/client and route outside Employee providers | Not runtime tested; MFA/cookie behavior requires staging |
| Jira/GitHub OAuth | Jira and GitHub OAuth controllers | Existing callback and integration hub flows | Not runtime tested; provider configuration and consent required |

## Gateway and response validation

- `VITE_API_URL` is treated as an origin, not an `/api` or `/web` path. API endpoint paths remain rooted at `/api/...`.
- If `VITE_API_URL` is blank, the API is same-origin. The ngrok detection fix now checks `location.hostname` in this case.
- The shared API client, guest client and Platform Admin client reject HTML gateway pages instead of treating HTTP 200 as success.
- The browser request header must still be allowed by the real gateway CORS policy. No gateway configuration was changed. SignalR WebSocket custom-header behavior is not claimed as verified.

## Blockers / tests required

1. Provide an authorized staging URL, test employee, test tenant and Platform Admin test identity to verify login, refresh, permissions, account switching, RBAC, tenant isolation and platform cookie behavior.
2. Verify ngrok CORS preflight and inspect the actual outgoing `ngrok-skip-browser-warning` header for same-origin and explicit-origin deployments.
3. Verify the actual deployed API response content types, including Employee profile, SSE, binary downloads and OAuth plain-text redirect responses.
4. Implement and test the public `/web/meeting/join` route, guest lobby/room UI, employee meeting room UI and LiveKit client SDK before enabling invitation sharing. Backend endpoints exist in source, but the frontend does not yet provide the complete LiveKit experience.
5. Verify SignalR negotiation, WebSocket/SSE/long-polling fallback, `WatchMeeting` authorization and `meetingRoomChanged` delivery against staging.
6. Test Jira/GitHub OAuth with configured test providers; test execution and publication only in a disposable test tenant and only when backend feature flags allow it.

**No API call is marked runtime-tested in this report.** Presence of a controller or matching frontend service proves source-level contract alignment only.

## Latest audit additions

- Current `sprint-5` HEAD was rechecked at `b69a8aa79387342957d6faf880b2e85741b9d64d`.
- Backend source confirms `meetingRoomChanged` is emitted by `MeetingRoomNotifier` on `/hubs/project-status`; the frontend now centralizes this event name, but there is no Live Meetings React consumer yet.
- The backend `ProjectStatusFrontend` CORS policy is allow-listed through `Cors:FrontendOrigins` and permits custom headers. The deployed frontend origin must be included in that backend setting; runtime configuration was not available to verify it.
- Vite now proxies `/hubs` with WebSocket support to the configured local API proxy target. This fixes same-origin local development routing for SignalR.
- The backend exposes `PUT /api/Employee/me`; the profile popover now includes a self-profile edit form for first name, last name and phone. Runtime response validation is still pending.
- `FRONTEND-BACKEND-GAP-AUDIT.md` contains the expanded backend-to-frontend coverage matrix, missing public UI surfaces, internal endpoint boundaries, and exact verification blockers.

## Live Meetings UI wiring update (2026-12-15)
- Employee Live Meetings screen now consumes the existing meeting-room service for project-scoped list/create/get/start/cancel/join/leave/end, capabilities, participants, invitations, transcript, Copilot and finalization.
- The UI checks backend room capabilities before enabling host/participant actions and uses `Meetings.ManageLiveSessions` to expose the employee navigation item.
- The public guest route is outside Employee providers and uses only the separate guest API client with `credentials: omit`; invitation tokens are read from the URL fragment and removed from history; guest session tokens remain component-memory only.
- Project Status Hub `WatchMeeting`/`UnwatchMeeting` is tied to the selected room lifecycle; `meetingRoomChanged` refreshes room, transcript, Copilot and finalization data.
- Actual media requires official `livekit-client` installation and an approved ESM module URL. Registry access timed out in this environment, so no package/lockfile mutation was made. See `FRONTEND-BACKEND-GAP-AUDIT.md` for the remaining verification blocker.
