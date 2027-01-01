# SynTrace speech provider lab

The same microphone path can use Soniox, Deepgram, ElevenLabs or local Faster Whisper. The worker starts only with `CAPTURE_ENABLED=1`. An empty `STT_CLOUD_ALLOWLIST` blocks all three external services, even if a key exists. This applies to existing Soniox installations as well. Test in a separate environment. No change to a release branch, running deployment, meeting data or volumes is needed.

## Start without accounts or payment

Use a fresh Python 3.12 environment in `ai-service`. The example paths put the sample, reference and model directory outside the repository. These tests generate synthetic audio and use WebSocket servers on loopback. They do not download weights, use credentials, publish speech or contact a billing service.

```sh
python -m pip install -r requirements-capture.txt pytest
python -m pytest -q tests/test_capture*.py
```

For Windows shells that do not expand globs, run `python -m pytest -q tests -k capture` in an environment with the full AI test dependencies, or pass the capture test filenames explicitly.

### Replay one WAV offline

Install `python -m pip install -r requirements-whisper.txt`. Point `--model-dir` at a **local** CTranslate2 multilingual Whisper directory, including model.bin, config.json, tokenizer.json and the vocabulary. A raw Transformers checkpoint needs conversion. The decoder uses CPU INT8, two threads, beam size 1 and no automatic model fetch. Store models and authorized samples outside the checkout.

If no model is available, this optional one-time public download obtains the standard multilingual small model, with no transcription API key. It needs network access and disk space. The Egyptian fine-tune used for local evaluation is a separate model.

```sh
python -c "from huggingface_hub import snapshot_download; snapshot_download('Systran/faster-whisper-small', local_dir='../../whisper-small')"
python -m syntrace_ai.capture.replay ../../sample.wav --model-dir ../../whisper-small
```

