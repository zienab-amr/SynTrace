# Live Meetings — frontend integration notes

## What is now present

- Employee navigation entry: **Live meetings**, visible only when the verified permission snapshot contains `Meetings.ManageLiveSessions`.
- Project-scoped meeting list and room creation.
- Room capability checks and host lifecycle actions (start, cancel, end).
- Explicit transcription consent before employee join.
- Participant list and capability-gated participant removal.
- Guest invitations with expiration/use limits, revocation and public link generation.
- Public `/meeting/join` route, outside employee authentication/permission/realtime providers.
- Guest join/leave through the isolated guest API client; invitation token fragment is consumed and stripped from browser history, and the guest session token remains in component memory only.
- Transcript, private Copilot suggestions/actions and finalization status from the existing meeting-room API.
- `WatchMeeting`/`UnwatchMeeting` lifecycle and `meetingRoomChanged` refreshes through the existing Project Status hub.
- LiveKit room connection and media controls (microphone, camera, screen share, remote/local audio/video rendering) in the media panel.

## LiveKit dependency/configuration blocker

The current `package.json` and `package-lock.json` do not include `livekit-client`. Installing it was attempted, but npm registry access timed out in the build environment. No partial dependency or inconsistent lockfile was committed into this delivery.

The media panel therefore remains fail-closed until the team installs the official `livekit-client` package, builds/serves an approved ESM module entry, and sets:

```env
VITE_LIVEKIT_CLIENT_MODULE_URL=/assets/livekit-client.esm.js
```

The configured module must export `Room`, `RoomEvent`, and the official LiveKit room/track APIs used by the panel. Serve it from the same trusted origin or another origin explicitly approved by the deployment's CSP/CORS policy. Do not put LiveKit API keys or API secrets in Vite environment variables or browser code. Only the short-lived participant token returned by the backend is passed to `Room.connect`.

After the SDK is installed/configured, validate in a non-production environment:

1. Employee room creation/listing and host lifecycle actions.
2. Employee join with both consent choices.
3. Guest join with a valid invitation; then expired, revoked and exhausted invitations.
4. Employee/guest microphone and camera permissions, remote tracks, screen sharing and disconnect/reconnect behavior.
5. Participant removal and revoked guest behavior (must not auto-rejoin).
6. SignalR meeting events and transcript/Copilot/finalization refresh.
7. HTTPS, CSP, CORS and WebSocket reachability for the LiveKit server.

The frontend must not end a meeting because a tab closes or a participant loses network connectivity.
