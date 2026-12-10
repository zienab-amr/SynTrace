# Findings: React Web static security review

Method: code review of the uploaded `frontend` folder + automated tests. **No dynamic penetration test was performed** (no staging access). Retest = unit tests/build unless stated.

| ID | Severity | Finding | Reproduce (before fix) | Expected fix | Fix / retest |
|----|----------|---------|------------------------|--------------|--------------|
| F-01 | **High** | Client-side authorization bypass: `PermissionsContext` kept a legacy fallback and `COMPANY_ADMIN_ONLY` table granting keys from `isCompanyAdmin`/role names | Return `isCompanyAdmin:true` with empty permissions → admin screens render | Decide only from effective permissions; fail closed | Fixed. Test `PermissionsContext.test.jsx` (role "Admin" without key is denied; error ⇒ deny all) ✅ |
| F-02 | **High** | Stale protected data after logout/account switch/permission change: responses already in flight were rendered; caches not cleared | Start request, logout/login as another account, delay response | Drop responses from older session; clear caches | Fixed (`sessionScope`, apiClient). Tests `apiClient.test.js`, `sessionScope.test.js` ✅ |
| F-03 | **Medium** | OAuth start URL from API navigated to without host check | Tampered/compromised gateway returns `https://evil.example` | Allow-list provider hosts | Fixed (`lib/oauth.js`). Test `oauth.test.js` (look-alike hosts, http, userinfo) ✅ |
| F-04 | **Medium** | Environment files with infrastructure URL committed and explicitly un-ignored; Docker build relied on them | Inspect `.gitignore`, `.env.production` | Never commit env files; require explicit build arg | Fixed (removed, `.env.production.example`, Dockerfile args). **Rotate/review the exposed gateway URL.** |
| F-05 | **Medium** | nginx lacked CSP, HSTS, Permissions-Policy, COOP/CORP; `add_header` not inherited by locations | `curl -I` | Full header set via shared snippet | Fixed; **verify with `curl -I` after deploy** (not run here) |
| F-06 | **Medium** | Reply/quoted context concatenated into the prompt with marker strings (prompt-injection / spoofing channel) | Quote text containing the end marker | Send structured `quotedExcerpts` only | Fixed in ChatPage; legacy decoder kept for display of old history only |
| F-07 | **Medium** | Conversation titles/pins stored in `localStorage` (persist after logout, shared browsers; not cross-device) | Rename, logout, inspect storage | Server-side rename/pin; purge legacy key | Fixed (`chatService`, `legacyStorage.js`) |
| F-08 | **Medium** | Refresh flow: any refresh error cleared the session (DoS by flaky network) and a late refresh could store tokens after logout | Drop network during refresh; logout during refresh | Only definitive rejection ends session; store tokens only for current epoch | Fixed. Tests `apiClient.test.js` ✅ |
| F-09 | **Medium** | Old direct "publish" contract could create Jira issues in one call without durable reservation | Double click publish | Durable stage/step workflow | Fixed (`features/publication`). Tests `executionModel.test.js` ✅ |
| F-10 | Low | Markdown links allowed `http:` | `[x](http://…)` in an answer | https only, `noopener noreferrer nofollow` | Fixed |
| F-11 | Low | `ngrok-skip-browser-warning` header sent to every API host (extra preflight, header leakage) | Network tab | Send only to ngrok hosts | Fixed |
| F-12 | Low | Production bundle could point at plain `http://` API | Build with `VITE_API_URL=http://…` | Fail the build | Fixed (`config/api.js`) |
| F-13 | Low | SignalR: no client at all ⇒ no disconnect on logout, permission events ignored | n/a | Session-bound hub | Implemented. Test `realtimeClient.test.js` found and fixed a duplicate-connection race ✅ |
| F-14 | Info | Mock login is dev-only and tree-shaken; mock user role renamed from "Admin" | grep bundle: 0 matches | n/a | Verified in `dist` |
| F-15 | Info | Refresh token in `sessionStorage` | – | HttpOnly cookie (backend) | **Open → R-01** |
