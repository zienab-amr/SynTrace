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
flutter drive -d "$serial" --no-dds --no-pub --driver=test_driver/meeting_realtime.dart \
  --dart-define=API_BASE_URL=http://127.0.0.1:18993/api --dart-define-from-file="$settings" \
  --target=integration_test/realtime_test.dart
