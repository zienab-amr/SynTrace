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
