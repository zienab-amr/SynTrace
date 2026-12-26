# SynTrace React Web — QA Report

**Branch:** `sprint-5`  
**Inspected HEAD:** `b69a8aa79387342957d6faf880b2e85741b9d64d`  
**Scope:** `frontend/web` only.

## Commands executed in this environment

| Command | Result | Details |
|---|---|---|
| `node --check` on all non-test `src/**/*.js` files | <strong>Passed</strong> | 55 JavaScript source files checked; zero syntax errors. |
| `node --check vite.config.js` | <strong>Passed</strong> | Vite configuration syntax valid after adding the `/hubs` WebSocket proxy. |
| `node --check` on changed `src/realtime/hubContract.js` and other changed JS modules | <strong>Passed</strong> | No syntax errors. |
| `npm run lint` | Blocked | `oxlint` binary is not present in the mounted `node_modules`. |
| `npm test -- --reporter=dot` | Blocked | `vitest` binary is not present in the mounted `node_modules`. |
| `npm run build` | Blocked | Vite starts, but Rolldown cannot load its Linux native binding (`@rolldown/binding-linux-x64-gnu`); mounted dependencies are incomplete/platform-mismatched. |
| `npm install --package-lock-only ... livekit-client` | Blocked | npm registry DNS resolution failed (`EAI_AGAIN registry.npmjs.org`). No dependency or lockfile change was made. |

## Source-level checks and fixes

- Confirmed same-origin ngrok detection in `src/config/api.js` and response validation in the Employee, guest and Platform Admin API clients.
- Confirmed the `ngrok-skip-browser-warning` header is included by the shared API client for regular requests, SSE and binary downloads, and by the guest/platform clients. Both SignalR clients configure it for transports that support custom headers.
- Fixed local Vite development proxying: `/hubs` now proxies to `VITE_API_PROXY_TARGET` with `ws: true`, alongside `/api`; this prevents SignalR hub requests from being routed to Vite itself when using same-origin development configuration.
- Centralized ProjectStatusHub event names, including `meetingRoomChanged` and `assistantAnswerReady`, in `src/realtime/hubContract.js`.
- Added employee self-profile editing through the backend's `PUT /api/Employee/me` contract; email is read-only and first/last name plus optional phone are validated in the form.
- Reviewed backend controller/contract source for auth, permissions, assistant, dashboard, employee, knowledge, traceability, Jira/GitHub integrations, tasks, meetings, notifications, platform administration and SignalR.
- Confirmed the known `options is not defined` reference is not present in the current `ChatPage.jsx`; first-turn draft IDs are client-only and the first backend ask omits `conversationId` until the backend returns a real ID.

## Not run / not verified

- No successful `npm ci`, lint, Vitest suite or production build. JSX parsing for the changed React components remains unverified because the mounted Vite/Rolldown toolchain cannot start; Node's `--check` does not parse JSX.
- No browser E2E, UI interaction, accessibility or responsive test.
- No actual API request against a running test backend.
- No login/refresh/permission-revocation/account-switch integration test.
- No ngrok CORS preflight or deployed request-header inspection.
- No Jira/GitHub OAuth provider round-trip or safe Jira execution test.
- No SignalR connection/reconnect/event-delivery test.
- No LiveKit room/media/guest join test; the frontend room UI and SDK are not implemented.
- No IDOR, cross-tenant, privilege-escalation or penetration test.
- No Docker build or deployment.

## Release assessment

**Not production-ready / not release-certified.** Static JavaScript syntax checks passed, and the local `/hubs` proxy issue was fixed. Mandatory lint/test/build and live backend/provider/media validation remain blocked. See `FRONTEND-BACKEND-GAP-AUDIT.md` for the full coverage matrix and outstanding work.

## Live Meetings frontend update — 2026-12-15
- Added employee Live Meetings center, public guest join route outside employee providers, host room management, guest invitation workflow, participant management, transcript/Copilot/finalization views, and meeting SignalR watch lifecycle.
- Added LiveKit media panel for room connection, microphone, camera, screen share and remote/local media rendering when an approved SDK module is configured.
- `livekit-client` could not be installed because npm registry access timed out. The package manifest and lockfile were intentionally not modified to avoid an inconsistent install state. Until dependency installation and `VITE_LIVEKIT_CLIENT_MODULE_URL` configuration, the media panel reports the missing SDK rather than claiming media is connected.
- These additions have not been validated against a live backend, guest invitation, SignalR event stream, or LiveKit server. Existing build/lint/test toolchain blockers remain as recorded above.
- Static validation after the Live Meetings additions: Node syntax check passed for all non-test `.js` files and `vite.config.js`; TypeScript `transpileModule` parsed all 64 JSX/TSX files with zero syntax diagnostics. This is syntax-only validation, not a full type check or browser execution.
- `npm run lint` remains blocked because the `oxlint` executable is absent from the mounted dependencies.
- `npm test -- --reporter=dot` remains blocked because the `vitest` executable is absent from the mounted dependencies.
- `npm run build` remains blocked before application compilation because Rolldown's Linux native binding (`@rolldown/binding-linux-x64-gnu`) is missing from the mounted dependencies.
