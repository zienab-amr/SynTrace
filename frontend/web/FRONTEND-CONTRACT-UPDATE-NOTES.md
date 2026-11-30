# SynTrace React frontend contract update

This update is limited to `frontend/web`. It does not modify the .NET backend, Flutter/mobile app, Docker configuration, or GitHub repository.

## Included

- Added a **My Connected Accounts** section for every authenticated role, with separate personal Jira and GitHub status, connect and disconnect actions, and account identity details from `GET /api/integrations/identities/me`.
- Kept **Organization Integrations** Admin-only and separate from personal identities. Company Jira/GitHub OAuth requests include `platform=react`; existing GitHub installation authorization is available separately.
- Added the `/web/github/callback` React route and completed the GitHub pending flow for `purpose/kind=employee` without installation selection; the personal completion sends `installationId: null`.
- Extended `chatService.ask` to pass the full Assistant request contract. Chat editing uses the persisted message UUID; appends use the first pending `clientMessageId`; stale requests are aborted/ignored and successful responses refresh the server conversation history. Chat POST requests are not automatically replayed after 401, 409 or 503 responses.
- Added server-side Knowledge Sources filters for kind, lifecycle status, meeting mode, meeting source type and exclusive meeting date bounds. The unfiltered workspace knowledge collection remains separate from the filtered Knowledge page results.
- Added `meetingSourceType` to Meeting Notes creation and version-service support, displayed meeting metadata, `Processing` status handling, polling for `PendingExtraction`/`Processing`, and retry controls for `ExtractionFailed`.
- Kept Meeting Agent endpoints unchanged. No provider IDs are added to AI chat requests.

## Verification

- TypeScript parser syntax pass: all 63 `.js` / `.jsx` files parsed with zero syntax diagnostics.
- Relative local import check passed (Vite `?raw` imports were handled as expected).
- A full Vite production build and browser/OAuth runtime test could not be completed in this environment: `npm ci` could not complete because package downloads timed out, and no installed Vite binary was available. Live OAuth, personal identity status, permissions and sync behavior still require testing against the running backend and configured provider credentials.

## Environment files

`.env.production` and `.env.development.local` are intentionally not included in this archive to avoid distributing machine-local configuration or credentials. The production example is included and retains `/web/` plus the configured ngrok API origin. Existing local env files are not changed by this update.


## Chat viewport and integrations verification follow-up (2026-11-30)

- Chat now uses a single viewport-constrained flex shell. The message list is the scrollable region and the composer is a non-shrinking footer that remains visible, including on narrow screens and devices with a bottom safe-area inset.
- Integrations UI uses live API response state only: personal identities from `/api/integrations/identities/me`, Jira company sync status, and GitHub company status/repository cleanup status. No demo or mock account values are rendered.
- Company connect actions are disabled when company status could not be loaded, rather than treating an unknown state as disconnected.
- Personal Disconnect remains enabled while the connected-state Connect button is disabled.
- Jira sync errors take precedence over the green connected status styling.
- Slack is not presented as an available integration because no Slack backend OAuth contract is exposed.

Validation: all 63 JavaScript/JSX source files passed TypeScript parser syntax checks; relative imports resolved except the two expected Vite `?raw` HTML imports. A production Vite build could not be run because dependencies are not installed and the npm package was not available in the local cache.
