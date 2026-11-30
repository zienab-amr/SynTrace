# SynTrace Integrations

This feature folder owns the integrations workspace UI and API adapters.

- `IntegrationHub.jsx` renders My Connected Accounts for every signed-in user and Organization Integrations for Admins only.
- `integrations.css` styles the page using existing SynTrace workspace theme tokens.
- `integrationService.js` delegates to the authenticated workspace API client for live backend requests.
- Personal identity status comes from `GET /api/integrations/identities/me`; company Jira/GitHub status comes from their company-scoped backend endpoints.
- Jira and GitHub authorization, callback confirmation, disconnect, sync, and repository mapping are backend-owned flows.
- No mock integration status or sample account data is used. Slack is intentionally not shown because the backend does not expose a Slack OAuth contract.
- Meeting Notes count and navigation are sourced from the Knowledge Sources API and existing Meeting AI page.
