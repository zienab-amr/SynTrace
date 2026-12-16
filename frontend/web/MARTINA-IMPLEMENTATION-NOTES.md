# SynTrace — React repair & Jarvis handoff

## Scope
Based on the supplied frontend ZIP, with targeted read-only comparison to `zienab-amr/SynTrace`, `sprint-5`. No remote commits, no changes to backend, AI, database, authentication implementation, or Flutter. Existing UI retained except scoped dashboard metric readability and the requested companion/profile enhancements.

## Implemented
- Workspace: desktop independent scrolling, mobile layout/scroll, chat bottom-follow only when the reader is near the bottom.
- Live meetings: connection lifecycle and stale event guards, camera/screen-share separation, track cleanup, fresh join credentials for authenticated reconnect, audio playback handling, AI panel visibility during calls, consent, capability-gated controls. Copilot actions read their own answer payload and support recovered answers rather than automatically sending the question again.
- Dashboard: normalize the server's nested metric DTO, distinguish zero/partial/unavailable/forbidden, show backend counts and GitHub metrics, refresh on demand; preserve original layout.
- Profile/settings: reuse existing pages and backend-supported self-profile, preferences and security controls; validate locally saved JPEG avatar and image dimensions, show avatar in settings. Current profile update contract does not include a photo field; picture is browser-local, not cross-device.
- Jarvis: isolated procedural WebGL character with an articulated mug, original mesh/materials, idle/blink/greeting/listening/thinking/responding/success/error states, greeting once per browser session, reduced motion and animation cleanup. Existing chat route and real request state drive the companion, no second chatbot or fake responses. A vector fallback is used if WebGL is unavailable. Meetings are excluded from the floating overlay to avoid obstructing call controls. No additional dependencies or external character assets. This is a procedural character, not a professionally authored Rive/GLB asset; full visual acceptance still needs a GPU browser review.

## Verified backend/Flutter contracts
- EmployeeController / UpdateEmployeeProfileRequest: GET/PUT `api/Employee/me` — first name, last name, phone number; no avatar field.
- DashboardController / DashboardStatisticsDTOs / DashboardStatisticsService: `api/dashboard/statistics`, nested state/data/reason metrics.
- MeetingRoomsController / IMeetingCopilotService: join, capabilities, consent, transcript, copilot action response (`suggestions`, `answer`, `evidenceScopeId`), recovered-answer operation.
- AssistantController: existing ask, stream, history and cancellation routes.
- NotificationsController and CurrentPermissionsController: existing preferences and effective permissions.
- Flutter live_meeting_repository, meeting_intelligence_controller, dashboard_statistics_repository and settings_repository: targeted parity review. Not a complete audit of every Flutter or AI module.

## Checks and limitations
- TypeScript transpile syntax scan across all 139 JS/JSX source files: zero syntax errors.
- Direct Node assertions for dashboard normalization: five passed.
- Full lint, Vitest, and Vite build were blocked by Windows-specific/incomplete bundled dependencies and npm DNS/network access in this environment. No authenticated backend or LiveKit end-to-end session was run.
- Isolated browser WebGL rendering was unavailable in the test environment. No claim of verified 3D appearance, animation quality, or production readiness.
- No comprehensive penetration test or dependency audit completed. Backend permission enforcement remains authoritative; UI checks do not substitute for backend authorization.

## Run locally
Use the supplied snapshot or apply the patch to its matching baseline. Preserve your existing `.env` configuration locally; actual environment files, node_modules, and dist are not included in the delivery.

```sh
cd frontend/web
npm ci
npm run check
npm run dev
npm run audit:prod
```

Before merging, manually verify desktop/mobile sidebar and chat scrolling, navigation without scroll jumps, two-person meeting join/leave/reconnect, separate camera/share, audio permissions, Copilot ask/recovered answer and consent, role-restricted data, dashboard zero/partial/unavailable values, profile save and local avatar, real chatbot streaming/cancel/error, Jarvis coffee animation on a GPU browser, reduced motion and fallback. Use test accounts only. Do not commit credentials or environment secrets.
