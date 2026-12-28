# Mobile environment verification

The setup branch has no application checkout or local draft. The isolated
[build probe](../tools/mobile_probe/run.sh) generates a disposable Android and
iOS project from the pinned Flutter release and replaces its entry point before
dependency resolution. It calls no user services and renders no screens. Keep
the draft and design assets separate. Use this target for debug builds only.

## Evidence from the Linux workspace

| Check | Result |
| --- | --- |
| Flutter source | Official [3.50.4](https://github.com/flutter/flutter/tree/3.50.4) at `fd84ba6db81a704a5cc59ea539c3ecc244c930b3` checked out. Flutter bootstrap failed at the Dart SDK download with HTTP 403 from the managed proxy for `storage.googleapis.com`. Dart 3.14.4 remains unverified. |
| Java and Gradle | The base image included a JRE. Temurin JDK 21.0.13+9 and Gradle 9.5.0 were downloaded and checked against the publishers' SHA-256 files. The Flutter Gradle plugin compiled with Kotlin DSL plugin 6.5.7. Compiler warnings originated in Flutter tooling. A separate project with the rendered Flutter settings template and an empty app module resolved AGP 9.3.1 and Kotlin 2.4.20 and completed Gradle help. This tests plugin resolution only. |
| Android | SDK and command-line tools absent. A local debug key was generated outside Git with restricted permissions. Both certificate fingerprints were derived. APK signing and Firebase registration remain unverified. |
| Native downloads | The published `livekit_client` 2.16.0 declares `livekit_ffi` ^0.19.0. The 0.19.0 package and its Android arm64, iOS arm64 and Linux x64 release archives passed HTTPS and SHA-256 checks with the managed system CA. No LiveKit credential was used. The Dart hook still needs a real build. |
| Firebase | Neither native configuration file was present. Four synthetic Python tests passed for identity validation, including missing files, malformed input and mismatches. No live app, delivery or plan check. |
| CI | Workflow syntax validated with actionlint 1.7.12 and script syntax with Bash. No hosted run verified. |
| Outstanding | Dependency lock, analyze, Flutter tests, Android debug build, iOS build, real Google sign-in, LiveKit audio and push delivery. |

The two Gradle checks can be repeated on this machine independently of the
Flutter engine download.

```sh
source /workspace/scratch/mobile/env.sh
gradle --no-daemon -p "$FLUTTER_ROOT/packages/flutter_tools/gradle" compileKotlin
gradle --no-daemon -p /workspace/scratch/mobile/native-settings help
```

## Repeat the build

1. Install [Flutter](https://docs.flutter.dev/install) 3.50.4, Python 3 and
   JDK 21. Use the release tag and verify the commit above. Allow the official
   Flutter engine host `storage.googleapis.com`, Pub, Google Maven, Maven
   Central, Gradle Plugin Portal, Gradle distributions and GitHub release assets
   over HTTPS. Keep proxy and certificate checks enabled.
2. In this Cloud workspace the installed tools can be selected with
   `source /workspace/scratch/mobile/env.sh`. This script and its private
   Gradle settings are local to the running machine. They use the configured
   proxy and a copy of the JDK trust store with the environment-managed proxy
   CA. On other machines use the locally trusted CA and proxy settings.
   Do not copy that CA into a release or suppress certificate errors. If a
   native download fails, check the exact target archive and checksum in
   [LiveKit releases](https://github.com/livekit/rust-sdks/releases/tag/livekit-ffi/v0.19.0)
   through the same trusted network as the Dart process.
3. For Android use [Android Studio SDK Manager](https://developer.android.com/tools/sdkmanager).
   Review the [SDK terms](https://developer.android.com/studio/terms) and
   accept them only if authorized. Install command-line tools, platform tools,
   SDK Platform 36, Build Tools 36.0.0 and the template NDK 28.2.13676358
   when needed. Set `ANDROID_HOME` to the installed SDK. Run
   `flutter doctor -v` locally and review any outstanding licenses. Keep
   machine-specific paths and signing information private.
4. Run from the repository root.

   ```sh
   tools/mobile_probe/run.sh test
   tools/mobile_probe/run.sh android
   ```

   The Android target also runs the tests, builds the APK and checks its
   signature with `apksigner`. The script reports a fresh build directory.
   The APK stays in its `build/app/outputs/flutter-apk/` directory. Once
   dependency resolution and native builds pass, review the generated
   `pubspec.lock` and check it into `tools/mobile_probe/`. The script then
   enforces that lock. Direct package versions are pinned in the meantime.
5. On macOS install a [compatible Xcode and iOS toolchain](https://docs.flutter.dev/platform-integration/ios/setup)
   and the package manager required by the plugins, then run
   `tools/mobile_probe/run.sh ios`. This produces an unsigned debug build.
   For device tests configure the development team, signing certificate and
   provisioning profile in Xcode. Verify platform deployment targets before
   raising minimum OS versions.

The [workflow](../.github/workflows/mobile-probe.yml) uses a Linux runner with
read-only repository permissions. It runs on relevant development branch pushes and pull requests. Manual
dispatch works once the workflow is on the default branch. It receives no
provider secrets or signing keys. Check remaining included minutes and the
spending cap first. No hosted macOS runner is required.

## Firebase and debug signing

1. In the [Firebase project settings](https://console.firebase.google.com/project/subtle-sublime-519102-r7/settings/general)
   select each existing app for `app.elbertdusk.mosaic`. Confirm the project,
   app IDs and Spark plan. Download the two configuration files into the same
   private directory outside the checkout. Do not create duplicate apps.
2. Run `python3 tools/mobile_probe/check_firebase.py /path/to/private-directory`.
   Both files must match. This checks identity fields only and prints status
   without payloads. Use the matching Android file in `android/app/` and
   add the iOS file to the Runner target through Xcode when integrating the
   real app. Keep both out of version control. Do not provide them to CI.
3. For this workspace only, the public debug certificate fingerprints are in
   `/workspace/scratch/mobile/android-user/fingerprints.txt`. Keep the
   keystore private. Verify the fingerprints against the actual signing
   certificate locally using Android Studio's debug signing report before
   registering SHA-1 and SHA-256 under the existing Android app. Register
   only a stable development signing key. Temporary CI keys will change.
   Download the updated Android configuration after registration.
4. Confirm the FCM HTTP v1 API is enabled in the same Google Cloud project.
   Follow the [Flutter FCM setup guide](https://firebase.google.com/docs/cloud-messaging/flutter/client)
   for runtime integration. On iOS enable Push Notifications and the required
   background modes in the signed target, then configure APNs in Firebase.
   Check opt-in and test one real device per platform before claiming delivery.
5. Validate Google sign-in and the Supabase callback with a development
   tester. Review [App Store Guideline 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services)
   before iOS submission.
