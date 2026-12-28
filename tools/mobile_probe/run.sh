#!/usr/bin/env bash
# Materialize native build files outside the checkout. Never overwrite a draft.
set -euo pipefail
umask 077
source_dir="$(cd "$(dirname "$0")" && pwd)"
target=${1:-test}
case "$target" in
  test|android) ;;
  ios) [[ "$(uname -s)" == Darwin ]] || { echo "iOS needs macOS and Xcode." >&2; exit 2; } ;;
  *) echo "Usage: $0 [test|android|ios]" >&2; exit 2 ;;
esac

python3 -m unittest discover -s "$source_dir" -p 'test_*.py'
# Bootstrap separately so first-run messages cannot contaminate JSON.
flutter --version
sdk_info="$(flutter --version --machine)"
python3 -c '
import json, sys
sdk = json.load(sys.stdin)
if sdk["frameworkRevision"] != "fd84ba6db81a704a5cc59ea539c3ecc244c930b3":
    sys.exit("Use the official Flutter 3.50.4 release.")
' <<<"$sdk_info"
work="$(mktemp -d "${TMPDIR:-/tmp}/mosaic-probe.XXXXXXXX")"
echo "Build directory: $work"
flutter create --empty --no-pub --org app.elbertdusk --project-name mosaic \
  --platforms=android,ios "$work"
cd "$work"
cp "$source_dir/pubspec.yaml" .
cp -R "$source_dir/lib" "$source_dir/test" .
python3 - <<'PY'
from pathlib import Path
wrapper = Path("android/gradle/wrapper/gradle-wrapper.properties")
url = "services.gradle.org/distributions/gradle-9.5.0-all.zip"
text = wrapper.read_text()
if text.count(url) != 1:
    raise SystemExit("Review the Flutter Gradle template before updating the checksum.")
wrapper.write_text(text.replace("9.5.0-all.zip", "9.5.0-bin.zip").rstrip()
                   + "\ndistributionSha256Sum=553c78f50dafcd54d65b9a444649057857469edf836431389695608536d6b746\n")
PY
if [[ -f "$source_dir/pubspec.lock" ]]; then
  cp "$source_dir/pubspec.lock" .
  flutter pub get --enforce-lockfile
else
  flutter pub get
fi
flutter analyze --no-pub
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
    ;;
  ios) flutter build ios --debug --no-codesign --no-pub ;;
esac