For the Egyptian model see [IbrahimAmin's checkpoint](https://huggingface.co/IbrahimAmin/code-switched-egyptian-arabic-whisper-small). Convert to CTranslate2 INT8 and include the matching multilingual Whisper Small tokenizer. Check the model and data licenses for the intended use.

Replay accepts one approved mono 16-bit PCM WAV at 16 kHz, up to 5 minutes. Convert a separate test file if needed with `ffmpeg -n -i ../../input.wav -ac 1 -ar 16000 -c:a pcm_s16le ../../sample.wav`. Replay needs no LiveKit, RabbitMQ, backend, AWS or Docker. It sends frames at speech speed. No transcript is printed unless you pass `--show-text` in a private terminal. Do not put that option in CI logs. No WAV or transcript is written by this command.

## Live Copilot verification

The isolated host uses synthetic employees, three consenting tracks and a fourth track with
no grant. Its internal endpoints drive the production pending-work check, analysis processor,
private Copilot service and finalizer. The lab bypasses production login and background scheduling.
It never approves a meeting or publishes a Jira issue.

The six cases cover ambiguity, a missing parameter, a changed retention rule, an open question,
an unsupported delivery claim and a migration risk. Keep the reference words, category and
meaning checks in the evaluator. Only audio and the two authorized kickoff records enter the
meeting. The assistant must return the correct type with appropriate evidence before the next
turn. Here the reminder must cite both the recorded open question and the speaker's return to
that topic. Memory-only reminders in other scenarios remain valid. A separate team question
must cite the migration estimate. Closing checks all stored segments, a summary, pending review
and zero published drafts. These checks count accepted evidence and selected semantic indicators. They
do not score every word of the final summary.

For the bilingual scenario, two different tracks play simultaneously in each of three waves.
Each track contains Arabic and English. The three microphones rotate across the waves. Verify overlapping playback and SQL
intervals, then group by participant ID even if the later speaker finishes first. A pass
requires both the Arabic topic and English subject on that track. The runner sends only
synthetic display fields to a Flutter widget test while the room is active. A separate Android
emulator can replay the captured updates through the real controller and panel, with a fixture
repository. Each check locates the text, quote and line numbers in the corresponding card. It
opens the relevant reference, checks the source and ID, closes it and checks that revoking
access removes all the cards. The emulator uses the local Dart VM directly. Production SignalR,
physical microphones and login are outside these tests.

Compare the same voices, provider and turn schedule before drawing performance conclusions.
`receiptMs` measures time from the end of a clip to the last backend receipt for that speaker.
`speechMs` also includes waiting for the other speaker and confirming the segments in SQL.
`assistMs` measures the shared call to the analysis processor once a wave is ready.
`totalMs` measures each turn from the end of speech to the backend response. The six-turn
mean and maximum are computed from these numbers. Paired turns share a completion time.
`uiMs` measures the local test handoff and Flutter widget acknowledgement. The question,
wrap-up and post-meeting processing run separately. The CPU runner primes static instructions
before joining. The local model benchmark uses reference text and excludes audio and transport.

Run the offline checks on a disposable checkout with the capture dependencies installed.

```sh
python -I -m unittest discover -s scripts/meeting_lab -p test_copilot.py -v
```

See the conditions in `.github/workflows/panel-lab.yml` and `.github/workflows/meeting-lab.yml`
for the separate offline, multilingual local and opt-in cloud runs. The owner-only speech jobs
on the lab branch use six single-use Scribe sessions at most, each limited to 16 seconds.
They never retry a failed session. Provider billing is separate from the measured latency.
Use synthetic test data only. Do not forward real room payloads to CI, even in encoded form.

## Reproduce the meeting settings in an isolated Compose project

Use a fresh host with test data and dedicated credentials. From the repository root, supply
the required base Compose variables from a private lab environment. Validate without starting
services or making a speech request.

```sh
EMBED_MODEL=nomic-embed-text docker compose -p syntrace-meeting-lab --profile ai --profile capture \
  -f docker-compose.yml -f docker-compose.meeting-lab.yml config --quiet
```

The overlay runs the meeting steps on Ollama with `qwen3:4b-instruct` and waits for both
model pulls. Keep `EMBED_MODEL=nomic-embed-text` across the fresh stack to match the lab.
Never switch embedding models on an existing graph. Startup can download model weights.
Both Jira dispatch paths are disabled. The release scripts do not include this overlay.

Capture stays off even when the base environment enables it. A separately authorized live
test requires `MEETING_LAB_CAPTURE_ENABLED=1`, `STT_CLOUD_ALLOWLIST=elevenlabs`, a server-side
`ELEVENLABS_API_KEY`, working LiveKit and the dedicated [capture credentials](CAPTURE.md).
The normal Docker worker uses the provider key directly. The one-use tickets and time limit
in the GitHub meeting scenario only apply to that scenario. Validate consent, credit and
limits before any live use. The configuration check never starts the worker.

## Choosing providers

| Worker variable | Meaning |
| --- | --- |
| STT_MODE | normal (default), fallback, compare or [elevenlabs-trial](CAPTURE.md#one-livekit-meeting-with-elevenlabs) |
| STT_TRIAL_MEETING_ID | Single approved live room UUID for elevenlabs-trial |
| STT_TRIAL_FREE_CONFIRMED | Operator confirmation after checking free allowances and disabling paid overages. Does not enforce a spending cap |
| STT_PROVIDER | normal or fallback primary. soniox by default. local, deepgram and elevenlabs are also supported |
| STT_FALLBACK | Ordered comma-separated alternatives in fallback mode only |
| STT_CLOUD_ALLOWLIST | Explicit comma-separated external names. Empty by default. Required even for fallbacks |
| STT_COMPARE_PROVIDERS | At least two different names in compare mode. Do not set a fallback |
| STT_COMPARE_MEETING_ID | Exact nonzero test meeting UUID for live comparison |
| STT_COMPARE_APPROVED | 1 only after permission to share the test audio with every selected provider |
| STT_LOCAL_MODEL | Local directory for worker or replay. The Docker overlay mounts the host directory read-only |

| Name | Stream | Credential |
| --- | --- | --- |
| soniox | [Soniox](https://docs.soniox.com/api-reference/stt/websocket-api), SONIOX_MODEL defaults to stt-rt-v6, Arabic and English hints, optional CAPTURE_TERMS | SONIOX_API_KEY |
| deepgram | [Nova-3 Multilingual](https://developers.deepgram.com/docs/multilingual-code-switching), Arabic and English hints, model improvement opt-out, final results only | DEEPGRAM_API_KEY |
| elevenlabs | [Scribe v3 Live](https://elevenlabs.io/docs/api-reference/speech-to-text/v-1-speech-to-text-realtime), multilingual, manual commits on silence or at 20 seconds, segment timing from PCM boundaries | ELEVENLABS_API_KEY |
| local | Offline Faster Whisper, silence segmentation or 12-second maximum chunks. One concurrent CPU inference per worker | Local model only |

Keep credentials server-side and out of files tracked by Git. The worker also requires its internal backend and dedicated broker credentials. Inject only the provider secrets actually needed. Keep model names and glossary terms generic. Each microphone uses an independent recognizer per active provider. Concurrency and credit usage can multiply rapidly. An allowlist permits sending audio and **does not impose a spending cap**. Use accounts with verified free credit and billing disabled, or stay local. Never share real meeting audio without participant consent. Disable model training or retention in the vendor accounts as required.

### Normal and fallback

For a standalone local worker use `STT_MODE=normal`, `STT_PROVIDER=local`, an empty cloud allowlist and the local model path. See [the worker prerequisites](CAPTURE.md) before connecting to any meeting. The base image contains the three WebSocket adapters. For local testing add the optional overlay instead of the production override. Set the absolute host directory in STT_LOCAL_MODEL and select local explicitly. This command validates configuration without starting services.

```sh
docker compose -f docker-compose.yml -f docker-compose.whisper.yml --profile ai --profile capture config --quiet
```

The overlay builds a separate local-whisper image with optional packages and a read-only bind. The released production image has no model weights or Whisper runtime. Do not use this test overlay as a deployment override.

Example of an opt-in fallback configuration after checking credit and consent

```dotenv
STT_MODE=fallback
STT_PROVIDER=deepgram
STT_FALLBACK=local
STT_CLOUD_ALLOWLIST=deepgram
```

An upstream outage can move that mic to the next explicitly configured provider. The replacement receives only subsequent frames, never a replay. The meeting is marked incomplete because words can be lost during the switch. Withdrawal, backend rejection, delivery failure, shutdown and expired grants do not initiate failover. The fallback applies per speaker stream. A fresh track starts with the primary again. A missing credential or unavailable local model at startup fails validation instead of silently choosing another service.

### Comparison

Use a dedicated staging worker, broker vhost and a test meeting. The worker still holds the original exclusive leader lock. Do not run it next to the normal supervisor on the same vhost. Use the same test audio, context and timing to compare the providers. The example deliberately leaves approval and cloud access off.

```dotenv
STT_MODE=compare
STT_COMPARE_PROVIDERS=soniox,deepgram,elevenlabs,local
STT_COMPARE_MEETING_ID=
STT_COMPARE_APPROVED=0
STT_CLOUD_ALLOWLIST=
```

Live comparison requires the test UUID, explicit approval and the matching allowlist and credentials. The service uses the existing per-speaker consent checks. It connects only to that room. It can read discovery and policy and request the worker connection. It cannot submit transcripts or call capture completion. It skips the normal journal and never launches analysis or writes tasks. A dedicated test meeting may therefore expire with an incomplete capture. A stalled candidate is stopped independently. At room exit, the worker emits one `stt_comparison` JSON event with aggregate-only statistics. The report includes attempted audio time, words, segments, failures and estimated p50/p95 final delay based on the last 4096 observations. The actor or meeting ID and speech are omitted. Keep failure and completion flags alongside any scores.

Cloud replay uses the same adapters. It needs an explicit `--allow-cloud` for that invocation and ignores the worker allowlist. Only run this example after checking account balances, data policy and authorization. Remove any unavailable provider from both lists. Add `--fallback local` with a **single** primary instead of passing a provider list to simulate failover.

```sh
python -m syntrace_ai.capture.replay ../../sample.wav --model-dir ../../whisper-small --providers soniox,deepgram,elevenlabs,local --allow-cloud soniox,deepgram,elevenlabs --reference ../../reference.json
```

### Quality review

Repeat replay separately on Egyptian, English and mixed WAVs. Provide one aligned reference JSON per file. The following values illustrate the format. Supply your own reviewer labels only after evaluating the downstream output in isolation.

```json
{
  "text": "لازم نعمل push للكود على staging قبل release",
  "terms": ["push", "staging", "release"],
  "usdPerMinute": {"local": 0},
  "expected": {"tasks": ["t1"], "requirements": ["r1"]},
  "observed": {"local": {"tasks": ["t1"], "requirements": []}}
}
```

The report computes normalized word error rate, Arabic-script and Latin-script word errors, selected term hits, approximate final latency and estimated cost from supplied per-minute rates. Rates exclude rounding, grace periods, add-ons and infrastructure. Script scores describe spelling, not language accuracy. Repeated predictions count against precision. Task and requirement precision and recall use human-aligned IDs. No semantic evaluator runs automatically. Missing rates, references or labels never become invented scores. `null` means an undefined or unavailable metric. Use complete, failure-free runs with matching audio seconds to choose a provider. Check omissions, negation, names and numbers manually.

The live route allows 12 seconds for remote finalization and up to 42 seconds for local CPU work while the supervisor refreshes permission. Replay can wait up to 120 seconds for the local decoder. A slow CPU can fall behind, particularly with several microphones. Queue overflow or an uncertain finish makes a run incomplete. Check real end-to-end latency and provider limits before deployment. Exit code 0 means the replay drained, 1 means incomplete, and 2 indicates a configuration or execution failure.
