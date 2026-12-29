# Mobile development and verification

The Flutter application starts at [lib/main.dart](../lib/main.dart). Its
Android application ID, iOS bundle identifier and OAuth URL scheme are
`app.elbertdusk.mosaic`. A debug build without provider configuration can
render the welcome flow. Signing in requires the existing Supabase project.
Keep the development signing key, Firebase files and local configuration
outside Git and public artifacts.

## Build the application

1. Install [Flutter 3.50.4](https://github.com/flutter/flutter/tree/3.50.4)
   at `fd84ba6db81a704a5cc59ea539c3ecc244c930b3` with Dart 3.14.4,
   Python 3 and JDK 21. Check `flutter doctor -v`. Allow access to official
   Flutter engine storage, Pub, Google Maven, Maven Central, Gradle, GitHub
   release assets and Apple package sources over verified HTTPS.
2. For Android, install the [SDK tools](https://developer.android.com/tools/sdkmanager),
   platforms 36 and 37, Build Tools 36.0.0 and NDK 28.2.13676358. Point
   `ANDROID_HOME` at the SDK and review any outstanding license requirements.
   The app compiles against API 37 for `permission_handler_android`.
   Flutter still targets API 36 and supports API 24 and later. The
   wrapper pins Gradle 9.5.0 and its SHA-256 digest. The settings file pins
   Android Gradle Plugin 9.3.1 and Kotlin 2.4.20.
3. Run the relevant target from the repository root.

   ```sh
   tools/mobile_probe/run.sh test
   tools/mobile_probe/run.sh android
   ```

   Each target runs Python configuration tests, resolves the root
   `pubspec.yaml`, enforces `pubspec.lock` when present, runs Flutter
   analysis and executes the Flutter tests. Android also builds
   `build/app/outputs/flutter-apk/app-debug.apk`, verifies the signature
   with `apksigner` and checks its package name with `aapt`. Review and
   commit the generated root lockfile after a successful resolution.
4. For iOS use [macOS with Xcode](https://docs.flutter.dev/platform-integration/ios/setup),
   a current Swift toolchain, Swift Package Manager and CocoaPods for
   plugins that require it. The minimum iOS target is 15.0. Run
   `tools/mobile_probe/run.sh ios` for an unsigned debug build and a bundle
   ID check. Open `ios/Runner.xcworkspace` and configure the development
   team, provisioning profile and signing certificate for device tests.
   The standard debug target requests no APNs entitlement.

The [Android](../.github/workflows/mobile-probe.yml) and
[iOS](../.github/workflows/ios-probe.yml) workflows build the application
from the checkout on relevant pushes to `setup/mosaic-flutter` and pull
requests. Both use read-only repository access. macOS is restricted to a
public repository. The Android artifact is a debug APK without embedded project keys.
Artifacts expire after one day. On setup pushes marked `[apk-parts]`, the job
also uploads bounded pieces of a gzip stream and the original APK SHA-256.
To reconstruct it, place the unmodified `mosaic-partNN.zip` archives from a
single run in an empty directory. Run
`python3 tools/assemble_apk.py /path/to/parts /path/to/mosaic.apk`.
This verifies ordering, SHA-256 agreement and the integrity of the APK archive.
It does not authenticate the publisher. Verify the signature with `apksigner`
from the Android SDK and compare against a trusted certificate before use.
Most users should download the single full APK archive. Neither job receives provider keys. Review
actual CI results by commit before distributing any binary. The historical
isolated probe in `tools/mobile_probe/lib` is no longer the build target.

## Connect Google authentication

1. In the existing Google Cloud project `subtle-sublime-519102-r7`, verify the
   OAuth web client, consent screen and development test users. Its authorized
   redirect URI is `https://axtmeyundmvaunyfxkjt.supabase.co/auth/v1/callback`.
   Keep the OAuth secret in the Supabase provider configuration.
2. In Supabase Auth, verify the [Google provider](https://supabase.com/docs/guides/auth/social-login/auth-google)
   and add exactly `app.elbertdusk.mosaic://auth/callback` to the
   [redirect allowlist](https://supabase.com/docs/guides/auth/redirect-urls).
   The app opens the system browser, accepts one PKCE result on that path
   and stores the verifier and session in platform secure storage.
3. For an unconfigured debug APK, tap **Continue with Google**. Copy the
   publishable key from the existing Supabase project's API Keys page into
   the masked setup field on the device. The app validates the fixed
   development origin without redirects, requires Google as the only enabled
   external provider, then stores the key in secure storage. No key is
   embedded in the CI build. If the key is rotated, clear the debug app's
   secure configuration or use a fresh local build with Dart defines.
   For build-time configuration, create the ignored file `config/dev.json` with string properties
   `SUPABASE_URL` set to `https://axtmeyundmvaunyfxkjt.supabase.co` and
   `SUPABASE_PUBLISHABLE_KEY` set to the project's publishable key.
   Dart defines are recoverable from the binary. Never supply a service
   role, secret API key, password, private signing key or provider credential.
   Release mode rejects this development project.
4. For the local configuration path run
   `flutter run --dart-define-from-file=config/dev.json`. Test a
   successful login, cancellation, cold start on the callback, session
   restoration, onboarding resume and logout on both platforms. Verify
   access with two different test accounts. Review
   [App Store Guideline 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services)
   before publishing Google-only sign-in on iOS.

### Troubleshoot a return to localhost

If the browser ends at `localhost:3000` after account selection, close
that tab. Never forward, copy into a report, replay or log an authorization
code, callback URL with parameters, verifier or session. The expected
redirects are different at each step.

| Handoff | Configuration | Expected destination |
| --- | --- | --- |
| Google to Supabase | OAuth web client in Google Cloud | `https://axtmeyundmvaunyfxkjt.supabase.co/auth/v1/callback` |
| Supabase to Mosaic | [mosaic-dev URL Configuration](https://supabase.com/dashboard/project/axtmeyundmvaunyfxkjt/auth/url-configuration) → Redirect URLs → Add URL | `app.elbertdusk.mosaic://auth/callback` |

Save the exact mobile entry, with no extra slash, query or wildcard. Keep
other authorized entries. Do not replace the Google redirect with the app
scheme or change the project-wide Site URL for this fix. Supabase may fall
back to Site URL when the requested redirect is not allowed. The local
`additional_redirect_urls` entry documents the expected path for local Auth.
Pulling the repository and installing an APK do not update hosted Auth.

Start a **fresh** flow from Mosaic on the same phone. Accept the system
prompt to open Mosaic if offered. The expected next screen is the first
unfinished onboarding step or Home. The server should see the provider
callback followed by a successful PKCE code exchange. An authorization
redirect alone is insufficient evidence. Check only counts and status codes.
If the phone still returns to Welcome, report the build, Android version,
approximate time and visible screen. Omit query strings and personal data.

### Startup and browser return in 0.1.1

The first rendered layout starts the opening. Per-frame progress is bounded
so a single long frame cannot skip particle formation. Reduce Motion keeps
the static sky. Pausing completes the opening and resuming leaves it complete.
Android routes the callback to a single task. A short-lived launch timestamp
in secure storage skips the intro after process recreation. It grants no
access. The SDK validates the PKCE response and owns the session. If no
session arrives within ten seconds in the foreground, the UI offers manual
retry. A late valid session still wins. There is no automatic sign-in loop.

The Android job can run an API 30 smoke test on a public setup-branch push
with `[android-compat]`. It installs the unconfigured debug build, backgrounds
it and sends a simulated cancellation through the native callback intent.
This verifies activity reuse separately from the real OAuth and process
recreation checks on a device. CI debug keys can change between builds.
For in-place updates, retain the same private development signing identity.
Do not remove an installation with unsaved onboarding progress to test a new
APK. Use another test device when certificates differ.

## Optional development push notifications

1. Open the existing [Firebase project](https://console.firebase.google.com/project/subtle-sublime-519102-r7/settings/general).
   Confirm the Spark plan and FCM HTTP v1 API status. Select the existing
   Android and iOS apps with the identifier above. Do not register duplicates.
2. Use Android Studio's Gradle signing report to verify the SHA-1 and
   SHA-256 fingerprints of the actual stable debug certificate. Register
   those under the Android app. Avoid ephemeral CI keys. In this workspace
   the local development certificate fingerprints were prepared in
   `/workspace/scratch/mobile/android-user/fingerprints.txt`. Keep the
   keystore private and verify the build uses it before registration.
3. Download both updated native files into a private directory and run
   `python3 tools/mobile_probe/check_firebase.py /path/to/private-directory`.
   It checks the project and application identities without printing values.
   Copy `google-services.json` to `android/app/src/debug/` and
   `GoogleService-Info.plist` to `ios/Runner/`. Both are ignored. Android
   applies Google Services when the debug file exists. The Xcode build phase
   verifies and copies the plist for Debug only. Avoid adding the file to
   the Runner resources by hand. Clean stale build products when removing it.
4. For a push-enabled iOS device build, verify the Push Notifications
   capability and background remote notifications. Use a provisioning profile
   with a development APNs entitlement. Set the single line
   `MOSAIC_ENTITLEMENTS = Runner/DevelopmentPush.entitlements` inside the
   ignored file `ios/Flutter/LocalPush.xcconfig`. Configure the APNs key
   in Firebase. Follow the [FCM client guide](https://firebase.google.com/docs/cloud-messaging/flutter/client).
   Keep the server sender identity and all APNs keys outside the app.
5. Run `flutter run --dart-define-from-file=config/dev.json --dart-define=ENABLE_FIREBASE=true`.
   In Profile, open Notifications and opt in. The app requests permission,
   checks APNs availability on iOS and binds the device token to the active
   session via `register_push_device`. Notification data comes from
   authenticated queries. A foreground push triggers a refresh. Test
   opt-in, denial, rotation, logout, opt-out and delivery on a real device
   per platform. Missing Firebase configuration leaves push unavailable.

The sender targets FCM HTTP v1 `message.token`. FlutterFire 17.2.0 marks
registration token APIs as deprecated. Its replacement `register()` API
requires explicit native opt-in and returns a Firebase Installation ID.
Validate sender support, migrate existing device bindings and switch both
native clients together before enabling registration by installation ID.

## Workspace evidence and limits

The Linux workspace had no Android SDK or Xcode. The official Flutter
source revision was available. The managed proxy returned HTTP 403 for
the engine-hosted Dart SDK at `storage.googleapis.com`, preventing local
Flutter analysis and builds. Hosted evidence belongs to the exact commit
under test. A prior Android probe built the isolated target only. The
earlier iOS probe used Xcode 16.4 and encountered a Swift tools version
mismatch. The application workflow uses macOS 26. The first application Android
build required raising the compile SDK for the native permission plugin.
The corrected Android and unsigned iOS targets both compiled on GitHub
Actions. See the readiness report for the tested revisions.

Temurin 21.0.13+9 and Gradle 9.5.0 matched publisher SHA-256 files.
The Flutter Gradle plugin compiled with Kotlin DSL 6.5.7. A settings
fixture resolved AGP 9.3.1 and Kotlin 2.4.20. For this workspace only,
`source /workspace/scratch/mobile/env.sh` selects the local JDK and
Gradle settings. Its trust store includes the managed environment CA.
Do not ship this CA or disable certificate checks.

The published LiveKit Flutter client 2.16.0 depends on `livekit_ffi`
^0.19.0. The 0.19.0 package and [native archives](https://github.com/livekit/rust-sdks/releases/tag/livekit-ffi/v0.19.0)
for Android arm64, iOS arm64 and Linux x64 passed HTTPS and SHA-256 checks.
This checks downloads only. No LiveKit credential was used. Verify rotation
of the previously exposed LiveKit secret before enabling voice.

Neither Firebase file was present in the checkout. The local Python suite
uses synthetic fixtures. Live Google login, APNs, FCM delivery, device
signing and production provisioning require separate verification.
