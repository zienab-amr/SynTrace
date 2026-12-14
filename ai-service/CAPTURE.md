# Meeting audio capture (tasks 19 and 20)

Run one standalone supervisor in an isolated test environment. This is opt-in. It does not run inside Uvicorn, start another analysis pipeline or write to Neo4j. The backend owns authorization, sequencing, persistence, analysis and publication.

## Setup

Use Python 3.12+ in a dedicated virtual environment from ai-service.

```sh
python -m pip install -r requirements-capture.txt pytest
python -m pytest tests/test_capture_worker.py tests/test_capture_speech.py
```

The tests use synthetic PCM, a loopback WebSocket, fake room events and simulated responses. They require no API keys or participant recordings.

After approval for external speech processing, inject AI_API_KEY and SONIOX_API_KEY via the environment. Set CAPTURE_ENABLED=1 and run `python -m syntrace_ai.capture`. Set CAPTURE_BACKEND_URL to the trusted backend origin (default http://backend:8080 within the private network). Use secure transport outside private development networks. Keep credentials out of Flutter, source control and logs. The LiveKit URL and subscribe-only token come from the backend. No LiveKit API secret is required.

SONIOX_MODEL defaults to stt-rt-v6. Optional CAPTURE_TERMS is a comma-separated list of approved terms sent to the provider on each stream. Avoid tenant-specific terms in a shared worker. Soniox is provisional pending a consented comparison of Egyptian Arabic, English and mixed speech, accuracy, delay, cost and service limits. See [provider protocol](https://docs.soniox.com/api-reference/stt/websocket-api).

## Operational boundaries

- One process with one task per meeting and up to CAPTURE_MAX_ROOMS (default 4). A distributed lease is required before running multiple replicas. Each room permits up to 12 simultaneous microphone subscriptions. Video, screen sharing and worker publication are excluded.
- The active list refreshes every two seconds after discovery. Each room checks policy every 500 ms after a response and on media changes. A failed check cancels streams. Grants expire after at most two seconds from the request start. This bounds new sends under polling, not audio already transmitted. Synchronize clocks. Confirm the revocation target with the backend team.
- Media uses bounded 16 kHz mono PCM queues. Each speaker gets an independent stream. Timing is estimated at frame reception from the backend clock. Provider timestamps map to the corresponding frames. Network delay and dropped frames affect timing.
- Only final tokens are assembled. Mixed language is tagged mul. Stable segment IDs and original consent timestamps survive HTTP retries. At most three attempts per batch. Permanent rejections stop that stream. Reconnection starts with live audio only. There is no durable audio backlog or guarantee against missing audio during an outage.
- Room disappearance, loss of authorization and policy 409 stop capture. Pending data is discarded on cancellation. Final drain, incomplete-capture reporting, /capture/complete, shutdown orchestration and Compose deployment belong to task 21. Do not deploy to production until these are wired and tested. The backend currently permits a limited drain interval and owns the final cutoff.
- For staging verify overlapping speakers, consent withdrawal and re-grant, forced removal, mute, track replacement, reconnect, delayed receipts and access loss in Flutter. Measure latency and transcription quality using authorized recordings before selecting a provider.
