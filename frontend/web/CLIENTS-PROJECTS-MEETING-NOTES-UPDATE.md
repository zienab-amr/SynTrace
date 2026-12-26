> **Historical implementation note:** This document records an earlier change set and is retained for context. It is not proof of the current deployed state or a substitute for the source-backed status in `IMPLEMENTATION-STATUS.md`, `INTEGRATION-STATUS.md`, and `FRONTEND-BACKEND-INTEGRATION.md`.

# SynTrace React workspace update — 30 November 2026

This update changes only `frontend/web`. It does not modify the .NET backend, Flutter/mobile app, Docker configuration, or project feature contracts.

## Clients
- Added Active / Archived / Blocked status summaries and a status filter.
- Kept the shared workspace search and added refresh feedback.
- Added a client profile view with contact details, client ID, and projects associated by the backend client ID.
- Kept Admin-only create and edit flows connected to the existing Client API.

## Projects
- Added project lifecycle summaries and filters for status and client.
- Added a project overview showing client, lifecycle status, creation date, Jira mapping, knowledge-source count, description, and available record IDs.
- Preserved the existing knowledge-graph navigation and Admin-only edit/create flows.

## Meeting Notes
- Added a dedicated Saved Meeting Notes workspace page, separate from the existing Meeting AI tool.
- Loads meeting-note knowledge sources page by page (100 records per API request) and provides status, meeting-mode, input-type, date-range, and search filters.
- New notes support client, optional project, meeting mode, source type, date/time, participants, original notes/transcript, and separately classified discussion points (note, decision, action, blocker).
- Participant and discussion-point text is packed into the source text using the same approach as the Flutter create-meeting flow; the existing Knowledge Sources API fields remain unchanged.
- Added source detail, evidence review/publication, extraction retry, new source version, refresh, and withdrawal actions using existing API routes.
- Existing Meeting AI functionality remains separate and unchanged.

## API contracts used
- Clients: existing list/create/update routes.
- Projects: existing list/create/update routes.
- Knowledge Sources: existing list/create/read/version/review/retry/withdraw routes under `/api/knowledge/sources`.
- No new backend route is assumed by these screens.

## Validation
- 66 JavaScript/JSX files passed TypeScript transpile/parser validation with zero syntax diagnostics.
- 156 relative imports were checked; no unresolved relative imports were found. Vite `?raw` imports were also accepted by the import checker.
- A production Vite build and live browser/API interaction test were not completed in this environment: dependencies are not installed, and the earlier npm dependency download timed out. Run `npm ci` and `npm run build` locally, then exercise the flows against the configured backend before release.

## Backend alignment pass (1 Dec 2026) — compared against the uploaded backend
Verified against the uploaded .NET sources (Client, ProjectIntegrations, KnowledgeSources, Employee, Assistant controllers and contracts).

Added (all use existing backend routes, none assumed):
- **Employees:** admin "Manage" dialog — profile (`PUT /api/Employee/update-employee`), versioned role set (`GET/PUT /api/employees/{id}/roles`, 64-char revision, reloaded after every write/409), removal (`DELETE /api/Employee/delete-employee`).
- **Projects:** full pagination of `GET /api/projects` (100 rows per `offset`), lifecycle status merged from `GET /api/projects/{id}` (the list endpoint does not return it), "Team" dialog with members/roles (`/members`) and Jira mapping (`/jira-options`, `PUT /{id}/jira`).
- **Meeting notes:** optional file upload (`POST /api/knowledge/sources/upload`, PDF/TXT/MD ≤ 5 MiB), link a client-only note to a project (`PUT /{id}/project`), client and project filters. `apiClient` now supports multipart bodies.

Known backend gaps (not worked around):
- `GET /api/projects` and `GET /api/projects/{id}` do not return `CreatedAt` although the entity has it, so the "created" column shows "—". Suggested backend change: add `status` and `createdAt` to the list projection.
- No dedicated fields for meeting participants/discussion points; they are still packed into the source text.

Not verified: `npm ci` / `npm run build` and live runs against the backend (no network in the authoring environment). Syntax and identifier checks passed with the TypeScript compiler.

## Dashboard and full audit (1 Dec 2026)
- **Dashboard project card** now shows the real backend lifecycle (Not started / In progress / On hold / Completed / Cancelled / Archived). The previous "at risk / blocked / on track" buckets were guessed from free text and do not exist in the backend; numeric `ProjectStatus` values were being classified as "other".
- **Knowledge count** pages through `GET /api/knowledge/sources` (100 per request, up to 1,000) instead of silently stopping at 100; shows `1000+` when capped.
- **New dashboard sections:** meeting review pipeline (awaiting review / extraction failed / processing / published), five most recent meetings (opens the detail dialog), company Jira/GitHub connection state, active-client count.
- **Audited and found aligned, no change needed:** authentication (login, OTP purposes `registration`/`passwordReset`, refresh, logout, register), Assistant chat (ask/conversations/messages fields and `answered`/`pending`/`failed` statuses), Meeting AI (`/api/meetings` routes and request bodies), Clients, Knowledge Sources enums.
- Meeting PDF download now sends the ngrok skip header so a proxy interstitial cannot corrupt the file.

