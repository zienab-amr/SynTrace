# Security & quality test evidence

## Executed (this environment, local)
| Check | Command | Result |
|-------|---------|--------|
| Production build | `npm run build` | ✅ succeeds |
| Lint | `npx oxlint src` | ✅ 0 errors (30 warnings, all pre-existing style/unused-variable items outside the new modules) |
| Unit tests | `npm test` | ✅ 37 / 37 |
| Bundle leak scan | grep of `dist/` for `USE_MOCK`, `demo@`, `u-demo`, `Demo User` | ✅ none (mock auth tree-shaken) |
| Dependency audit | `npm run audit:prod` | ✅ 0 vulnerabilities (prod deps, high+) |
| Dynamic HTML sinks | grep `dangerouslySetInnerHTML|innerHTML|eval(` in `src` | ✅ none with dynamic data (only static marketing fragments via html-react-parser) |

Covered by automated tests: stale-response discard after reset, single-flight refresh + retry, no logout on network failure, 403 → permission refresh, fail-closed permissions, revision/identity invalidation, SignalR single-connection/duplicate-listener/old-session/reconnect re-watch/revocation, SSE parsing, OAuth host allow-list, URL safety, execution state machine (ambiguous outcomes, parent never re-created, re-arm, locked dispatch).

## NOT executed: required on staging with dedicated test data (owner in brackets)
Cross-tenant isolation & BOLA/IDOR (Backend) · privilege escalation & unauthorized role delegation (Backend/React) · Manager vs Platform Admin isolation · JWT/session revocation end-to-end · OAuth state/callback validation · Jira/GitHub webhook auth & replay · SignalR auth and group isolation · AI source authorization & prompt injection via Jira/GitHub/meeting content (AI) · Jira Write confirmation bypass, tampered preview revisions, stale execution, duplicate-issue prevention, publication reservation (Backend) · traceability evidence tampering · restricted conversation history · repository revocation · org suspension/deletion · XSS/CSRF probing with a proxy · `curl -I` header verification · secret scan (gitleaks) and dependency audit (`npm run audit:prod`) in CI · Flutter parity checks (Flutter owner).

Each executed test must be appended here with: date, environment, steps, expected/actual, severity, retest result.
