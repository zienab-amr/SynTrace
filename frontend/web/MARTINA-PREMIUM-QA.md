# SynTrace web — premium UI and reliability pass

Base: the supplied full frontend archive with the previous fixes, plus the scroll/Jarvis hotfix. GitHub `sprint-5` was checked at `3486a649a6d6df18b4f555b5c45fb4f6277d4b31`. No remote writes were made. All changes are within `frontend/web`.

## What changed
- Dashboard: new responsive KPI grid, project lifecycle, issue status and priority distributions, meeting review and integration panels, quick actions. Existing SynTrace colors and tokens are retained. Server-reported counts are shown only when available; unavailable values are not zero, and forbidden statistics are not displayed. The local project/meeting summaries are explicitly labeled as returned records rather than global totals. No invented historical charts or metrics.
- Scroll: root locked to viewport; desktop navigation and content scroll independently; chat owns its message scrolling. Compact conversation history is an overlay, not a zero-width grid column. The composer remains visible.
- Chat: fixed undefined history decoder; supports structured quoted excerpts when returned, camelCase and PascalCase response wrappers. One active send at a time, explicit cancellation, no automatic replay of a broken stream, in-memory drafts separated by conversation and cleared on scope changes. Late response and permission-change guards. More legible markdown, code/table overflow, message composer and Jarvis welcome. Existing APIs remain unchanged. Assistant UI visibility now follows the verified `Assistant.Use` backend ask permission; history remains gated by `Assistant.ReadHistory` and the API always enforces authorization.
- Project -> knowledge graph: fixed undefined setGraphQuery and passed selected project query to gateway; graph action is hidden when not authorized.
- Shared resource hook: ignore in-flight results after unmount.
- Prior meeting/profile/settings fixes are included. Profile photo remains local to the browser, not backend storage.

## Evidence in this environment
- TypeScript transpilation syntax check: 140 JS/JSX files, 0 syntax errors.
- Static local import resolution: 376 imports, 0 unresolved paths (including Vite ?raw imports). Checked undefined-identifier diagnostics: 0 after fixes. This is not a complete typecheck or security audit.
- Dashboard contract: 8/8 direct Node assertions passed. Vitest regression tests added; the full Vitest suite was not run here.
- Chromium isolated CSS scroll harness: 8/8 viewport/layout scenarios passed, including independent navigation and content scrolling, no document overflow, and visible chat composer.
- Chromium isolated real React components: Dashboard at 1536, 1280 and 390px widths, empty-statistics screen, desktop and mobile chat composer/message rendering. Tested refresh/navigation callbacks, Enter and Shift+Enter, stop callback, code/table rendering. Test fixtures used synthetic data and callbacks only, not a live account or real API. They are not included in production code.
- Jarvis renders in the isolated browser fixture; full character-motion quality and real API-driven state changes were not fully verified.

## Required before release
The supplied dependencies were Windows-specific; no clean Linux dependency install/production Vite build or full Vitest suite was completed in this environment. Run on your machine:

```
cd frontend/web
npm ci
npm run check
npm run dev
```

Preserve your real `.env` files. The ZIP deliberately excludes live secrets, `node_modules`, `dist`, and `.git`. Do not overwrite teammates' mobile/backend/AI files. Compare and merge if you have newer local web changes. Test sign-in with actual roles, chat history/stream/cancel/recovery, all dashboard permissions and integrations, two-participant meetings (mic/camera/share, reconnect, copilot), profile/preferences and responsive layout. Run `npm run audit:prod` before releasing. This is not a certification of production readiness or absence of all bugs.

If the ngrok deployment uses the repository's root docker-compose.yml, the host must rebuild only the web service after deploying the updated code:

```
docker compose --profile web up -d --no-deps --build react-web
```

Then hard refresh the browser. Do not rebuild or reset other services unnecessarily.
