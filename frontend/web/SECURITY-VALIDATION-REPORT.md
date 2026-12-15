# SynTrace React Web — Security Validation Report

**Review basis:** the supplied React ZIP and Backend ZIP. **Scope:** React fixes and frontend security coordination only. Backend/AI/Flutter code was inspected to verify contracts, not modified.

## Executive status

The React source has several useful security controls: permission checks are server-driven and fail closed; private workspace state is invalidated on permission/account changes; Employee API requests omit ambient cookies; Platform Admin is now isolated from Employee providers; OAuth redirect URLs are vetted; guest API calls are separated from Employee auth and do not persist guest tokens.

This review does **not** establish release readiness. The production build and automated tests could not be executed in the current workspace, no staging environment/test identities were supplied, and the actual LiveKit route/SDK integration remains deferred until the existing Web and Security scope is closed.

## Confirmed backend contract constraints

- Meeting publication `stage` saves a plan only. Actual execution is disabled by the supplied backend contract. Unknown/sending outcomes must not be automatically retried.
- Jira Write execution is disabled until durable dispatch security validation is complete.
- The Backend invitation endpoint persists an invitation and returns a one-time token; the supplied Backend source does not read or validate a `PUBLIC_REACT_URL` setting. React must construct the guest URL from the deployed origin and Vite base path. The public `/web/meeting/join` route is not implemented in this React source, so the generated link must not be exposed as usable until that route is implemented and verified in production.
- Traceability operations are project-scoped and evidence/revision-bound; the React service now sends `projectId` and `expectedEvidenceId` and uses the current backend DTO shapes.
- The backend has no Organization Settings controller/contract in the supplied source.
- The backend has no dedicated actor-scoped assignable-role list endpoint. It validates delegation on employee create/role replacement; React cannot reliably pre-filter roles for an actor who can assign employee roles but cannot read every role's permission set.
- No server-side Jira Write preview-list endpoint was found; the current React workflow can restore the active preview by its ID within the same browser tab.
- The supplied SignalR contracts expose `notificationsChanged`, `ProjectStatusChanged`, `meetingRoomChanged` and ID-only `assistantAnswerReady`; the NotificationHub does not expose a separate authorization event. React refreshes the permission snapshot on notification hints and invalidates caches on permission revision changes.

## Current working-copy implementation and fixes

- Expanded the permission-key catalog and aligned view visibility/action gates with effective backend grants.
- Removed any reliance on role names for ordinary authorization; protected views stay hidden while permissions are loading or unavailable.
- Added cache invalidation for the workspace snapshot on session/permission scope changes; a 403 now immediately clears protected caches and closes permission gates before re-verifying the effective permission snapshot.
- Gated Notifications loading and the notification bell on `Notifications.Read`.
- Corrected task visibility and My Tasks vs project-task access gates.
- Corrected Traceability service requests/DTO normalization for project-scoped evidence, matrix, history, Jira, GitHub, tests, defects, coverage, impact, delivery decisions and graph revision pagination.
- Corrected Meeting AI draft review to use the separate revision-bound save/approve endpoint after the source meeting is approved; kept publication staging and disabled execution truthful.
- Added server-driven onboarding UI using `/api/onboarding`, `/progress` and `/status`.
- Updated employee creation UI to submit multiple `roleIds`; backend remains authoritative for role delegation.
- Gated Jira Write actions by individual operation grants and `Jira.BulkOperations`.
- Started both authenticated SignalR hubs only after the employee permission snapshot is verified; assistant completion hints are read from Project Status Hub and protected conversation content is refreshed over REST. The Project Status Hub remains connected even when no project/meeting group is watched, and refresh-token replacement recreates the connection and replays stored watches.
- Corrected Jarvis conversation pin requests to send the backend-required `isPinned` field.
- Replaced the Jarvis client/idempotency UUID fallback with `crypto.randomUUID()` / `crypto.getRandomValues()` and fail-closed behavior; removed `Math.random()` from request ID generation.
- Guarded active conversation reloads with `Assistant.ReadHistory` before issuing protected REST requests.
- Corrected task detail rendering to request full issue details only with `Jira.Read`; otherwise it uses the already-authorized row projection, and handles an issue that disappears from the current filtered page without a render crash.
- Ran a complete JavaScript/JSX parser pass across the React source/config (128 `.js`/`.jsx` files); corrected two syntax defects in the working copy found by that pass.
- Isolated Platform Admin routing outside Employee Auth/Permissions/Realtime/Notifications providers.
- Added an independent guest API client and secure guest-token/URL helpers as groundwork; no Guest route or LiveKit room is claimed complete.

## Release blockers

1. Replace browser-stored refresh token with a backend-issued HttpOnly refresh cookie (SEC-01).
2. Supply authorized staging/test tenant and test identities; execute the full penetration-test matrix (SEC-02).
3. Implement the public guest route at `/web/meeting/join`, generate links from the deployed React origin/base path, and verify production reachability before presenting invitation links as usable (SEC-03).
4. Restore npm dependencies in a network-enabled environment, then run React production build, Docker build, tests and dependency audit (SEC-11).
5. Close the remaining backend contract gaps for Organization Settings and actor-scoped assignable roles if those UI capabilities are required in this release.
6. Complete LiveKit SDK/guest/employee UI only after the existing React Web and Security scope is closed, per project sequencing.

## Release decision

**Not security-complete / not ready to label Done.** No P0/P1 closure, penetration-test pass, successful production build, successful Docker build or zero-vulnerability claim is made in this report. The dependency audit was also blocked by npm registry DNS failure; Docker was unavailable in the review environment.
