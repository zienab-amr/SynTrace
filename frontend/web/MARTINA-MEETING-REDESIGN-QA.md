# SynTrace React meetings — full frontend delivery

Base: the latest user-provided `SynTrace-frontend-meeting-redesign.zip`. This package contains the complete `frontend/web` source tree, not a patch. No GitHub writes, branch creation, backend changes, AI service changes, mobile changes, deployment edits, or production requests that mutate state were made.

## Changes
- Live meeting workspace: video-first layout, participant tiles, active-speaker indication, screen-sharing area without cropping, compact microphone/camera/share/leave controls, media reconnect/audio unblock, connection details, focus mode, and independently scrollable Transcript / Copilot / People / Invite / Settings tabs.
- Only the backend-reserved `transcription-{meetingId:N}` identity is excluded from human tiles. Its actual SDK connection is shown separately. It is not claimed to be transcribing successfully merely because it is connected.
- Transcript: Arabic/English direction, speaker, server-relative offset, language, follow-latest behavior and jump-to-latest while reading older segments. Retains the existing latest-500-segment buffer and incremental pagination.
- Copilot: real server processing state and sequence progress, question/answer, suggestions/risks, evidence, dismissal, wrap-up, error and review/finalization state. Existing evidence-scope and permissions checks retained.
- Project room list: server pagination and current-page search; invite, revoke, consent, removal, lifecycle, guest join and disconnect behaviors retained. Guest theme switch uses app's existing theme controller.
- Meeting AI: separate source cards, real analysis stats only after a result, compact form, reviewed evidence filtering and search, approval progress, meeting history, project memory, manual transcript assistant, document editing and rewrite, revisioned Jira draft approval and publication, and permission-gated original PDF page preview/download.
- Fixed a previous client-only deadlock: AI service `review_source` accepts a proposed requirement before `draft_accepted` creates its Jira draft. The client no longer requires the draft beforehand.
- Fixed the missing `getOriginalPage` integration. Backend `OriginalAsync` requires Meetings.ExportPdf and the relevant read permission. The UI now honors both. No new API routes invented.
- Guarded late media renew/join responses, consent receipts and stale analysis/project list responses.
- Separate light and dark meeting styles, responsive layouts, keyboard-visible focus and accessible call-control labels. Existing global application shell retained.

## Contract review (read-only, sprint-6)
- Backend `MeetingRoomsController`, `MeetingGuestsController`, `MeetingsController` and `MeetingGateway`: lifecycle, consent, guest access, invitations, participant removal, transcript/Copilot/finalization, evidence review, project memory, manual assistant, PDF, and Jira publication routes.
- Backend `MeetingTranscriptService.ConnectWorkerAsync` and `LiveKitTokenIssuer.IssueTranscriptionWorker`: reserved worker identity, no publishing grant.
- AI service `meetings/meeting_notes.py`, `review_source` and `draft_accepted`: proposal acceptance precedes generating missing drafts. Individual draft review remains separate from source approval and publication.
- Production Nginx CSP and deployment configuration are byte-identical to supplied source, including the HTTPS/WSS LiveKit origin and media-src blob:.

## Verification
- `npm ci` succeeded with the supplied package lock.
- `npm run check` runs oxlint, Vitest and Vite production build.
- Existing and added automated tests exercise API-shaped responses and mocked LiveKit lifecycle, privacy, guest consent, PDF previews, and proposal approval. Mocked tests are not real WebRTC or AI-service execution.
- Browser QA used actual React components with a local fixture for HTTP and the LiveKit SDK, at 1440 × 900 and 390 × 844. Both themes exercised analysis submission/review, meeting join, microphone toggle, panel switching, Copilot question/answer and guest entry/leave. No horizontal overflow at 390px. Test fixtures were excluded from the delivery.
- Existing lint warnings and Vite chunk-size warning remain; no lint errors. No authenticated production end-to-end meeting, camera/mic hardware, transcription capture, AI model inference, or real Jira publication was run.

## Use
1. Extract the ZIP. Replace/merge the supplied `frontend` source into your local repository after backing up any local modifications.
2. Preserve your local .env files and settings.
3. In `frontend/web`, run `npm ci`, then `npm run check`.
4. Start with `npm run dev` or your team's normal server deployment process.
5. Test an authenticated real call with a consenting speaker, a guest, camera/mic, transcript, Copilot, ending and analysis review before release.

Dependencies (`node_modules`), generated build output (`dist`), live secrets and temporary test fixtures are intentionally not included. The package lock and example environment files are included.
