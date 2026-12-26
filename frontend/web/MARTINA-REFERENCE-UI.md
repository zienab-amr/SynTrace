# Jarvis reference UI — React-only delivery

Base: the supplied `SynTrace-frontend-Jarvis-unified-UI.zip`, matching the frontend changes pushed in `875b993`; GitHub sprint-5 head checked at `875b993eb04aaacc91183f9b357aa265913fd8bb`. No push performed.

## Changes
- Reference artwork: the approved concept's robot isolated as a transparent WebP. The same portrait appears in the greeting, message avatar and floating companion. CSS floating, entry, response and orbit animations; the existing articulated WebGL coffee animation remains for the thinking state. It is a different renderer from the concept portrait, not the same fully rigged character.
- Reference layout: full-width welcome banner, compact metric row, real-data lifecycle donut and task bars, recent meeting records, paired knowledge panels. Decorative neon waves are not historical metrics. All values come from existing props and API contracts; no invented growth trends, activity or graph data.
- Chat: hero stays above independently scrolling messages; existing history drawer starts closed and remains accessible; existing send, stop, retry, edit, reply, context, history and source handlers remain unchanged. Existing profile avatar prop remains wired. Visual waveform indicates actual request state, not audio. No TTS added because the requested scope was presentation only.
- Dark Mode matches the reference direction; Light Mode is preserved as an alternative, with the same layout. Actual data, available actions, viewport and asset differences prevent pixel-for-pixel identity with concept images.
- No backend, Flutter, AI, authentication, permission, API, dependency or configuration changes. Keep original environment files when merging. No node_modules, credentials or build outputs in the archive.

## Verification in this environment
- TypeScript transpile syntax check: 141 source files, zero syntax errors.
- Static local-import scan: 382 imports checked, zero missing; zero unresolved-identifier diagnostics in the checked categories.
- Chromium isolated React-component fixture: 7/7 cases passed (desktop dashboard dark, laptop dashboard light, mobile dashboard dark, dashboard empty state, desktop chat dark, laptop chat light, mobile chat dark). Checked no document overflow, actual refresh/navigation callback dispatch in dashboard, chat composer Shift+Enter/Enter, stop callback, avatar rendering and markdown table/code. Fixture has synthetic data and simplified outer shell; not an end-to-end deployment test.
- Full Vite production build could not run with the available incomplete Windows-oriented node_modules (vite CLI module missing; npm wrapper not executable). Run npm ci, npm run check on the target system before push.
- Existing assistant streaming failure is not fixed by UI changes; actual integration and meetings not retested in this delivery.
