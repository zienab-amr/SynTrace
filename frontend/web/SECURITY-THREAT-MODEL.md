# SynTrace React Web — Threat Model

**Scope:** `frontend/web` only. This document records the browser-side trust boundaries and the controls verified in the supplied React and Backend source. It is not a substitute for a staging penetration test.

## Assets

- Employee access token and rotating refresh token.
- Effective permission snapshot and permission revision.
- Company, project, employee, client, Jira and GitHub data.
- Assistant conversations, messages, citations and pending operations.
- Meeting drafts, publication fingerprints, publication ledgers and execution outcomes.
- Future live-meeting media tokens, guest invitation tokens, guest session tokens, transcript and private Copilot state.
- Isolated Platform Admin browser session and audit data.

## Trust boundaries

1. **Employee browser → SynTrace API:** Employee API calls use Bearer access tokens. The shared API client sets `credentials: omit`, `cache: no-store`, `redirect: error`, and `referrerPolicy: no-referrer`; it sends `X-Requested-With` and does not attach a Bearer token when `auth: false`.
2. **Employee browser → SignalR:** The NotificationHub and ProjectStatusHub receive the access token through SignalR's `accessTokenFactory`. The ProjectStatusHub uses `WatchProject` / `WatchMeeting`; the backend checks the active session and project/meeting authorization.
3. **Platform Admin browser → Platform API:** `/platform` is mounted outside Employee Auth, Permissions, Realtime and Notifications providers. Platform requests use a separate `X-SynTrace-Platform` header and cookie-backed session; no Employee Bearer token is used by the platform service.
4. **Public guest browser → Guest API:** The guest API client is deliberately separate from the Employee API client. It sends no Authorization header, uses `credentials: omit`, `cache: no-store`, `redirect: error`, and `referrerPolicy: no-referrer`. Guest tokens remain in memory only. The public guest route and LiveKit UI are not yet implemented in this delivery.
5. **Browser → OAuth provider:** OAuth redirect URLs are passed through `vetAuthorizationUrl`; the backend remains responsible for state validation, code exchange and token storage.
6. **Untrusted Jira/GitHub/meeting content → AI:** React renders server-provided text as text, not HTML. Backend/AI prompt-injection defenses remain outside the React-only fix boundary and require separate validation.

## Verified React controls

- Effective permissions are loaded from `GET /api/permissions/me`; missing or failed permission verification results in a closed/denied UI state.
- No Admin/Manager role-name fallback is used for ordinary permissions.
- Permission revision or account changes invalidate registered private-data caches.
- Workspace views and navigation are permission-aware; notifications are not loaded or displayed without `Notifications.Read`.
- Platform Admin is isolated from Employee providers.
- Guest API requests do not use Employee auth refresh interceptors or cookies.
- Guest invitation tokens are read from the URL fragment, validated as 64-character hex, and the fragment is removed immediately by `history.replaceState`.
- Guest session tokens are generated with `crypto.getRandomValues`; no local/session storage is used for guest tokens.
- No `console.log`, `console.debug` or `console.info` calls were found in `src`.
- No `dangerouslySetInnerHTML`, `eval()` or `new Function()` usage was found in `src`.
- `innerHTML` occurs only in the Intro animation engine and is populated from its local static demo data; it must remain isolated from user-controlled/API content.
- No `AI_API_KEY`, `LIVEKIT_API_SECRET`, `LIVEKIT_SECRET`, private key or OAuth client secret was found in the inspected frontend environment/Docker files.
- Production API-origin validation requires HTTPS (except localhost loopback).

## Known risk requiring Backend action

The current Employee auth contract returns a refresh token in JSON. React stores that rotating refresh token in tab-scoped `sessionStorage` while keeping the short-lived access token in memory. This is safer than `localStorage`, but an XSS in the origin can still read it. The preferred remediation is a `Secure; HttpOnly; SameSite` refresh cookie with a backend refresh endpoint that consumes the cookie; React should then remove refresh-token storage entirely.

## Explicitly unverified

Cross-tenant isolation, IDOR, privilege escalation, role-delegation enforcement, Platform Admin MFA, session revocation under live load, OAuth state replay, webhook signatures, SignalR group isolation, AI source authorization, Jira mutation confirmation bypass, meeting invitation revocation, participant removal, LiveKit token lifecycle, CSP against the deployed gateway, and production dependency vulnerabilities require an authorized staging environment and test accounts. They are not claimed as passed.
