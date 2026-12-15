# Risk register (React Web)

Likelihood/Impact: L/M/H. Status: Open · Mitigated · Accepted.

| ID | Risk | L | I | Rating | Mitigation / owner | Status |
|----|------|---|---|--------|--------------------|--------|
| R-01 | Refresh token readable by script (sessionStorage) → account takeover if XSS ever lands | M | H | **High** | Backend: HttpOnly Secure SameSite cookie + CSRF defence (backend owner). Client: CSP, no HTML injection. | **Open (backend blocker)** |
| R-02 | Assumed API/SignalR contracts differ from backend | H | M | **High** | Verify checklist items before release (React owner) | **Open** |
| R-03 | Organization Manager loses screens because backend does not list formerly admin-only keys | M | M | Medium | Backend returns keys in `/permissions/me`; verify | Open |
| R-04 | Jira write/publication duplicates on ambiguous outcome | L | H | Medium | Ledger state machine + server idempotency; execution disabled by default | Mitigated (client) / verify server |
| R-05 | CSP blocks API/SignalR if `API_CONNECT_SRC` not set | M | M | Medium | Deployment doc item; smoke test after deploy | Open |
| R-06 | Platform admin console exposed on the public origin | M | H | **High** | Restrict `/platform` at the gateway (IP allow-list/VPN) + MFA; backend rate limits | Open (infra) |
| R-07 | No dynamic security test evidence yet | H | M | **High** | Execute plan in TEST-EVIDENCE on staging | Open |
| R-08 | UI untested visually (responsive/dark/RTL) for new screens | M | L | Low | Manual QA matrix | Open |
| R-09 | Static marketing fragments parsed as HTML (`html-react-parser`) | L | M | Low | Content is static in the bundle; never feed dynamic data to it | Accepted |
