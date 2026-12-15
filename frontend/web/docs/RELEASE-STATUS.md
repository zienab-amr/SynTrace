# sprint-5 React scope: honest status

Build: passes. Lint: 0 errors (30 pre-existing/unrelated warnings). Unit tests: 37 passing.
**Nothing has been run against the live backend, and nothing has been pushed** (the uploaded folder is not a git repository:
no commit IDs exist). Every "ASSUMED" row in `API-INTEGRATION-CHECKLIST.md` is a release blocker until verified.

| § | Item | State |
|---|------|-------|
| 1 | Dynamic RBAC | **Done in code**: legacy/admin fallback + COMPANY_ADMIN_ONLY removed, fail-closed, revisions, cache invalidation, stale-response guard, 401/403/404/409 handling, delegatable set honoured. Role CRUD UI already existed. |
| 2 | Employees & org | Existing atomic role replacement untouched (regression only). Not re-reviewed beyond the permission changes. |
| 3 | Dashboard / tasks | **New**: server statistics + tasks/bugs/project issues with server-side filters and paging. Projects/Clients CRUD and Jira mapping pre-existing. |
| 4 | Jarvis chat | **Done in code**: server rename/pin, SSE streaming + fallback, backend cancel, duplicate guard, background completion via SignalR, restricted messages, compact sources, RTL/LTR, line references. Edit/append/reply behaviour pre-existing. Needs live verification of SSE event names. |
| 5 | Knowledge graph | **Done in code**: gateway data, neighbors, citations, partial/error states, cache clearing. Visualization reused. |
| 6 | Traceability | **First complete version**: catalog, details, history, Jira links+hierarchy, GitHub picker/links, tests/executions/defects, coverage, impact, delivery+decisions, matrix, graph. Needs DTO verification; no automated UI tests yet. |
| 7 | Jira Write | **Done in code**, execution **disabled by default** (`VITE_JIRA_WRITE_EXECUTION_ENABLED`). Sub-paths assumed. |
| 8 | Meeting publication | **Done in code**: old direct publish removed; durable workflow with ledger state machine. Draft editor / regression of existing Meeting AI features was not re-tested. |
| 9 | Notification center | **Done in code**. |
| 10 | SignalR lifecycle | **Done in code + unit tests**. Hub/event names assumed. |
| 11 | Platform admin | **Done in code** at `/platform`, isolated in-memory session. MFA contract assumed. |
| 12 | Integrations | Org controls are permission-based; OAuth URLs allow-listed; Jira write re-auth added. Repository mapping/sync progress pre-existing, not re-reviewed. |
| 13 | Auth regression | Session reset/account switch added. Registration/OTP/forgot-password flows untouched and **not re-tested**. |
| 14 | Security scope | Static review of the React app done and documented in `docs/security/`. **Dynamic testing (BOLA, tenant isolation, webhooks, replay, SignalR groups, XSS/CSRF probing) needs the staging environment and was NOT performed.** Backend/AI/Flutter items belong to their owners. |
| 15 | UI / responsive | New screens use the design tokens, light/dark variables and mobile breakpoints. **Not visually verified in a browser** (no browser available here); responsive/dark-mode QA is still to be done. |

## Release blockers / follow-ups
1. Verify all ASSUMED contracts (checklist) and SignalR hub/event names against 88d97dd.
2. Backend: refresh token is still returned in JSON and kept in `sessionStorage`; move to Secure+HttpOnly+SameSite cookie to remove the XSS-to-session-theft path (R-01).
3. Backend must return the former admin-only keys in `/api/permissions/me` for Organization Managers.
4. Provide `API_CONNECT_SRC` (API https + wss origins) to the nginx container so the CSP `connect-src` allows the API.
5. Run the manual QA matrix (desktop/tablet/mobile × light/dark, Arabic RTL) and the staging security tests.
6. Add component/E2E tests for Chat, Traceability and publication flows (only logic-level tests exist).
