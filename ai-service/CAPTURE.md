# Meeting audio capture and delivery

Run one standalone supervisor in an isolated test environment. This is opt-in. It does not run inside Uvicorn, start another analysis pipeline or write to Neo4j. The backend owns authorization, sequencing, persistence, analysis and publication.

## Speech provider selection

Start with the [speech lab](STT_LAB.md) for offline replay, consented comparison and fallback. External providers now require explicit STT_CLOUD_ALLOWLIST membership even for an existing Soniox account. Leave the allowlist empty during local-only tests.

## Setup

Use Python 3.12+ in a dedicated virtual environment from ai-service.

```sh
python -m pip install -r requirements-capture.txt pytest
python -m pytest tests/test_capture_worker.py tests/test_capture_speech.py tests/test_capture_completion.py tests/test_capture_metrics.py tests/test_capture_disconnect.py tests/test_capture_providers.py
```

The tests use synthetic PCM, a loopback WebSocket, fake room events and simulated responses. They require no API keys or participant recordings.

Inject AI_API_KEY and the selected provider credentials via the environment. For approved Soniox use, provide SONIOX_API_KEY and set STT_CLOUD_ALLOWLIST=soniox. Set CAPTURE_ENABLED=1 and run `python -m syntrace_ai.capture`. Set CAPTURE_BACKEND_URL to the trusted backend origin (default http://backend:8080 within the private network). Use secure transport outside private development networks. Keep credentials out of Flutter, source control and logs. The LiveKit URL and subscribe-only token come from the backend. No LiveKit API secret is required.

SONIOX_MODEL defaults to stt-rt-v6. Optional CAPTURE_TERMS is a comma-separated list of approved terms sent to the provider on each stream. Avoid tenant-specific terms in a shared worker. Soniox is provisional pending a consented comparison of Egyptian Arabic, English and mixed speech, accuracy, delay, cost and service limits. See [provider protocol](https://docs.soniox.com/api-reference/stt/websocket-api).

## Operational boundaries

- One process with one task per meeting and up to CAPTURE_MAX_ROOMS (default 4). Before discovery or journal access, a non-reconnecting RabbitMQ connection claims the exclusive queue `syntrace.capture.leader`. A competing process exits. Detection of channel loss cancels capture. Keep one replica and one shared broker vhost per deployment. This guard does not provide fencing across broker partitions or independent vhosts. No speech or other data enters the queue. Compose uses the existing private RabbitMQ service. Standalone runs require RABBITMQ_HOST, RABBITMQ_USER and RABBITMQ_PASSWORD, with port 5672 and vhost / by default. Prefer a broker account restricted to the capture queue. Each room permits up to 12 simultaneous microphone subscriptions. Video, screen sharing and worker publication are excluded.
- The active list refreshes every two seconds after discovery. Each room checks policy every 500 ms after a response and on media changes. A failed check cancels streams. Grants expire after at most two seconds from the request start. This bounds new sends under polling, not audio already transmitted. Synchronize clocks. Confirm the revocation target with the backend team.
- Worker removal and duplicate identity cancel the current streams and suppress rejoin while the meeting remains listed. A pending incomplete completion in the existing journal also blocks reconnect on restart with the same volume. A lost volume or cleared entry removes this local protection. The backend remains authoritative for durable removal. Other unexpected disconnects cancel pending output immediately. An ordinary room close freezes queued audio until the backend confirms the drain and cutoff. Bytes already sent cannot be recalled.
- Media uses bounded 16 kHz mono PCM queues. Each speaker gets an independent stream. Timing is estimated at frame reception from the backend clock. Provider timestamps map to the corresponding frames. Network delay and dropped frames affect timing.
- Only final tokens are assembled. Mixed language is tagged mul. Stable segment IDs and original consent timestamps survive HTTP retries. At most three attempts per batch. Permanent rejections stop that stream. Reconnection starts with live audio only. There is no durable audio backlog or guarantee against missing audio during an outage.
- A policy 409 freezes input. The worker rechecks the existing consent epochs via the internal capture/drain-policy route. The backend supplies the cutoff and revalidates each submitted segment. The worker requests provider-specific finalization and waits for final text and delivery receipts in normal and fallback modes. A failed drain, cancellation, uncertain recovery or rejected batch marks capture incomplete. Only the backend calls the live session end operation.
- For staging verify overlapping speakers, consent withdrawal and re-grant, forced removal, mute, track replacement, reconnect, delayed receipts and access loss in Flutter. Measure latency and transcription quality using authorized recordings before selecting a provider.

## Running the opt-in service

After the paired backend and AI upgrades, use the capture profile alongside ai. Enable CAPTURE_ENABLED=1 and provide the internal API key, selected provider settings and CAPTURE_RABBITMQ_USER and CAPTURE_RABBITMQ_PASSWORD through the deployment secret store. Provision a dedicated account on the shared / vhost with configure permission matching only ^syntrace\.capture\.leader$ and no read or write permissions. Compose passes these credentials to the worker as RABBITMQ_USER and RABBITMQ_PASSWORD. Missing values prevent startup. Keep one replica. The production override expects the matching syntrace-capture release image. The existing VM release scripts enumerate services explicitly. Coordinate start, stop and rollback with the operator before enabling this optional profile there.

```sh
docker compose --profile ai --profile capture config --quiet
docker compose --profile ai --profile capture up -d --build ai-capture
docker compose --profile ai --profile capture ps ai-capture
```

The readiness check reports a successful discovery cycle within 30 seconds. It does not measure speech quality. The volume holds a SQLite journal of room/worker IDs, completion flags and retry times. It contains no audio or transcript. Keep it across restarts. The worker retries completion after 409 while the room is ending. The backend seals once and has a 90-second drain window. Interrupted active meetings are reported incomplete. No raw audio is replayed. SIGTERM gives active streams a bounded drain without declaring a running meeting ended.

## Local review and quality measurements

In Jarvis, ask e.g. `Requirement: Reset password` or `متطلب: تسجيل الدخول`. A single explicit name or UUID can retrieve current project evidence with the host's short-lived SQL grant. Ambiguous, stale or denied results add no SQL evidence. Delivery acceptance does not prove deployment.

Use `python tests/score_capture.py path/to/review.jsonl` on approved samples outside the repository. One UTF-8 JSON object per aligned utterance, with reference and transcript strings, optional latencyMs from utterance end to persisted final text, and suggestions and requirements objects. Both contain expected and observed arrays of reviewer-assigned IDs. Match equivalent items to the same ID, label false positives separately and keep repeated predictions. The report includes word error rate after case folding and punctuation removal, nearest-rank p50/p95 delay and micro precision/recall. Missing denominators return null. Synthetic test results do not measure live model quality.

## One LiveKit meeting with ElevenLabs

Use the trial branch and its matching capture image. The optional overlay
targets one Flutter-created meeting and does not change the standard release.
Validate configuration without displaying credentials or starting services.

```sh
docker compose --profile ai --profile capture -f docker-compose.yml \
  -f scripts/meeting_lab/elevenlabs-trial.yml config --quiet
```

Supply STT_TRIAL_MEETING_ID for the approved test room. The trial defaults to
disabled, even when the normal CAPTURE_ENABLED flag is set. Check the LiveKit
and ElevenLabs free allowances for the full run, including each simultaneous
microphone, and confirm paid overages and automatic billing are disabled.
STT_TRIAL_FREE_CONFIRMED=1 records an operator confirmation only. It cannot
check a balance or limit the bill. If these conditions are unknown, leave
MEETING_TRIAL_CAPTURE_ENABLED off.

The enabled trial requires STT_CLOUD_ALLOWLIST=elevenlabs, ELEVENLABS_API_KEY
from the server secret store, the dedicated RabbitMQ account, and normal
backend authorization. After verification, MEETING_TRIAL_CAPTURE_ENABLED=1
selects the trial worker. It uses the existing LiveKit permissions, explicit
speaker consent, separate microphone streams, policy refreshes and transcript
acknowledgements. There is no provider fallback. Keep the existing journal
and exclusive worker guard. Foreign pending rooms block the trial before
discovery. Let the original worker finish them. Do not discard journal data.
Monitor usage and final transcript receipts, then stop the trial worker
after completion. Discovery alone does not prove transcription succeeded.
