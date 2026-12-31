#!/usr/bin/env bash
set -euo pipefail
[[ "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted ]]
base="$PWD/scripts/meeting_lab/flutter"
cd mobile
version=$(sed -n 's/^ARG FLUTTER_VERSION=//p' Dockerfile)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
git clone -q --depth 1 --branch "$version" https://github.com/flutter/flutter.git "$RUNNER_TEMP/flutter"
export PATH="$RUNNER_TEMP/flutter/bin:$PATH"
flutter config --no-analytics >/dev/null
flutter pub get --enforce-lockfile >"$RUNNER_TEMP/pub"
mkdir -p test/meeting_lab integration_test
cp "$base/panel_test.dart" test/meeting_lab/
python3 - "${1:-}" <<'PY'
from pathlib import Path
import os, base64, json, sys
payload=os.environ.get("LAB_REPLAY")
if not payload:
    assert os.environ["LAB_MODE"]=="fixture"
    items=[]
    states=[]
    for i,k in enumerate(["ask_client","missing","conflict","reminder","unverified","risk"],1):
        items.append(dict(id=str(i),kind=k,text="Clarify point "+str(i),quote=f"النقطة {i} في الـ project",done=False,lines=[i]))
        items[-1]["text"] = f"Clarify point {i}. " + "Ask for the exact condition and delivery owner. " * 3
        items[-1]["quote"] = f"التفاصيل عندي في النقطة {i} محتاجة نقاش مع الفريق. " + "Check the current agreement. " * 2
        if k in ("conflict", "reminder"):
            items[-1]["ref"] = dict(type="requirement" if k=="conflict" else "open_question",
                                    id="lab", text="Earlier condition", where="Kickoff")
        states.append(dict(meetingId="demo",transcriptSequence=i,analyzedSequence=i,isBusy=False,suggestions=items.copy()))
    payload=base64.b64encode(json.dumps(states).encode()).decode()
data=json.loads(base64.b64decode(payload, validate=True))
assert isinstance(data,list) and data
if sys.argv[1] == "live":
    trial = Path(os.environ["RUNNER_TEMP"]) / "meeting" / "trial"
    trial.mkdir(mode=0o700)
    for i, state in enumerate(data[1::2]):
        (trial / f"frame-{i}").write_text(json.dumps(state))

Path("test/meeting_lab/lab_data.dart").write_text("const payload = '"+payload+"';\n")
PY
if [[ "${1:-}" == live ]]; then
  trial="$RUNNER_TEMP/meeting/trial"
  timeout 150 flutter test --no-pub -r expanded --dart-define="LAB_FRAMES=$trial" test/meeting_lab/panel_test.dart
  [[ "$(cat "$trial/ack-2")" == 6 ]]
  frames="$RUNNER_TEMP/meeting/ui"
  mkdir -m 700 "$frames"
  flutter test --no-pub -r expanded --dart-define="LAB_FRAMES=$frames" test/meeting_lab/panel_test.dart >"$frames/widget.log" 2>&1 &
  pid=$!
  for attempt in {1..125}; do
    if [[ -s "$frames/ready" ]]; then echo "LAB Flutter listening"; exit 0; fi
    if ! kill -0 "$pid"; then break; fi
    sleep 1
  done
  grep -E 'Error:|Exception:|error:|failed' "$frames/widget.log" | head -10
  exit 1
fi
echo "LAB Flutter widget"
flutter test --no-pub -r expanded test/meeting_lab/panel_test.dart
if [[ "${1:-}" != android && "${1:-}" != realtime ]]; then exit 0; fi
source "$base/android.sh"
cp test/meeting_lab/{panel_test.dart,lab_data.dart} integration_test/
sed -i "1i import 'package:integration_test/integration_test.dart';" integration_test/panel_test.dart
sed -i 's@// BINDING@IntegrationTestWidgetsFlutterBinding.ensureInitialized();@' integration_test/panel_test.dart
flutter pub get >"$RUNNER_TEMP/integration-pub"
if [[ "${1:-}" == realtime ]]; then
  bash "$base/drive_realtime.sh" emulator-5554 "$RUNNER_TEMP/meeting/device.json" "$base"
  exit 0
fi
# The integration driver reports the binding's actual test result. This avoids
# the flutter test golden-image proxy, which requires a separate DDS process
# even when the integration suite has no image comparisons.
mkdir -p test_driver
cat >test_driver/meeting_panel.dart <<'DART'
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
DART
flutter drive -d emulator-5554 --no-dds --no-pub \
  --driver=test_driver/meeting_panel.dart --target=integration_test/panel_test.dart