## Mobile app comparison (1 Dec 2026)
Compared the Flutter app (`mobile.zip`) with the web client for clients, meetings, projects and employees. Ported what the mobile app had and web lacked:
- **Project creation wizard:** the New project dialog now also takes the team (employee + Member / Product Owner / Project Manager), a Jira project and a GitHub repository. Steps run after the project is created, each independently; a partial failure is reported by name and the project is kept (mobile's "creation not confirmed / partial success" behaviour).
- **GitHub activity:** the project Team dialog lists synchronized pull requests and commits (`GET /api/projects/{id}/github/activity`, 50 per page with Load more), Jira references and unmatched keys.
- **Meeting notes:** detail view shows published version, client and project; creating a note asks before discarding unsaved input.

Present in mobile but not ported (outside the four requested areas): role CRUD, audit log, notifications, live project-status SignalR hub, developers directory, graph explorer, offline cache. Mobile itself marks project tasks, bugs and health as unavailable.

## Dynamic permissions (sprint-5 contract)
Visibility and actions now follow permission keys from `GET /api/permissions/me`, not role names. The backend stays the authority (403 / 404).

- `src/config/permissionKeys.js` — keys copied from the backend `PermissionCatalog.cs`; `sourceCapabilities()` maps a source kind (Meetings / Documentation / Requirements) to Create + ReadPending, Edit, Approve, Delete.
- `src/context/PermissionsContext.jsx` — loads the snapshot after login, exposes `can / canAll / canAny / refresh`. Any 403 triggers a throttled refresh; when the `revision` changes it emits `st:permissions-changed`, which reloads the workspace, meeting notes and the assistant history and drops locally cached answers and sources.
- If `/api/permissions/me` answers 404/405/501 (older backend) the UI falls back to the previous behaviour: administrative keys follow the Admin role name, everything else is left to the API.
- Navigation entries, Clients / Projects / Team actions, project members, Jira mapping, GitHub activity (`GitHub.ReadActivity`) and Jira details (`Jira.Read`), personal connect buttons (`Jira/GitHub.ConnectPersonal`), meeting create / edit / withdraw / publish, linking an unlinked note to a project (`Clients.AccessUnlinkedKnowledge`), employee profile / roles / removal, and chat history read / delete are gated by keys.
- New pages: **Roles & permissions** (catalog, per-module save with `revision`, 409 refresh, non-assignable keys disabled, optional `permission-defaults` suggestions) and **Audit log** (`GET /api/audit`, nullable `targetType / targetId / details`, load older entries).
- Chat: a 403 stops loading, refreshes permissions and history, and never resends; the meeting agent needs UseAgent + ManageLiveSessions + ReadApproved + Create + ReadPending.

Not verified against a running sprint-5 backend: the uploaded backend contains `PermissionCatalog.cs` but not the `/api/permissions/*` or `/api/roles/{id}/permissions` controllers. The catalog and role responses are parsed defensively; confirm their exact shape.

## Verified against the sprint-5 backend (backend_1.zip) and motion pass
- Confirmed against `CurrentPermissionsController`, `RolePermissionsController`, `RoleController` (incl. `permission-defaults`), `AuditController`, `ProjectIntegrationsController`, `PermissionCatalog.cs`. The catalog (`GET /api/permissions/catalog`) and role permissions require `Roles.ManagePermissions`; `Roles.*`, `Employees.Create/Update/Delete/AssignRoles`, `Projects.ManageMembers`, `Audit.Read` and the Jira/GitHub admin keys are company-admin-only (`requiresCompanyAdmin`).
- Fixed: the role editor no longer sends non-assignable keys (the API answers 400 for them).
- Roles page can now create, rename and delete roles, and has a "Test with a limited employee" guide (create role → grant permissions → add employee → sign in as them).
- Create-project dialog shows Team / Jira / GitHub setup only when the user holds `Projects.ManageMembers` / `Jira.ManageProjectMapping` / `GitHub.ManageBindings`. A non-admin with `Projects.Create` is added as a Member by the backend.
- Important backend rule: non-reserved permissions (Projects.*, Clients.*, Meetings.*, ...) need an explicit role grant even for administrators. Existing companies are not migrated automatically — use Roles & permissions (and its suggested additions) to grant them.
- Motion: `workspace-motion.css` (staggered entrances, hover/press micro-interactions, focus rings, toast, shimmer loading, dialog section reveal), animated dashboard counters. Everything is disabled under `prefers-reduced-motion`.
