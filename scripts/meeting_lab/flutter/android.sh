#!/usr/bin/env bash
# Source from the mobile working directory on an ephemeral runner.
[[ "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted ]]
echo "LAB Android setup"
sudo apt-get update -qq
sudo apt-get install -y -qq libpulse0 libgl1 libnss3 libxkbcommon-x11-0 libxcb-cursor0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1 libxcb-randr0 libxcb-render-util0 libxcb-shape0 libxcomposite1 libxdamage1 libxtst6 libxrandr2 >"$RUNNER_TEMP/android-deps"
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
test -e /dev/kvm
sudo setfacl -m "u:$(id -un):rw" /dev/kvm
image='system-images;android-35;google_apis;x86_64'
sdkmanager --install "$image" "emulator" >/dev/null
# Use one explicit home for the command-line tools and the emulator. Hosted
# runners may set ANDROID_USER_HOME outside $HOME/.android.
export ANDROID_USER_HOME="$RUNNER_TEMP/lab-android"
export ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
mkdir -p "$ANDROID_AVD_HOME"
echo no | avdmanager create avd -f -n syntrace -k "$image" -d pixel_5 -p "$ANDROID_AVD_HOME/syntrace.avd"
config="$ANDROID_AVD_HOME/syntrace.avd/config.ini"
sed -i 's/^disk.dataPartition.size.*/disk.dataPartition.size=2048M/' "$config"
emulator -list-avds
df -h "$HOME"
emulator -accel-check || true
adb start-server
emulator -avd syntrace -port 5554 -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader -partition-size 2048 -memory 2048 -cores 2 >"$RUNNER_TEMP/emulator" 2>&1 &
trap 'adb -s emulator-5554 emu kill >/dev/null || true' EXIT
pid=$!
for i in {1..90}; do
  if ! kill -0 "$pid"; then tail -50 "$RUNNER_TEMP/emulator"; exit 1; fi
  if adb -s emulator-5554 get-state 2>/dev/null | grep -q '^device$'; then break; fi
  sleep 2
done
adb devices
tail -12 "$RUNNER_TEMP/emulator"
timeout 210 bash -c 'until [[ "$(adb -s emulator-5554 shell getprop sys.boot_completed | tr -d "\r")" = 1 ]]; do sleep 2; done'
adb -s emulator-5554 shell svc power stayon true
adb -s emulator-5554 shell input keyevent KEYCODE_WAKEUP
adb -s emulator-5554 shell input keyevent 82
echo "LAB Android Flutter integration"
sed -i '/^dev_dependencies:/a\  integration_test:\n    sdk: flutter' pubspec.yaml
# No Firebase project, notifications or external sign-in for this local test app.
sed -i '/id("com.google.gms.google-services")/d' android/app/build.gradle.kts android/settings.gradle.kts
