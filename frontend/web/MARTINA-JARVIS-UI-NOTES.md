# Jarvis unified visual refresh

Base: supplied SynTrace-frontend-premium.zip; the normalized source tree was cross-checked against sprint-5 commit 589091d3efe09dbd6fe2ed27fb32b77903af4560 (all src groups matched). Existing environment files are intentionally not bundled. Keep your local .env files and do not overwrite newer team work.

## Changes
- Shared Jarvis hero and scoped visual tokens for Dashboard and chat; original procedural WebGL avatar and vector fallback retained. Greeting uses the current user's name. Motion follows existing companion state and respects reduced-motion settings.
- Dashboard KPI and existing distribution panels restyled without changing calculations, data requests or permission rules. Hero shortcuts use existing navigation handlers and allowed views.
- Chat history brand uses Jarvis; current profile avatar is passed through existing React props for user messages. Current reply, send, stop, history, source, and meeting controls remain in place. No new API or speech service.
- CSS preserves existing scroll owners; no dependencies or package changes.

## Verification
- 141 JS/JSX source files parsed, zero syntax errors. 379 relative imports checked, zero missing. Zero unresolved-identifier diagnostics in the targeted static check.
- Seven isolated Chromium React component scenarios passed (desktop/mobile, dark/light, unavailable statistics, refresh and navigation callbacks, composer submit/stop callbacks, profile image, markdown and layout). The browser fixture uses sample data and callback stubs, not a live account or service.
- WebGL may use the existing vector fallback depending on the browser; this is not a rigged model identical to the rendered concept. The waveform is a visual state indicator, not audio playback. The current request was UI-only: streaming errors, audio features, backend, and authentication have not been changed.
- Production Vite build, full Vitest suite, deployed end-to-end checks and real AI streaming are not verified in this environment. Run npm ci && npm run check locally before pushing.
