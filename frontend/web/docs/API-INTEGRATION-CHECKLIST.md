# API integration checklist (React Web · sprint-5)

Legend: **Wired** = client code written to the contract named in the task. **ASSUMED** = the task gave only the route
or the base path, so request/response field names and sub-paths were inferred and MUST be verified against the
backend DTOs/controllers before release (the backend and Flutter sources were not available to the author).
**Verified live** = nothing below has been exercised against a running backend yet.

| # | Area | Endpoint(s) | Status | Where | Verify |
|---|------|-------------|--------|-------|--------|
| 1 | Effective permissions | `GET /api/permissions/me`, `/catalog`, `GET/PUT /api/roles/{id}/permissions` | Wired (existing + changed) | `context/PermissionsContext.jsx`, `services/permissionsService.js` | `delegatablePermissions` field name in `/me`; `delegatable` flag in catalog |
| 2 | Employee roles / profile / onboarding | `/api/employees/{id}/roles`, `/api/Employee/me`, `/api/onboarding*` | Existing code kept (not re-implemented) | `services/workspaceService.js`, `services/authService.js` | Regression only |
| 3 | Dashboard statistics | `GET /api/dashboard/statistics` | Wired, shape tolerant | `features/tasks/tasksService.js` | Preferred shape `{metrics:[{key,label,value}]}` |
| 3 | Tasks / bugs | `/api/tasks`, `/tasks/me`, `/tasks/{key}`, `/bugs`, `/projects/{id}/jira/issues|bugs` | Wired, **ASSUMED** query names (`page,pageSize,status,priority,assignee,q`) | `features/tasks/` | Query parameter names, paging envelope |
| 4 | Assistant | `/api/assistant/ask`, `/ask/stream`, cancel x2, conversations, messages, `title`, `pin`, DELETE | Wired | `services/chatService.js`, `components/Chat/ChatPage.jsx` | SSE event names (`lib/sse.js` + `interpretStreamEvent` accept several), body of `pin` (`{pinned}`) and `title` (`{title}`) |
| 5 | Knowledge graph | `GET /api/knowledge-graph`, `/neighbors` | Wired, **ASSUMED** params (`q,types,projectId,limit` / `nodeId,depth,limit`) and node/edge field names | `components/Workspace/pages/KnowledgeGraph/` | Response shape |
| 6 | Traceability | `/api/traceability/requirements/**` (matrix, history, jira-links, jira-hierarchy, github-links, test-cases, defects, coverage, impact, delivery, delivery/decisions, graph) | Wired, **ASSUMED** DTO field names, `…/github-candidates` path, `test-cases/{id}/executions`, DELETE bodies | `features/traceability/traceabilityService.js` | `RequirementTraceabilityController.cs`, `RequirementGitHubCandidatesController.cs`, DTOs |
| 7 | Jira Write | `/api/integrations/jira/write/**` | Wired, **ASSUMED sub-paths** (all in `features/jirawrite/jiraWriteContract.js`) | `features/jirawrite/` | `JiraWriteAuthorizationController.cs`, JW-10 |
| 8 | Meeting publication | `…/drafts/{id}/review|publish/prepare|publish/stage|publication|publication/steps/{n}/execute|recover|publication/complete` | Wired, **ASSUMED** body/response field names | `features/publication/` | requestId / payloadFingerprint / `dispatchLocked` field names |
| 9 | Notifications | `/api/notifications`, `/unread-count`, `/{id}/read`, `/read-all`, `/preferences` | Wired, **ASSUMED** cursor paging (`limit,cursor`) | `features/notifications/` | Paging, preference row shape |
| 10 | SignalR | hub path + events | **ASSUMED** names in `realtime/hubContract.js` (`/hubs/notifications`, `NotificationCreated`, `UnreadCountChanged`, `AssistantAnswerCompleted`, `AuthorizationChanged`, `SessionRevoked`, `ProjectChanged`, `WatchProject`) | `realtime/` | **Must match backend commit 88d97dd exactly** |
| 11 | Platform admin | `/api/platform/auth/login|me|logout`, `/organizations`, `/{id}`, `/{id}/status`, `/audit` | Wired, **ASSUMED** MFA step (`mfaRequired` → resend with `mfaCode`) | `features/platform/` | Real MFA contract |
| 12 | Integrations / OAuth | existing connect/disconnect/status; `?platform=react` already sent | Existing + permission-based controls + provider host allow-list | `lib/oauth.js`, `integrations/IntegrationHub.jsx` | Jira write re-auth param `scope=write` is **ASSUMED** |

## Permission keys to confirm
New screens are gated with existing keys (`Projects.Read`, `Jira.Read`, `Assistant.Use`, `Projects.Update`, `Meetings.Approve`).
If `PermissionCatalog.cs` defines dedicated keys for Traceability / Jira Write / Notifications, replace them in
`WorkspacePlaceholder.jsx` (navigation) — the backend still enforces 401/403/404 regardless.
The old client-side "company admin only" key table was removed; the backend must now return those keys in
`GET /api/permissions/me` for the Organization Manager, otherwise the manager loses those screens (fail-closed).
