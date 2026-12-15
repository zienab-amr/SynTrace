> **Historical implementation note:** This document records an earlier change set and is retained for context. It is not proof of the current deployed state or a substitute for the source-backed status in `IMPLEMENTATION-STATUS.md`, `INTEGRATION-STATUS.md`, and `FRONTEND-BACKEND-INTEGRATION.md`.

# Admin and Meeting AI integration notes

## Clients

The Projects page now exposes **New client** to company Admins. It uses the existing `POST /api/Client` service and reloads the workspace after creation. Project creation remains linked to a real client ID.

## Employees

The workspace now has a Team page and an Admin-only **Add employee** action. It uses the existing backend contracts:

- `GET /api/Role/get-all-roles` to populate valid company roles.
- `POST /api/Employee/create-employee` with `firstName`, `lastName`, `email`, optional `phoneNumber`, `password`, and `roleId`.
- `GET /api/Employee/all-employee` to refresh the employee directory.

The backend requires the company Admin policy for role listing and employee creation. The frontend does not bypass those checks.

## Meeting AI analysis

The React page calls the authenticated `/api/meetings` contract. The current backend code contains `MeetingsController` and `MeetingGateway`, but the Gateway rejects requests with HTTP 503 when `AiService:EnableMeetingContract` is false. In the repository's `docker-compose.yml`, this setting is controlled by `SYNTRACE_ENABLE_MEETING_CONTRACT` and defaults to `false`.

The backend team must deploy the matching AI service implementation and its meeting routes, configure the AI service URL and shared API key, and only then set `SYNTRACE_ENABLE_MEETING_CONTRACT=true` for the backend. Do not enable the flag against an older AI service. The frontend now turns this specific 503 into an actionable message; it cannot enable a server-side feature flag or deploy the AI service.

## Validation boundary

The changed JavaScript/JSX files were parsed successfully. A production Vite build and live authenticated API test were not possible in this isolated package because dependencies are not installed and no live backend session is available.
