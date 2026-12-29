#!/usr/bin/env bash
# Boot a disposable emulator and test the same signed APK delivered to the tester.
set -euo pipefail
apk="${1:?Expected an APK path}"
sdk="${ANDROID_HOME:?Android SDK required}"
export PATH="$sdk/platform-tools:$sdk/emulator:$sdk/cmdline-tools/latest/bin:$PATH"
image="system-images;android-30;google_apis;x86_64"
name=mosaicApi30
package=app.elbertdusk.mosaic
test -s "$apk"
"$sdk/build-tools/36.0.0/apksigner" verify --min-sdk-version 30 --max-sdk-version 30 "$apk"
"$sdk/build-tools/36.0.0/aapt" dump badging "$apk" | grep -E "^(package:|sdkVersion:|targetSdkVersion:|native-code:)"
if [[ "${GITHUB_ACTIONS:-}" != true || "${MOSAIC_RUNNER:-}" != github-hosted ]]; then
  echo 'Run only on a fresh hosted runner.' >&2
  exit 2
fi
if [[ ! -w /dev/kvm ]]; then
  sudo chown "$(id -u)" /dev/kvm
fi
sdkmanager --install 'emulator' 'platform-tools' "$image" >/dev/null
# Use the same explicit location for both command line tools and emulator.
export ANDROID_USER_HOME="$RUNNER_TEMP/mosaic-android"
export ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
mkdir -p "$ANDROID_AVD_HOME"
echo no | avdmanager create avd --name "$name" --package "$image" --device pixel_2
test -s "$ANDROID_AVD_HOME/$name.ini"
emulator -list-avds | grep -Fx "$name"
export ANDROID_SERIAL=emulator-5554
adb start-server
emulator -avd "$name" -port 5554 -no-snapshot -no-window -no-audio -no-boot-anim \
  -gpu swiftshader -memory 2048 -cores 2 >"$RUNNER_TEMP/emulator.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for _ in {1..120}; do
  kill -0 "$pid" 2>/dev/null || {
    echo "Emulator startup failed"
    grep -iE 'error|fail|panic|fatal|missing' "$RUNNER_TEMP/emulator.log" | grep -ivE 'key|secret|auth|token' | tail -12 || true
    exit 1
  }
  if [[ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then break; fi
  sleep 2
done
test "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1
test "$(adb shell getprop ro.build.version.sdk | tr -d '\r')" = 30
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
adb shell getprop ro.product.cpu.abilist
adb install --no-streaming "$apk"
adb shell pm path "$package" | grep '^package:'
adb shell am start -W -n "$package/.MainActivity"
sleep 12
foreground_record() {
  adb shell dumpsys activity activities | grep -E '(mResumedActivity|topResumedActivity)' |
    grep -F "$package" | sed -n 's/.*ActivityRecord{\([^ ]*\).*/\1/p' | sort -u
}
app_pid=$(adb shell pidof "$package")
record=$(foreground_record)
test -n "$record"
adb exec-out screencap -p > "$RUNNER_TEMP/mosaic-android11.png"
# No credentials or real OAuth response. Simulate cancellation while backgrounded.
adb shell input keyevent KEYCODE_HOME
sleep 2
adb shell am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE \
  -d 'app.elbertdusk.mosaic://auth/callback?error=access_denied' -p "$package"
sleep 2
test "$app_pid" = "$(adb shell pidof "$package")"
test "$record" = "$(foreground_record)"
echo 'OAuth return reused the foreground activity and process.'
