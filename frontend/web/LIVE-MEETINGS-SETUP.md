# Live Meetings — React integration

## Live media implementation

The React meeting room imports the official `livekit-client` package directly from the project's npm dependencies. No separately hosted ESM bundle or `VITE_LIVEKIT_CLIENT_MODULE_URL` is required.

The employee and guest join APIs must return:
- `serverUrl`: a secure LiveKit WebSocket URL (`wss://...`)
- `participantToken`: a short-lived participant token issued by the backend

Only the short-lived participant token is sent to the LiveKit server. Never expose LiveKit API keys or API secrets in Vite variables or browser code.

## Included in the React room

- LiveKit connection with automatic subscription to published tracks.
- Local and remote audio/video rendering.
- Microphone and camera enable/disable controls.
- Screen sharing through the browser's native screen-share permission flow.
- Participant join/leave and track subscription updates.
- Reconnecting/reconnected/disconnected states.
- Responsive meeting stage and device controls for desktop, tablet and mobile.
- Disconnecting media does not end the meeting; the backend lifecycle remains authoritative.

## Required runtime configuration

The backend must have LiveKit enabled and configured with the correct server URL, API key and API secret. These are backend-only secrets.

For local and production environments:
1. Set the backend `LiveKit:Enabled` setting to `true`.
2. Configure `LiveKit:Url`, `LiveKit:ApiKey` and `LiveKit:ApiSecret` on the backend host/container.
3. Ensure the browser can reach the LiveKit server over secure WebSockets and the required media ports.
4. Use HTTPS for deployed web clients so camera, microphone and screen capture APIs are available.
5. Ensure the backend join endpoint returns a valid LiveKit `serverUrl` and `participantToken`.

## Validation checklist

- Join the same meeting from a React browser and the Flutter app.
- Confirm both clients see and hear each other.
- Test microphone and camera permissions, mute/unmute and camera on/off.
- Test screen sharing and remote screen-share playback.
- Test a participant joining late and a participant leaving.
- Test reconnect after a temporary network interruption.
- Test guest invitations and transcription consent separately from media permissions.

A successful API join does not by itself prove media connectivity. If the API returns credentials but LiveKit does not connect, inspect browser console/network errors, backend LiveKit configuration, WebSocket reachability, TURN/STUN/media firewall rules and token grants.
