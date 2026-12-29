#!/usr/bin/env bash
# Use exactly the same mobile application locally and on GitHub-hosted runners.
set -euo pipefail
cd "$(dirname "$0")/../.."
target=${1:-test}
case "$target" in
  test|android) ;;
  ios) [[ "$(uname -s)" == Darwin ]] || { echo "iOS needs macOS and Xcode." >&2; exit 2; } ;;
  *) echo "Usage: $0 [test|android|ios]" >&2; exit 2 ;;
esac
python3 -B -m unittest discover -s tools/mobile_probe -p 'test_*.py'
flutter --version
if [[ -f pubspec.lock ]]; then
  flutter pub get --enforce-lockfile
else
  flutter pub get
fi
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub
case "$target" in
  android)
    flutter build apk --debug --no-pub
    apk=build/app/outputs/flutter-apk/app-debug.apk
    test -s "$apk"
    sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
    if [[ -z "$sdk" ]]; then
      sdk="$(sed -n 's/^sdk.dir=//p' android/local.properties)"
    fi
    "$sdk/build-tools/36.0.0/apksigner" verify "$apk"
    "$sdk/build-tools/36.0.0/aapt" dump badging "$apk" | grep -F "package: name='app.elbertdusk.mosaic'" >/dev/null
    ;;
  ios)
    flutter build ios --debug --no-codesign --no-pub
    test "$(plutil -extract CFBundleIdentifier raw build/ios/iphoneos/Runner.app/Info.plist)" = app.elbertdusk.mosaic
    ;;
esac
