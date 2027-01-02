# Flutter meeting verification

The lab runs on disposable GitHub-hosted machines on the STT experiment branch. It uses generated employee accounts and a new SQL database. The checks below use no ElevenLabs credit. Live speech evaluation runs separately.

## Run the mobile tests

From the mobile directory with the Flutter version in its Dockerfile, run the existing tests with normal release defaults.

```sh
flutter pub get --enforce-lockfile
flutter test test/features/live_meetings test/features/meetings
```

The controller suite deliberately stalls transcript paging. A permitted card should appear before the pending page returns. A failed read must hide the other response. A burst of 25 refresh requests while busy should produce only one follow-up refresh.

## Interpreting bilingual results

The six assistant decisions check the speaker, topic, cited words and required references. A correct classification can still contain a transcription error. The engineering run reports `arabic-fidelity` separately for the Arabic introductions, including word errors and exact matches after ignoring vocalization and punctuation. The score does not cover the English text or measure reasoning quality. To check this evaluator without a provider, run `python3 -I -m unittest discover -s scripts/meeting_lab -p test_technical.py` at the repository root.

## Publication boundaries

The default build does not make external Jira writes. The Android lab includes both ENABLE_MEETING_CONTRACT and ENABLE_MEETING_JIRA_EXECUTION. Both are Dart build flags. They do not grant user permissions or authorize a Jira project. The app requires the current session, the matching approved revision, read and publication permissions, a server-enabled plan and an explicit confirmation per step. A completed step is never offered again.

The mobile publication contract check uses the production API, EF persistence, permission checks, gateway, publisher and Jira request builder. Its test-only HTTP handlers answer only simulated review and Jira requests. They have no network fallback. It tests a second account, an outdated revision, a mismatched request ID, and two identical execution requests. Exactly one issue request must reach the handler. Completion and the final ledger are checked separately.

The Android integration test starts in ProjectLiveMeetingsScreen after signing in. The app uses a temporary loopback TLS certificate for LiveKit. The Android replay follows one generated room ID through consent, the live question, shutdown and finalization. The capture client submits one synthetic final segment after the host grants consent. The isolated SQL, SignalR, paged transcript, local meeting service and Neo4j produce a real source. The client verifies that the same quote and clarification appear there. Flutter must observe completion on its own GET and may not replace the finalization response.

The review boundary supplies a reviewer-authored clarification draft associated with that source. An unclear request has no automatic implementation draft. The approval and Jira HTTP responses at the two test boundaries are synthetic. The test discards the first successful execution response to exercise readback without another write. LAB-101 is local to the run and is never sent to Atlassian.

Use the job conditions in .github/workflows/panel-lab.yml to distinguish the SQL contract, Flutter regression and Android runs. A successful emulator run is not evidence of physical microphone quality, live OAuth, cloud delivery or production performance. Never copy credentials, customer data or actual transcripts into tests or logs.

## Measuring latency

The speech run uses three overlapping pairs and one non-consenting participant. It reports separate timings. The Android step replays the selected synthetic evidence and is excluded from the live timing.

| Field | Measurement |
| --- | --- |
| live.totalMs | End of a speaker's phrase to the processed room state |
| visible | End of each phrase through authenticated readback and Flutter widget acknowledgment |
| ask | On-demand question with a verified citation |
| wrap | Check for outstanding clarifications before ending the room |
| review.fromEndMs | End request through sealed capture, analysis, storage, observation and retrieval of a pending review |

Only the isolated overlay enables both MEETING_LOCAL_CUES and MEETING_LOCAL_REVIEW. Paged transcripts require the operation recovery and incremental transcript options. Explicit local cues reuse the ordinary line, reference, privacy and duplicate checks. A partial or ambiguous pair is evaluated in its original context by the model.

The checked-live-open route accepts one to seven fully cited, unresolved turns within 1,800 characters. It requires a completed capture, a matching project and session, exact quotes, stable sequence numbers and a single verified cue per turn. It creates no agreement, owner or implementation draft. If evidence is incomplete or a decision may be present, the ordinary extraction, writing and planning path remains in use. Measure those runs separately. Disabling both local flags restores the normal model path.

The offline Android run uses the inventory notification example in technical.py and requires no external speech request. The speech-linked Android run takes the evidence and question from the sealed synthetic call. Both use the same isolated transport. No Jira credentials belong in either run.

## Private Flutter Web publication trial

The release Dockerfile and CI builds keep Jira execution off. Run the following
commands from the repository root with the Flutter version pinned in the mobile
Dockerfile. Serve the output only in an isolated, access-controlled test session
with the normal same-origin gateway. Do not replace the public Flutter bundle.

```sh
(cd mobile && flutter pub get --enforce-lockfile)
bash scripts/meeting_lab/flutter/web_trial.sh
```

The preview in `mobile/build/meeting-trial-preview` can prepare a plan but cannot
stage or send it. Check the linked site and SYNTECH project, search for an existing
test issue, and review the meeting evidence. Select the approved single Task
without subtasks and copy its test request ID from the preparation screen.
This ID is public build metadata derived from the tenant, operator, meeting,
draft and revision. Never provide a password, token or OAuth material.

```sh
bash scripts/meeting_lab/flutter/web_trial.sh "$REVIEWED_REQUEST_ID"
```

The output in `mobile/build/meeting-trial-single` requires that same account and
revision. Check the plan again before staging. Only a matching staged receipt
from the current screen can enable sending. An explicit confirmation consumes
the local attempt before the request leaves the app. If the response is lost,
read the server ledger and synchronize a confirmed result. Never start a new
draft to retry an uncertain outcome. A reload cannot arm an existing ledger.
The server remains responsible for access, project policy and idempotency.
