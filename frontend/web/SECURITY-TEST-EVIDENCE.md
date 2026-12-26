# SynTrace React Web — Security Test Evidence

**Evidence type:** Static source/configuration review of the supplied `frontend/web` and Backend source archives. No live requests were sent to a staging or production system.

## Checks performed

| Check | Result | Evidence / notes |
|---|---|---|
| Role-name authorization fallback | Pass (source review) | `PermissionsContext` uses effective permission keys; no `isAdmin`, `isManager`, `COMPANY_ADMIN_ONLY`, or Admin/Manager access fallback found. |
| Permission failure behavior | Pass (source review) | Permission context returns no grants when state is not ready or the `/api/permissions/me` call fails. A 403 immediately invalidates registered private caches and closes permission gates before the effective-permission snapshot is reverified. |
| Permission revision invalidation | Pass (source review) | `sessionScope` cache registration is used by private-data resources; the cache is cleared and permission gates close immediately on 403, then reopen only after a successful permission re-verification. A regression test was added but is not executable until Vitest dependencies are restored. |
| Browser credential handling | Pass (source review) | Employee `apiClient` uses Bearer access token only, `credentials: omit`, `cache: no-store`, `redirect: error`, and `referrerPolicy: no-referrer`. |
| Platform session isolation | Pass (source review) | `/platform` is routed before Employee Auth/Permissions/Realtime/Notifications providers; Platform service uses its own session header/cookie flow. |
| Guest API auth isolation | Pass (source review of service only) | `guestApiClient` sends no Employee Authorization header, uses `credentials: omit`, `cache: no-store`, `redirect: error`, and `referrerPolicy: no-referrer`. Guest route/UI still pending. |
| Guest token generation/storage | Pass (service review only) | Uses 32 cryptographically random bytes; no storage API is used. Fragment consumer removes the token fragment immediately. End-to-end guest flow is not implemented/tested yet. |
| Secrets in frontend environment files | Pass (static scan) | No AI API key, LiveKit API secret, private key or OAuth client secret variable found in the inspected frontend env/Docker files. |
| Console logging | Pass (static scan) | No `console.log`, `console.debug`, or `console.info` found under `src`. |
| HTML injection primitives | Pass with note | No `dangerouslySetInnerHTML`, `eval()` or `new Function()` found. Seven `innerHTML` occurrences were found in `Intro/engine.js`, tied to static local animation data. |
| Browser storage | Finding | `localStorage` is used for theme preference and legacy cleanup. `sessionStorage` stores the rotating refresh token, Jira preview ID, login throttle state, and development-only mock data. Refresh-token storage is SEC-01. |
| Production API transport | Pass (source review) | `config/api.js` rejects non-HTTPS API origins in production, except loopback. |
| JavaScript syntax | Pass (source parser) | `node --check` passed for 67 JavaScript source/config files. TypeScript `transpileModule` parsed/transpiled 128 `.js`/`.jsx` source/config files with zero syntax diagnostics. This does not prove runtime behavior or type correctness. |
| Secure UUID generation | Pass (Node smoke check only) | Verified UUID v4 format, RFC 4122 version/variant bits, secure-random fallback output and fail-closed behavior when cryptographic randomness is unavailable. No `Math.random()` fallback remains for Jarvis client/idempotency IDs. Vitest regression tests were added but cannot run until dependencies are restored. |
| Relative source imports | Pass (static check) | 338 relative import references were scanned after removing Vite query suffixes; all 338 resolve to files in the source tree. |
| Traceability mutation retry IDs | Pass (source review) | Test-case creation, test execution recording and delivery decisions retain the same request ID for an identical in-memory payload after an ambiguous failure. Success and known 409 conflicts clear that retained ID. This memory-only retry state is lost on full reload; refresh the authoritative list before creating a new attempt after reload. |
| Assistant completion SignalR handling | Pass (source review) | React starts the authenticated Project Status Hub even without project/meeting watches, listens for ID-only `assistantAnswerReady`, then reloads history/messages via protected REST. Refresh-token replacement reconnects the hub and replays stored WatchProject/WatchMeeting subscriptions. |
| Conversation pin contract | Pass (source review) | React sends `{ isPinned: boolean }`, matching Backend `SetConversationPinnedRequest.IsPinned`. |
| Meeting room create/join request safety | Pass (service source review) | Meeting creation now requires one caller-retained RFC 4122 UUID instead of silently generating a new ID on every call. First join requires explicit true/false transcription consent; a separate helper is required for null-consent token rejoin. |
| Task details access | Pass (source review) | Jira task detail requests are gated by `Jira.Read`; when that grant is absent, the UI displays only the already-authorized task row fields and does not call the detail endpoint. |
| React production build | Blocked | `npm run build` returned `sh: 1: vite: not found` (exit 127); the supplied `node_modules/.bin` does not contain Vite. |
| LiveKit package installation | Blocked | `npm install livekit-client@2.26.3 --package-lock-only` failed with `EAI_AGAIN` resolving `registry.npmjs.org`; no package/lockfile change was made. |
| Unit/integration tests | Blocked | `npm test` returned `sh: 1: vitest: not found` (exit 127); the supplied dependency tree does not contain the test runner. |
| `npm audit --omit=dev --audit-level=high` | Blocked | npm could not resolve `registry.npmjs.org` (`EAI_AGAIN`); dependency vulnerability status is unknown and no vulnerability-free claim is made. |
| Docker build | Not run | Docker CLI/daemon was not available in the supplied execution environment; build also depends on successful npm dependency installation. |

