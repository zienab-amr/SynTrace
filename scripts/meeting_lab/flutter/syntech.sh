#!/usr/bin/env bash
# Build in isolation. The check-only mode never launches a client.
set -euo pipefail
umask 077
[[ "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted ]]
mode=${1:?check, preflight, or one}
[[ "$mode" == check || "$mode" == preflight || "$mode" == one ]]
base="$PWD/scripts/meeting_lab/flutter"
cd mobile
version=$(sed -n 's/^ARG FLUTTER_VERSION=//p' Dockerfile)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
git clone -q --depth 1 --branch "$version" https://github.com/flutter/flutter.git "$RUNNER_TEMP/flutter"
export PATH="$RUNNER_TEMP/flutter/bin:$PATH"
flutter config --no-analytics >/dev/null
flutter pub get --enforce-lockfile >"$RUNNER_TEMP/pub"
mkdir -p integration_test test_driver
cp "$base/syntech_test.dart" integration_test/
if [[ "$mode" == check ]]; then
  sed -i '/^dev_dependencies:/a\  integration_test:\n    sdk: flutter' pubspec.yaml
  flutter pub get >"$RUNNER_TEMP/integration-pub"
  dart analyze --no-fatal-warnings integration_test/syntech_test.dart
  flutter test --no-pub -r expanded test/features/live_meetings test/features/meetings
  exit 0
fi
source "$base/android.sh"
sed -i 's/applicationId = "com.example.mobile"/applicationId = "com.example.mobile.syntechcheck"/' android/app/build.gradle.kts
grep -q 'applicationId = "com.example.mobile.syntechcheck"' android/app/build.gradle.kts
sed -i 's/android:name="\.MainActivity"/android:name="com.example.mobile.MainActivity"/' android/app/src/main/AndroidManifest.xml
flutter pub get >"$RUNNER_TEMP/integration-pub"
dart analyze --no-fatal-warnings integration_test/syntech_test.dart
cat >test_driver/publication.dart <<'DART'
import 'package:integration_test/integration_test_driver.dart';
Future<void> main() => integrationDriver();
DART
enabled=false
if [[ "$mode" == one ]]; then enabled=true; fi
flutter drive -d emulator-5554 --no-dds --no-pub --driver=test_driver/publication.dart \
  --dart-define=API_BASE_URL=https://jackeline-cibarious-supergallantly.ngrok-free.dev/api \
  --dart-define=ENABLE_MEETING_CONTRACT=true --dart-define=ENABLE_MEETING_JIRA_EXECUTION="$enabled" \
  --dart-define=SYNTECH_ONE_ISSUE="$enabled" --target=integration_test/syntech_test.dart
