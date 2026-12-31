#!/usr/bin/env bash
# Run from a disposable mobile checkout with a single explicitly selected device.
set -euo pipefail
serial=${1:?Android serial}
settings=${2:?Transient test account file}
base=${3:?Lab source folder}
[[ -f "$settings" && -f "$base/realtime_test.dart" && -f pubspec.yaml ]]
[[ "$(adb -s "$serial" get-state)" == device ]]
[[ ! -e android/app/src/main/res/xml/meeting_lab.xml ]]
adb -s "$serial" reverse --no-rebind tcp:18993 tcp:18993
trap 'adb -s "$serial" reverse --remove tcp:18993 >/dev/null || true' EXIT
mkdir -p integration_test test_driver android/app/src/main/res/xml
cp "$base/realtime_test.dart" integration_test/
sed -i 's/applicationId = "com.example.mobile"/applicationId = "com.example.mobile.meetinglab"/' android/app/build.gradle.kts
grep -q 'applicationId = "com.example.mobile.meetinglab"' android/app/build.gradle.kts
sed -i 's/android:name="\.MainActivity"/android:name="com.example.mobile.MainActivity"/;s|<application$|<application android:networkSecurityConfig="@xml/meeting_lab"|' android/app/src/main/AndroidManifest.xml
cat >android/app/src/main/res/xml/meeting_lab.xml <<'XML'
<network-security-config>
  <base-config cleartextTrafficPermitted="false" />
  <domain-config cleartextTrafficPermitted="true"><domain>127.0.0.1</domain></domain-config>
</network-security-config>
XML
cat >test_driver/meeting_realtime.dart <<'DART'
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
DART
if [[ "${LAB_MOBILE_FLOW:-0}" == 1 ]]; then
  [[ "$serial" == emulator-5554 && "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted ]]
  cp "$base/flow_test.dart" integration_test/
  lab="$RUNNER_TEMP/meeting"
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$lab/rtc.key" -out "$lab/rtc.crt" -subj '/CN=127.0.0.1' -addext 'subjectAltName=IP:127.0.0.1' -days 1 >/dev/null 2>&1
  python3 "$base/rtc_tls.py" "$lab/rtc.crt" "$lab/rtc.key" >"$lab/tls.log" 2>&1 &
  tls=$!
  adb -s "$serial" reverse --no-rebind tcp:7880 tcp:17880
  adb -s "$serial" reverse --no-rebind tcp:7881 tcp:7881
  trap 'kill "$tls" || true; for port in 7880 7881 18993; do adb -s "$serial" reverse --remove tcp:$port >/dev/null || true; done' EXIT
  curl -fsS --retry 6 --retry-connrefused --cacert "$lab/rtc.crt" https://127.0.0.1:17880/ >/dev/null
  "$RUNNER_TEMP/flutter/bin/dart" analyze --no-fatal-warnings integration_test/flow_test.dart
  drive_mobile_flow() {
    flutter drive -d "$serial" --no-dds --no-pub --driver=test_driver/meeting_realtime.dart \
      --dart-define=API_BASE_URL=http://127.0.0.1:18993/api --dart-define-from-file="$settings" \
      --dart-define=ENABLE_MEETING_CONTRACT=true --dart-define=ENABLE_MEETING_JIRA_EXECUTION="${jira_enabled}" \
      --dart-define=OBSERVE_LONG="${observe_long}" \
      --dart-define="LAB_CERT=$(base64 -w0 "$lab/rtc.crt")" --target=integration_test/flow_test.dart
  }
  # Keep raw Android and SDK traces on the disposable runner only.
  observe_long=false
  jira_enabled=true
  if [[ "${LAB_LONG:-0}" == 1 ]]; then observe_long=true; jira_enabled=false; fi
  result=0
  drive_mobile_flow >"$lab/flow.log" 2>&1 || result=$?
  grep -E 'LAB Android|LAB mobile|^All tests passed|\.dart:[0-9]+:[0-9]+: Error:|^FAILURE:|^Error: Gradle|^.*RenderFlex overflowed' "$lab/flow.log" | cut -c1-200 | tail -45 || true
  [[ "$result" == 0 ]]
  grep -q 'LAB mobile flow completed' "$lab/flow.log"
  exit 0
fi
flutter drive -d "$serial" --no-dds --no-pub --driver=test_driver/meeting_realtime.dart \
  --dart-define=API_BASE_URL=http://127.0.0.1:18993/api --dart-define-from-file="$settings" \
  --target=integration_test/realtime_test.dart
