# Meeting, Knowledge Graph and active Jarvis chat update

Base: previous Reference UI archive; GitHub sprint-5 head checked as `06fe96a3aa865e49c45dede2a46a4ad44346c7e1`. The frontend file changes from `875b993` to this head match the previous reference UI commit's ten paths. No push was made.

- Knowledge Graph: bounded focused-neighbor layout with pagination; all matching records available via record picker; overview, connected and provenance tabs; actual edges only. No fake scores, citations, relationships or AI suggestions. Graph and meetings use the approved dark presentation locally; other pages' theme is unchanged.
- Live meetings: readable cinematic room and guest states, controls, participant, transcript, Copilot and invitation sections. Existing service calls, permissions and consent remain. Media error is explicitly distinguished from connected state. Guest errors are visible. No new LiveKit endpoints or credentials.
- Chat: big welcome panel is shown only before typing/sending in an empty conversation. State indicator uses existing request state. Voice opt-in uses device-local speech synthesis voices only, speaks a welcome on activation and reads successful immediate responses after sending; not a new AI or voice backend. Audio stops on scope changes and on unmount; voices may not be installed or autoplay may be blocked. No microphone capture added.
- Animations are CSS transitions, glow and existing character states; the approved still artwork is not a new rigged 3D model.

## Validation
144 JS/JSX files parsed with TypeScript parser, zero syntax diagnostics. Ten direct Node assertions passed for the focused layout. Chromium isolated fixtures exercised real Graph component (desktop/mobile, selection, pagination, provenance) and real MeetingRoomPanel with a mocked failing LiveKit room (retry). This is not production testing. The full npm install/build, full Vitest suite, voice output and real LiveKit/AI connectivity were not verified. `focusLayout.test.js` is included for the project's Vitest suite.

## Integration
Merge frontend/web into the local repo while retaining original environment files. Run npm ci, npm run check, and test the actual room with two real participants. If media connection fails after a successful join, inspect the actual returned public wss host, TLS/WebSocket proxy, backend LiveKit configuration and media/TURN access. Never paste participant tokens or LiveKit API secrets in chat or put them in frontend environment files. See LIVE-MEETINGS-SETUP.md and MEETING-CONNECTION-CHECKLIST.md. Do not change backend configuration from the React repo.
