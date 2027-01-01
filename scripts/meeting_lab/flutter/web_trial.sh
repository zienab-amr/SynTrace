#!/usr/bin/env bash
# Build only. Never replace the shared Flutter bundle or publish a ticket here.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../../../mobile"
request=${1:-}
if [[ $# -gt 1 || ( $# == 1 && ! "$request" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$ ) ]]; then
  echo "Pass either no argument for preview or the single reviewed request UUID." >&2
  exit 2
fi
mode=preview
if [[ -n "$request" ]]; then mode=single; fi
flutter build web --release --no-pub --output="build/meeting-trial-$mode" \
  --dart-define=APP_ENV=staging --dart-define=API_BASE_URL=/api \
  --dart-define=ENABLE_MEETING_CONTRACT=true \
  --dart-define=ENABLE_MEETING_JIRA_EXECUTION=true \
  --dart-define="MEETING_WEB_TRIAL_REQUEST=$request"
