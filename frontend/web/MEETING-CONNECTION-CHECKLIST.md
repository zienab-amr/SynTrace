# SynTrace Live Meetings — connection checklist

## React behavior

- Joining a room now starts the LiveKit media connection automatically after the backend returns the participant credentials.
- Microphone and camera remain off until the participant explicitly enables them.
- If the media connection fails, the room stays open and exposes a retry action.

## Backend LiveKit configuration is required

The React app cannot create a real audio/video room by itself. The backend must issue a LiveKit participant token and the browser must be able to reach the LiveKit WebSocket/media server.

In the backend deployment's `.env` file (the one used by Docker Compose), configure these values with the actual LiveKit deployment credentials:

```dotenv
LIVEKIT_ENABLED=true
LIVEKIT_URL=wss://YOUR-LIVEKIT-HOST
LIVEKIT_API_KEY=YOUR_LIVEKIT_API_KEY
LIVEKIT_API_SECRET=YOUR_LIVEKIT_API_SECRET
```

Then recreate/restart the backend so it receives the settings. The repository's Compose default is `LIVEKIT_ENABLED=false` when it is not explicitly set. With that default, the meeting room may exist in the database but the backend cannot issue working LiveKit media credentials.

**Security:** keep `LIVEKIT_API_KEY` and `LIVEKIT_API_SECRET` only in the backend environment. Never add them to React `.env`, `VITE_*` variables, source code, or the browser bundle.

## Browser and network requirements

- Use HTTPS for the deployed React site (localhost is treated as a secure development context by modern browsers).
- The returned media URL must be `wss://...` and reachable from the participant's network.
- Allow WebRTC media traffic through the LiveKit host/firewall and configure TURN when participants are behind restrictive NAT/firewalls.
- Allow camera/microphone permissions only when the participant presses the corresponding controls.

## How to isolate a failed join

1. Open DevTools → Network and inspect `POST /api/meeting-rooms/{id}/join`.
2. Confirm the response includes `serverUrl` (`wss://...`) and a non-empty `participantToken`.
3. If the API call fails or returns no credentials, check backend logs and the four backend environment variables above.
4. If credentials are returned but LiveKit connection fails, inspect the browser console/network WebSocket error and verify LiveKit reachability, TLS certificate, firewall and TURN configuration.
5. Test React and Flutter against the same backend and the same LiveKit deployment. A Flutter success against a different environment does not validate the React environment.