## Staging penetration-test matrix — pending authorized environment

Use only test tenants and test integrations. Record request/response IDs, account/tenant IDs, timestamps, expected result, actual result and sanitized evidence. Do not test against production customer data.

1. **Cross-tenant / IDOR:** use Tenant A employee credentials against Tenant B employee, project, client, requirement, conversation, Jira preview, meeting, invitation and notification IDs. Expect 403/404 and no data leakage.
2. **RBAC / delegation:** test Employees.Create, Employees.AssignRoles, Roles.ManagePermissions, Roles.DelegateAll, Requirements.Edit/Approve, Jira operation permissions and Meetings capabilities independently. Try role grants outside the actor's delegatable set. Expect backend rejection and unchanged role revision.
3. **Manager vs Platform Admin:** verify Employee session cannot call `/api/platform/*`; Platform session cannot call Employee APIs; logout/revocation of either session does not affect or inherit the other.
4. **JWT / refresh / revocation:** refresh access token, verify old SignalR connection is stopped and new connection uses the new token; revoke session and verify API + SignalR access is denied. Verify refresh token is never present in logs.
5. **OAuth:** replay/mismatch state, wrong callback origin, expired authorization, personal/company identity mix-up, disconnect/reconnect and repository revocation. Expect state validation and no cross-identity linking.
6. **Webhook / replay:** invalid Jira/GitHub signatures, stale timestamps, duplicate event IDs and replayed webhook payloads. Expect rejection/idempotent handling.
7. **SignalR isolation:** attempt WatchProject/WatchMeeting with another tenant's IDs, missing permissions and revoked sessions; verify no group/event leakage and that reconnect re-subscribes only authorized watches.
8. **AI source authorization / prompt injection:** add malicious instructions to Jira/GitHub/meeting text and restricted sources; verify server-side source filtering, citations, no unauthorized retrieval and no tool mutation without explicit confirmed workflow.
9. **Jira Write:** alter preview revision, review token, issue type, assignee account ID, action list and plan fingerprint; replay confirm/stage/execute; simulate timeout/unknown/sending. Expect 409/blockers, durable reconciliation, no automatic retry and no duplicate issue.
10. **Meeting publication:** alter expected revision/fingerprint/issue type/assignee ordinal; test duplicate titles with distinct ordinals, `completionPending`, `published && !aiCompletionSynced`, recovery grace period and explicit `rearmNotSent`. Expect no new publication on unknown outcomes.
11. **Traceability:** alter evidence ID, source version, GitHub binding/version, test execution ID and delivery fingerprint; verify stale evidence is rejected and backend metrics remain authoritative.
12. **Conversation history:** request restricted conversation/message IDs, edit/delete/cancel another user's message, test concurrent duplicate clientMessageIds, SSE disconnect/retry and background completion.
13. **Organization suspension:** suspend test organization; verify Employee APIs, SignalR, active meetings and invitations are revoked according to backend contract; reactivation must not restore old meeting sessions.
14. **Browser security:** test stored/reflected/DOM XSS in names, meeting notes, transcript, Jira descriptions and citations; verify no script execution, no secrets in DOM/storage/logs, CSRF defenses and CSP enforcement.
15. **Live Meetings (after SDK/public route is implemented):** incognito guest, expired/revoked invitation, guest session reload, duplicate join, participant removal, consent withdrawal, network loss, host tab close, end meeting, LiveKit token expiry and unauthorized transcript/Copilot access.

## Evidence handling

- Never attach access tokens, refresh tokens, invitation tokens, guest session tokens, LiveKit participant JWTs, MFA codes or OAuth codes to screenshots/logs.
- Redact personal emails and customer data.
- Preserve only sanitized HAR files and backend correlation IDs.
- A test is Pass only when the expected result is observed in the authorized staging environment.
