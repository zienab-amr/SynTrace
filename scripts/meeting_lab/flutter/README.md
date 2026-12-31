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

The Android integration test starts in ProjectLiveMeetingsScreen after signing in. The app uses a temporary loopback TLS certificate for LiveKit. The finalization fixture supplies a review source only after the real room has ended. Review data and the Jira response are synthetic. The test discards the first successful execution response to exercise readback without another write. LAB-101 is local to the run and is never sent to Atlassian.

Use the job conditions in .github/workflows/panel-lab.yml to distinguish the SQL contract, Flutter regression and Android runs. A successful emulator run is not evidence of physical microphone quality, live OAuth, cloud delivery or production performance. Never copy credentials, customer data or actual transcripts into tests or logs.
