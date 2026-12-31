# Mobile development and verification

The Flutter application starts at [lib/main.dart](../lib/main.dart). Its
Android application ID and iOS bundle identifier are both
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

Mosaic 0.2.x opens the system Google account picker from the sign-in button.
On Android the official Google driver uses Credential Manager. On iOS the
Google SDK may request Apple system authentication or consent. Mosaic has
no browser OAuth launch, localhost redirect or Supabase URL session handler.
The Google SDK on iOS needs its own reversed client scheme.

### Register the client once per signing identity

1. Open [Clients](https://console.cloud.google.com/auth/clients?project=subtle-sublime-519102-r7)
   in the existing Google project. Confirm the consent screen, audience,
   test accounts and Web application client. Keep all client secrets on the
   provider side. Reuse the Web client ID already configured in the Supabase
   [Google provider](https://supabase.com/dashboard/project/axtmeyundmvaunyfxkjt/auth/providers).
   Check the accepted audiences for each platform. Put the web client first
   when listing multiple client IDs. Keep nonce verification enabled.
2. Under Android clients, match package `app.elbertdusk.mosaic` **and** the
   SHA-1 of the installed APK. If absent, create one Android client with
   that exact pair in the same project. Keep existing clients. Confirm the
   certificate with `apksigner verify --print-certs /path/to/Mosaic.apk`.
   The development download and a fresh CI build use different certificates.
   The fingerprint file provided with a build applies only to its signer.
   No Firebase file is required for Google login with an explicit Web ID.
3. For iOS, check the iOS client with the same bundle identifier in that
   project. Add its ID to the private build settings below and confirm the
   accepted audiences in Supabase. A generic unsigned build tests compilation
   only. Verify sign-in on a provisioned iPhone.

### Preconfigured Android build 0.4.1

Install the configured ARM package over 0.4.0 using Android's normal
package installer. Keep the existing installation and its data. Build 7
requires the same package name and signer as build 6. The installed 0.4.0
binary contains no release checker and cannot announce this upgrade.

#### Future internal Android updates

Starting in build 7, a signed-in Home session checks
[the Android release feed](../releases/android.json) on startup and on
eligible foreground returns, at most once every six hours per process.
The request is HTTPS-only, carries no Mosaic token, rejects redirects and
limits the response to 1 KiB. Network failure leaves Home usable.

- Increment both the build in pubspec.yaml and internalBuild in
  lib/core/app_prompts.dart for a new binary. Keep the same signing key.
- Build and verify the configured APK first. Never publish a private
  Drive URL or file ID to this public repository. The initial feed uses a
  null driveFileId intentionally. A null or invalid ID disables announcements.
- Only for an approved distribution, publish the higher integer build,
  matching package, dotted version and distribution-approved Drive file ID.
  The checker constructs the Drive URL from that ID. It accepts no arbitrary
  download URLs. Recipients still need permission to read the Drive file.
- Verify the dialog on the prior supported build. Deferring suppresses
  the same release during the current process. Open Drive hands off the
  download to Drive. Android requires a user-confirmed installation.
  There is no silent install, install permission or iOS sideload path.

#### Private client configuration

The private build includes a separate minimal Firebase options asset.
Android initializes Firebase even if an FCM notification launches the process
before Flutter. Enabling push is an explicit per-account action.

The privately signed ARM build loads two public identifiers from a bundled
asset before initializing Supabase. It ignores values saved by earlier debug
screens. Every user taps **Continue with Google** and chooses their own
account. If an Android error occurs, **Google sign-in settings** shows
the package, signing certificate fingerprint and Play services status.
The settings screen cannot change OAuth configuration on this build.

The [Google audience](https://console.cloud.google.com/auth/audience?project=subtle-sublime-519102-r7)
must allow external users for public access. Check the publishing status,
verification requirements and requested scopes against the
[Google production policy](https://developers.google.com/identity/protocols/oauth2/production-readiness/policy-compliance).
Confirm the Web app client, Android package and signing identity, Google
provider, signup settings and any signup restrictions on the target Supabase
project. Retest with an account outside the test group before distribution.
Use a separate production project and release signer for store releases.

#### Rebuild the private development download

1. Run the Android workflow on this branch using the `[arm-build]` marker
   in a mobile commit. It creates an optimized ARM template without client
   settings. The template cannot sign in. Verify the run and its source.
2. Download its numbered ARM archives to one private directory, renaming
   each `mosaic-arm-partNN.zip` to `mosaic-partNN.zip`. Use Python 3.11+
   to run `python3 tools/assemble_apk.py PRIVATE_PARTS TEMPLATE.apk`.
   Keep the printed SHA-256 and verify the template with Android
   `apksigner verify`.
3. Outside Git, create a private JSON file containing only
   `GOOGLE_WEB_CLIENT_ID` and `SUPABASE_PUBLISHABLE_KEY`. Run
   `python3 tools/android/configure_internal.py TEMPLATE.apk PRIVATE.json UNSIGNED.apk SHA256 --firebase /private/google-services.json`
   with absolute paths outside this repository. These identifiers can be
   extracted from the distributed APK. Never include a privileged key.
4. Use Android build-tools `zipalign -P 16 -c 4 UNSIGNED.apk` to check
   alignment, then `apksigner sign --ks PRIVATE_KEYSTORE --out TEST.apk UNSIGNED.apk`.
   Use the authorized development signer. Supply its password through
   the secure prompt. Verify with `apksigner verify --print-certs TEST.apk`
   and compare the certificate to the installed version before updating.
   A development signature is unsuitable for a public store.

### Use the Android debug APK

1. Check the installed signing identity before replacing a test build.
   Android blocks updates signed with a different key. Preserve any local
   drafts first. Use another device if there is data to keep. Uninstalling
   an app removes its local data, including credentials and onboarding drafts.
2. Select **Continue with Google**. For an unconfigured build, enter the
   **publishable** key from [mosaic-dev API Keys](https://supabase.com/dashboard/project/axtmeyundmvaunyfxkjt/settings/api-keys)
   in the first masked field. The app verifies the fixed development host,
   rejects redirects and requires Google as the only enabled provider.
3. Enter the Google **Web application client ID** in **Connect Google**.
   Never enter a client secret, Android client ID or service key. Both
   development settings are kept in secure storage on this device. Subsequent
   sign-ins open the account picker directly. To correct the Web ID after a
   failed sign-in, use **Google sign-in settings** on Welcome.
4. Cancel once and tap again. Select the test account, finish onboarding,
   background, resume, restart and log out. Verify the next user gets a
   fresh picker and cannot see the previous profile. Test another account.
   If selection immediately cancels, check the installed SHA-1, package,
   Web client project, test-user access and Google Play services. If Supabase
   rejects the exchange, check the audience list. Report only sanitized
   status, build and device details. Never copy authorization URLs or tokens.

### If the Android picker closes after selecting an account

First check the **Type** column in Google Auth Platform. Android and Web IDs
can have the same suffix. A format check cannot distinguish them.

| Google client type | Purpose |
| --- | --- |
| Android | Register the installed package and its signing certificate in Google Cloud. Keep this entry. |
| Web application | Use its Client ID as the server client ID in Mosaic and as the Web audience in Supabase. |

On Welcome, open **Google sign-in settings**. Paste the matching Web
application ID, tap **Continue**, then **Continue with Google**. No reinstall
or new client is needed to correct a saved ID. If a third party forwarded
the APK, compare the original file's SHA-256 to the [build record](readiness.md)
before assuming the certificate matches. A different APK digest calls for a
separate signing certificate check.

The [Android plugin documentation](https://pub.dev/packages/google_sign_in_android#troubleshooting)
explains why Credential Manager can report cancellation after selection.
When the driver throws this status, Mosaic has no Google token to exchange
with Supabase. A provider rejection during token verification is a different
stage. Keep nonce verification enabled and keep user data out of reports.

### Android 0.2.1 recovery

Open **Google sign-in settings** from Welcome on a development APK. The app
asks Android for its current signing certificate and shows the installed
package, SHA-1 and Play services status. Use **Copy SHA-1** to compare the
certificate with the Android OAuth client. Check the package and fingerprint
together. The file digest verifies a download and cannot be used to register
an Android OAuth client. An enabled Play services package alone does not
prove the device is current or certified.

1. Verify the installed identity in the same Google Cloud project as the
   Web client. If the package and SHA-1 are already registered, preserve that
   registration. A recently changed configuration may take time to propagate.
2. Optionally download a fresh Android configuration from the existing
   [Firebase app](https://console.firebase.google.com/project/subtle-sublime-519102-r7/settings/general).
   Choose **Check google-services.json**. The Android system picker reads a
   local file of at most 1 MiB. Mosaic keeps no file copy, does not upload it
   and does not register it for push. Only OAuth metadata is used in this view.
   A Web ID can be offered only for the expected project and package with
   exactly one eligible Web client. An explicit tap is required to populate
   the field and saving requires confirmation. Verify the Web client against
   Supabase first. Configuration exports may omit Cloud registrations.
3. Tap **Continue**, then **Continue with Google**. On a failed attempt,
   **Use a saved Google account** requests the Android driver's alternative
   Credential Manager path. It can return a previously approved account
   without displaying a list, or show the Google bottom sheet. Use the main
   button to choose a different account explicitly. No automatic retry runs
   after closing the picker. Both paths require a fresh challenge and the
   same Supabase ID-token verification.
4. On failure, share just the diagnostic code, approximate local time and
   whether the certificate matched. Do not send IDs, provider messages or
   Firebase files.

| Code | Stage | Check |
| --- | --- | --- |
| G01 | Google closed the picker | Cancellation and some configuration errors look the same. Compare the Android and Web registrations. |
| G02 | Google client configuration | Verify project, package, installed SHA-1 and Web ID. |
| G03 | Google provider | Verify Google Play services availability and updates. |
| G04 | No eligible credential | Check for a Google account on the device. Use the explicit picker. |
| S01 | Supabase rejected the audience | Check the Web client against the accepted Google client IDs. |
| S02 | Supabase nonce verification | Start one fresh attempt. Keep nonce verification enabled. |
| S03 | Supabase verification | Check provider settings and sanitized Auth status. |

### Configure local builds for one-tap selection

Create ignored `config/dev.json` with these string settings.

| Setting | Development value |
| --- | --- |
| `SUPABASE_URL` | `https://axtmeyundmvaunyfxkjt.supabase.co` |
| `SUPABASE_PUBLISHABLE_KEY` | Development publishable key |
| `GOOGLE_WEB_CLIENT_ID` | Web application client ID on both platforms |
| `GOOGLE_IOS_CLIENT_ID` | iOS client ID on iOS |

On macOS run `python3 tools/configure_ios_signin.py` before building iOS.
It validates both IDs and writes the reversed iOS scheme to ignored
`ios/Flutter/LocalGoogle.xcconfig`. Regenerate after changing clients.
Run `flutter run --dart-define-from-file=config/dev.json` on the target.
Build settings are recoverable from binaries. Use client configuration only.
Release mode rejects this development project.

### Security and return behavior

For each explicit tap the app generates a fresh nonce and passes its SHA-256
digest to the platform driver. Supabase receives the original challenge and
Google ID token through `signInWithIdToken`. On iOS an existing access grant
is included when available. Only a verified Supabase session unlocks user
data. The app ignores URI sessions. A timestamp retained for up to ten
minutes suppresses the opening on interrupted process restoration. It grants
no access. Cancellation allows manual retry. Old localhost callbacks and
codes should be discarded. Existing server redirect lists can stay in place
for older clients.

The Android 11 smoke test installs the CI artifact, starts the activity,
captures Welcome and checks that backgrounding and reopening via the launcher
preserve the process and activity. It has no Google account. The picker
tests use a fake driver to exercise challenges, cancellation, concurrency
and token forwarding. Complete the [device plan](acceptance.md) separately.

See [Google Android configuration](https://pub.dev/packages/google_sign_in_android),
[Google iOS configuration](https://pub.dev/packages/google_sign_in_ios),
[Supabase Google sign-in](https://supabase.com/docs/guides/auth/social-login/auth-google)
and [App Store Guideline 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services)
before distribution.

## Optional development push notifications

1. Open the existing [Firebase project](https://console.firebase.google.com/project/subtle-sublime-519102-r7/settings/general).
   Confirm the Spark plan and FCM HTTP v1 API status. Select the existing
   Android and iOS apps with the identifier above. Do not register duplicates.
2. Use Android Studio's Gradle signing report to verify the SHA-1 and
   SHA-256 fingerprints of the actual stable debug certificate. Register
   those under the Android app. Avoid ephemeral CI keys. Keep the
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
   Finish onboarding or return to Home with an existing account. Choose
   **Allow** when prompted. The app requests system permission if needed,
   checks APNs availability on iOS and binds the device token to the active
   session via `register_push_device`. Notification data comes from
   authenticated queries. A foreground push triggers a refresh. Test
   opt-in, denial, rotation, logout, opt-out and delivery on a real device
   per platform. Missing Firebase configuration leaves push unavailable.

The Mosaic prompt is visible on Android 11 even when OS notifications
are already allowed. On Android 13+ or iOS, an additional system dialog may
appear. A blocked device can open settings directly from the prompt.
Choosing **Not now** or switching off notifications remembers that choice
for the account on this device. Users can enable alerts later in
**Profile → Notifications**. Users already enrolled on 0.4.0 skip the
offer. Opening an alert takes priority over the Home prompts. Test both
a clean account and an in-place update, plus network loss during enrollment
and account switching. Never treat a client prompt as proof of FCM delivery.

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

The two development Firebase exports matched their project and application
identifiers. Neither file belongs in Git. The supplied Android export included
a Web client, without an Android OAuth certificate entry. The iOS export
lacked CLIENT_ID. Check those registrations separately. APNs, FCM delivery,
device login and production provisioning require real-device verification.
