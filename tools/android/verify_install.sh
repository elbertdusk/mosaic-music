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
# Keep software rendering and platform accessibility queries reliable on
# headless x86 runners. Give the settings panel sufficient vertical space.
adb shell wm size 640x1440
adb shell wm density 240
adb shell settings put global animator_duration_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global window_animation_scale 0
adb shell getprop ro.product.cpu.abilist
adb install --no-streaming "$apk"
adb shell pm path "$package" | grep '^package:'
adb shell am start -W -n "$package/.MainActivity" --ez enable-software-rendering true --ez enable-impeller false
sleep 12
foreground_record() {
  adb shell dumpsys activity activities | grep -E '(mResumedActivity|topResumedActivity)' |
    grep -F "$package" | sed -n 's/.*ActivityRecord{\([^ ]*\).*/\1/p' | sort -u
}
app_pid=$(adb shell pidof "$package")
record=$(foreground_record)
test -n "$record"
adb exec-out screencap -p > "$RUNNER_TEMP/mosaic-android11.png"
# Simulate returning to the app without a Google account on this test image.
adb shell input keyevent KEYCODE_HOME
sleep 2
adb shell am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n "$package/.MainActivity"
sleep 2
test "$app_pid" = "$(adb shell pidof "$package")"
test "$record" = "$(foreground_record)"
echo 'Launcher return reused the foreground activity and process.'

# No Google account or Firebase file is used in this test. Compare the
# displayed signer to this exact APK, including when CI rotates its key.
export MOSAIC_CI_APK="$apk"
python3 - <<'PY'
import os
import re
import subprocess
import time
from xml.etree import ElementTree

def screen():
    subprocess.run(["adb","shell","uiautomator","dump","/sdcard/mosaic-screen.xml"],
                   stdout=subprocess.DEVNULL, check=True, timeout=60)
    tree = ElementTree.fromstring(subprocess.check_output(
        ["adb","exec-out","cat","/sdcard/mosaic-screen.xml"], timeout=10))
    return [(n.get("content-desc","")+" "+n.get("text",""),n.get("bounds",""))
            for n in tree.iter("node")]

for _ in range(4):
    match = next((bounds for name,bounds in screen() if "Google sign-in settings" in name),None)
    if match:
        break
    time.sleep(1)
else:
    raise SystemExit("Sign-in settings were not accessible on Welcome")
x1,y1,x2,y2 = map(int,re.findall(r"\d+",match))
subprocess.run(["adb","shell","input","tap",str((x1+x2)//2),str((y1+y2)//2)],check=True)
time.sleep(7)
with open(os.environ["RUNNER_TEMP"]+"/mosaic-settings.png","wb") as image:
    subprocess.run(["adb","exec-out","screencap","-p"],stdout=image,check=True,timeout=40)
signature = subprocess.check_output(
    [os.environ["ANDROID_HOME"]+"/build-tools/36.0.0/apksigner","verify","--print-certs",os.environ["MOSAIC_CI_APK"]],
    text=True)
digest = re.search(r"certificate SHA-1 digest: ([a-f0-9A-F]{40})",signature).group(1).upper()
for _ in range(3):
    labels = " ".join(text for text,_ in screen())
    if digest in "".join(labels.split()).replace(":","").upper() and "app.elbertdusk.mosaic" in labels:
        print("Android settings show the installed package and correct signing SHA-1.")
        break
    time.sleep(1)
else:
    raise SystemExit("Could not verify installed SHA-1 on the settings page")
PY
