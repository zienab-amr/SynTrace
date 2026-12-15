# Threat model: SynTrace React Web (sprint-5)

Scope: the browser client and its deployment (nginx). Backend/AI/Flutter threats are listed only where the client is a control point.
Method: STRIDE per trust boundary. Last updated for sprint-5 (client changes in this release).

## Assets
Employee access/refresh tokens · Platform-admin session · tenant data (projects, Jira/GitHub content, meetings, chat history) · permission snapshot · Jira write intents · notification content.

## Trust boundaries
1. Browser ↔ API (HTTPS, bearer tokens, no cookies) · 2. Browser ↔ SignalR hub (token via `access_token`) · 3. Browser → Atlassian/GitHub OAuth (URL from API) · 4. Untrusted content rendered in the browser (AI answers, Jira/GitHub/meeting text) · 5. Employee session ↔ Platform session (same SPA origin).

## Threats and controls
| ID | Threat (STRIDE) | Control in this release | Residual |
|----|-----------------|-------------------------|----------|
| T-01 | **S/E** Client-side privilege decision (role-name/admin bypass) | UI decides only from backend effective permissions; fail closed; no admin bypass; backend still authoritative | UI gating is convenience only; BOLA/IDOR must be tested on the API |
| T-02 | **I** Data from another account/org shown after logout, account switch, revocation | `sessionScope` epoch: stale responses discarded, in-flight requests aborted, caches cleared; identity-claim change triggers reset | Back/forward cache of third-party extensions not controllable |
| T-03 | **I** Token theft via XSS | No `innerHTML`/`dangerouslySetInnerHTML` with dynamic data; markdown renderer is a React tree with https-only links; CSP `script-src 'self'`; access token in memory | Refresh token still in `sessionStorage` (R-01) |
| T-04 | **S** Session fixation / old-session realtime events | One hub per session; epoch-wrapped handlers; stop on reset; reconnect uses latest token; `SessionRevoked` ends local session | Server must close hub on revocation |
| T-05 | **T/E** Open redirect / phishing via OAuth URL | HTTPS + provider host allow-list before navigation | Callback `state` validation is server-side |
| T-06 | **T** Prompt injection via client-built prompts | Reply context is sent as structured `quotedExcerpts`, never wrapped in markers in the prompt | AI-side injection from Jira/GitHub/meeting content is a backend/AI control (F. owner) |
| T-07 | **T** Jira write confirmation bypass / replay | Preview revision pinned; confirm ≠ execute; elevated typed confirmation for bulk/destructive; per-step explicit click; no automatic retry; 409 reloads | Server must enforce revision/fingerprint and idempotency |
| T-08 | **R/T** Duplicate Jira issues | Durable stage + step ledger; ambiguous states only reconcilable; succeeded parent never re-run; execution disabled by default (Jira Write) | Server-side reservation |
| T-09 | **E** Platform admin mixed with employee | Separate in-memory session, separate client, no shared storage, 15-min idle logout, suspend requires reason + typed name | Same origin: XSS would reach both (mitigated by T-03) |
| T-10 | **I** Sensitive data in storage/logs | Legacy `localStorage` chat data purged; no console logging of tokens; platform secrets never stored | Theme preference only in `localStorage` |
| T-11 | **S** CSRF | Bearer header (no ambient credentials), `credentials:'omit'`, `X-Requested-With` | n/a unless cookies are introduced (then add SameSite + CSRF token) |
| T-12 | **D** Retry storms / duplicate mutations | No auto-retry for mutations; single-flight refresh; reconnect backoff | Rate limiting is server-side |
| T-13 | **I** Clickjacking / MIME / referrer leakage | `frame-ancestors 'none'`, `X-Frame-Options`, `nosniff`, `Referrer-Policy: no-referrer`, HSTS, Permissions-Policy | HSTS only effective behind TLS |
| T-14 | **T** Supply chain | Lockfile; `npm run audit:prod`; pinned versions | Run in CI; no SCA tool output attached yet |
