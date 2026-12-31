# Mosaic development readiness

Assessment date 2026-12-31 UTC. Scope covers the development backend,
Flutter application and reproducible native builds. The branch is
[`setup/mosaic-flutter`](https://github.com/elbertdusk/mosaic-music/tree/setup/mosaic-flutter).
The default branch was left at `05568c3`. No paid services were enabled.

## How to read the results

**Configured** means a setting or resource was observed. **Implemented**
means executable code exists. **Tested** names a specific passing test or
observed result. **Production-ready** would require evidence from the real
services, devices, privacy and release processes. No production release is
certified by this report.

**Development checklist · 15 of 25 gates passed (60%).** Each row has equal
weight. Only a demonstrated pass counts. A partial implementation scores
zero on its outstanding gate. This percentage measures the checks below.
Feature depth and production risk are assessed separately.

| # | Gate | Result | Evidence or remaining check |
| --- | --- | --- | --- |
| 1 | Repository and development branch | Pass | Local checkout matched the GitHub branch. Verified the two branch refs. |
| 2 | Existing project and region | Pass | `mosaic-dev`, `axtmeyundmvaunyfxkjt`, Singapore, PostgreSQL 17.12, active and healthy. |
| 3 | Migration history | Pass | All 19 hosted versions and migration names match Git. The original eight remain intact. |
| 4 | Database boundaries | Pass | Six read-only [checks](../supabase/check.sql) passed on development. 30 public and 10 private tables have RLS. Both buckets are private. |
| 5 | Room lifecycle and access | Pass | Isolated PostgreSQL tests cover permissions, temporary exit, permanent retention, capacity, reconnect generations and bans. |
| 6 | Multi-client contention | Pass | Three concurrent PostgreSQL tests cover the final seat, queue slot and speaker slot. |
| 7 | Account, chat, safety and files | Pass | SQL suites cover privacy defaults, requests, expiry, edit rights, restricted forwarding, reviewer conflicts, storage isolation and notification blocks. |
| 8 | Edge deployment parity | Pass | Five active handlers matched local deployed source files and gateway settings. |
| 9 | Edge contract and failure handling | Pass | 28 Deno tests with synthetic providers passed, including rights and rotation gates. |
| 10 | Worker scheduling and dispatch guards | Pass | Simulated extension tests cover the active one-time push trigger, private eligibility, replay protection and disabled legacy schedules. |
| 11 | Configuration and repository checks | Pass | Eight authentication, iOS client and internal packaging checks, six Firebase configuration tests, actionlint and redacted Gitleaks scans passed. |
| 12 | Native toolchain and dependency lock | Pass | Flutter 3.50.4, Dart 3.14.4 and the committed dependency lock resolved on hosted runners. Android uses Java 21. |
| 13 | Flutter static analysis and automated tests | Pass | On Android, 39 tests passed, including Android configuration checks, the Google picker contract, cancellation, cold-start particles, five destinations, draft retention and four layout sizes. Zero analyzer errors or warnings. |
| 14 | Android debug target | Pass | 0.4.1+7 built. Installed and restored the same activity and process on an API 30 emulator. Verified the development download separately after signing. |
| 15 | iOS compile target | Pass | All 39 tests passed on macOS. Xcode 26.6 built the unsigned 0.4.0 iPhoneOS application and CI checked its bundle identifier. |
| 16 | Google authentication on phones | Open | Match the APK package and SHA-1 to the Android OAuth client. Confirm Web ID, iOS client, test user and Supabase audiences. Verify system selection, session exchange, recovery, logout and resume on both platforms. |
| 17 | Hosted app with two identities | Open | Exercise actual Realtime delivery, social privacy, storage isolation and multi-activity rooms with two test users. |
| 18 | Voice in a live room | Blocked | Revoke the previously exposed LiveKit pair, verify the replacement and test join, interruption, mute, kick and immediate removal. |
| 19 | Authorized background music | Blocked | Confirm Audius terms, recording rights, grant expiry and listener access. Test audio focus, drift, background and lock screen controls. |
| 20 | YouTube on real devices | Open | Verify the Data API, current quota, embed eligibility, official player visibility and pause on every background transition. |
| 21 | Firebase, FCM and APNs | Blocked | Both native Firebase files matched. No confirmed server sender setup or device delivery. Verify sender permissions, APNs provisioning, token rotation, consent and actual delivery. |
| 22 | Live worker operations | Open | Trusted all-transport disconnect events, retry jobs, voice removal and approved physical cleanup still require activation and provider testing. |
| 23 | Security and safeguarding | Open | Review minors, staff access, abuse response, account recovery, uploads, third-party content and data retention before public onboarding. |
| 24 | Device quality and feature coverage | Open | Verify original artwork, accessibility, frame times, audio routes and load. Complete outstanding rich messaging and media work in the [module inventory](../supabase/MODULES.md). |
| 25 | Distribution | Open | Release signing, provisioning, production isolation, App Store login compliance, platform disclosures and store review have not been completed. |

## 0.4.1 internal build

- [Android](https://github.com/elbertdusk/mosaic-music/actions/runs/52894623329)
  and [iOS](https://github.com/elbertdusk/mosaic-music/actions/runs/52894623343)
  at `6455346` passed 39 tests on each platform, including a widget test for
  both consent choices, account isolation, duplicate suppression and update
  validation. Android static analysis returned 37 informational items.
  The API 30 emulator installed the CI debug build and resumed the same
  activity and process. The iOS build is unsigned.
- The private Android build uses the same signer as 0.4.0 with version
  code 7. Verified signing on API 24, 28, 30, 35 and 36. All 429 existing
  non-signature entries matched the CI template. Verified the private
  Drive upload by size and MD5. The configured APK is 53,303,327 bytes,
  SHA-256 `3f6f89967a830ce33f049de41198b9f9a403464e3ec006dc81ad5812a93f1341`.
- Upgrade 0.4.0 manually. The new checker can announce a subsequent release
  once an approved link has been published. See the [update and notification
  guide](mobile.md#preconfigured-android-build-041). No update was pushed to
  existing installations. The initial feed has no download target.
- No physical phone, live Google account, FCM receipt or APNs enrollment
  was tested. Confirm the prompt once per eligible account on a clean
  onboarding and a restored session, then verify delivery with a second
  approved account.

## 0.4.0 internal build (historical)

- [Android run](https://github.com/elbertdusk/mosaic-music/actions/runs/52879907021)
  at `1c9271d` passed 35 tests and built the unconfigured debug and ARM
  templates. The analyzer reported 28 informational findings, mainly
  bracing, deprecated FCM token methods and a context guard. The CI debug
  APK passed installation and foreground return on an Android 11 emulator.
  This exercise did not authenticate a Google user.
- The private ARM download is 53,282,840 bytes. It includes the public mobile
  settings, the minimum Firebase client fields and both recordings. All 429
  original non-signature entries and compression methods matched the verified
  CI build. The signer matches 0.3.0. Android API 24, 28, 30, 35 and 36
  signature checks passed. The SHA-256 of the private signed APK is
  `106332a99aaaeedd2eab469c7c216bd49880243775fc6b80744bf0118345a514`.
  The physical Infinix and account picker still need testing.
- [iOS run](https://github.com/elbertdusk/mosaic-music/actions/runs/52879907009)
  initially ended before macOS execution. A retry on the same commit
  passed analysis with 28 informational items, all 35 Flutter tests and
  the unsigned Xcode 26.6 iPhoneOS build. The bundle ID check passed.
  There is no signed IPA, TestFlight distribution or physical iPhone result.
- [Backend contracts](https://github.com/elbertdusk/mosaic-music/actions/runs/52881492147)
  passed. The disposable PostgreSQL 17 cluster passed 14 rollback suites,
  three concurrency scenarios and scheduler simulations. The event test
  generated requests, acceptance, DM, invitations, sessions, room chat
  and mentions. It checked DND, mentions-only and category mutes. The Edge
  tests used simulated upstream responses. They never fetched audio.
- The additive migration `20261231014110` is active on mosaic-dev. No reset
  or replay occurred. The initial secret-based dispatch guard rejected a
  queue readable by client roles. The transaction rolled back. The deployed
  flow posts an opaque job ID instead. Verified that the notification and
  friendship triggers are enabled, the private claim RPC is denied to
  authenticated clients, and all six hosted checks pass.
- Read-back confirmed the local code and flags for all five application
  handlers, including media, playback and worker version 3. The mobile
  exports match the project identity and the Web client matches Android.
  The signing registration and public Google audience require independent
  confirmation. At audit time no push devices were registered. The sender
  secrets cannot be verified by the available connector. A restricted
  outbound policy denied direct Auth and catalog checks from this workspace.
  [Verification steps](verification-040.md) cover these remaining gates.
- Two original AI-generated Mosaic Studio recordings are packaged separately
  from third-party catalog results. External recordings remain subject to
  per-item rights and provider checks. No artist discography, licensing,
  physical push delivery or two-device synchronization has been certified.

## 0.3.0 internal build (historical)

The application now uses four persistent destinations and a separate room
creation sheet. Record artwork, the spring interaction, the room rail,
message filters and music library share the [design system](design.md).
The private Android download reads the public Web client ID and publishable
key before sign-in. It keeps the same account picker and fresh nonce.
No user should have to configure a client or paste a key into this package.

- [Android](https://github.com/elbertdusk/mosaic-music/actions/runs/52734615924)
  at `d8581af` compiled the debug and optimized Android ARM targets.
  All 32 Flutter tests passed, including normal-motion sheet presentation
  and dismissal, compact navigation, saved draft restoration, message filters
  and protected library serialization. Tests use synthetic identities.
  The analyzer reported 20 informational items, including bracing suggestions,
  a context check and deprecated Firebase token APIs. The build treats
  analyzer warnings and errors as fatal.
- An Android 11 emulator installed the CI debug APK, captured Welcome,
  reused the existing process and activity on launcher return and matched
  the displayed package and SHA-1 to the installed signing certificate.
  The emulator used a different signer and CPU architecture from the
  configured ARM download. This is a lifecycle test without Google login.
- [iOS](https://github.com/elbertdusk/mosaic-music/actions/runs/52734616101)
  passed 32 Flutter tests and compiled the unsigned iPhoneOS application
  with Xcode 26.6. The workflow checked its bundle identifier. Device
  provisioning, 120 Hz measurements, Google login and APNs remain open.
- The private Android 0.3.0+5 download supports ARMv7 and ARM64. It uses
  the same workspace development signer as the previous 0.2.1 ARM build.
  The public CI template SHA-256 was
  `22aae236d529ab0b3d981b134e74e75bf80047051c9453ccbf53c60e5362b552`.
  All 427 original payload entries and compression methods matched after
  adding public client configuration and signing privately. Verified the
  final signature against Android APIs 24, 28, 30, 35 and 36. The private
  49,678,080-byte file and the uploaded copy both have SHA-256
  `f20347b7f1b35b0dac7d2464b3bc0d1c50b9724b3bbab24789b74a7daf74c2a8`.
  Neither the signing key nor client settings were committed. Public client
  identifiers remain recoverable from any configured mobile package.
- [Packaging tests](https://github.com/elbertdusk/mosaic-music/actions/runs/52735606815)
  passed in CI alongside the backend checks. The local actionlint check and
  redacted source and history scans also passed.
- [Backend workflow](https://github.com/elbertdusk/mosaic-music/actions/runs/52734615953)
  passed for the new media checks. Both `mosaic-media` and `mosaic-playback`
  were updated to version 2 on development with gateway JWT checks intact.
  Read-back matched all five application handlers. The retired diagnostic
  stub still returns HTTP 410. The worker uses its separate shared credential.
- Names and versions of all 18 development migrations matched Git. The six
  hosted read-only checks passed. No hosted migration, reset, cleanup or
  new database object was needed. All 13 local rollback suites passed on a
  disposable database, including three additional concurrency scenarios and
  simulated scheduler and dispatch checks.
- The public key matched the development project. A read-only existence
  check showed at least one account with a Google identity and recent
  sign-in. It cannot identify the OAuth client or app version used.
  A proxy denied the local HTTP connection to Auth settings. No new
  end-to-end sign-in or public Google audience was verified. Both native
  Firebase files were unavailable in this workspace and the Drive search.
- Catalogue and playback tests use synthetic responses. The Edge checks
  require separate explicit authorization for personal and shared listening.
  This release grants no new rights. Music remains gated until the provider
  terms, attribution, per-recording permission and real device behavior are
  verified. Keep LiveKit disabled until the previous pair is revoked.
- Remaining product scope is tracked by activity in [MODULES](../supabase/MODULES.md).
  Release signing, real-device testing and external service approval remain
  open. The 15/25 count measures development checks only.

## Verification evidence

- [iOS 0.2.1](https://github.com/elbertdusk/mosaic-music/actions/runs/52537980075)
  at `f499dd0` passed 28 tests on macOS and compiled the unsigned application.
  The installed certificate checker and alternate saved-account action are
  available in the Android debug APK. The certificate checker is debug only.
- [Android 0.2.1](https://github.com/elbertdusk/mosaic-music/actions/runs/52537980081)
  at `f499dd0` compiled with 28 passing Flutter tests. Five formatting hints
  and three Firebase messaging deprecations remain informational. The
  [Android recovery guide](mobile.md#android-021-recovery) describes
  certificate inspection, Firebase file checks and a second account-selection
  path. These diagnostics cannot establish the registration state in Google
  Cloud. The Google account test remains open.
- [Android 11 verification](https://github.com/elbertdusk/mosaic-music/actions/runs/52540739265)
  used the same CI artifact after validating its SHA-256. In the first two
  runs, launch and foreground restoration worked, then the headless emulator
  crashed or the screen inspection timed out. The retry at `cc36037` used
  software rendering and a smaller framebuffer. It installed, resumed,
  opened Google settings and matched the displayed package and SHA-1 to
  the installed APK. This tests the diagnostic screen with an ephemeral CI
  signer. It does not confirm any Google Cloud client registration.
- The 0.2.1 debug download uses the **same signing certificate** as the
  0.2.0 chat download. The CI digest is
  `f7f13856d7619030230b281de38bb7987b4a703b5f1ed971d9a555addc975447`.
  After local signing, all 714 payload entries and their compression matched
  and signatures passed on API 24, 28, 30, 35 and 36. The 154,044,910-byte
  download has SHA-256
  `d9550cb39c5a6cfc35c8f88204c700fb8c6a589d1e470cd68abf8fb4bb2856ba`.
  Verify APKs supplied by intermediaries separately.

- [Latest backend workflow](https://github.com/elbertdusk/mosaic-music/actions/runs/52516879065) at `7652076`.
  The local harness ran all 13 rollback SQL suites, three lock races,
  schedule and event simulations, 23 Edge tests and 11 Python checks. The
  ephemeral cluster uses real PostgreSQL with stub Auth and Storage schemas.
  Hosted database changes used new migrations only.
- [Android 0.2.0](https://github.com/elbertdusk/mosaic-music/actions/runs/52516403779)
  at `c87197b` passed 23 Flutter tests. Analysis reported only three
  informational FCM API deprecations. The hosted Android 11 emulator
  installed the CI APK, showed the new Welcome screen and reused the
  foreground activity and process on launcher return. Synthetic screenshots
  exercised all five tabs. A raster check counted visible white pixels
  after a simulated three-second stall. No test signed into a real account.
- The CI artifact SHA-256 was
  `fcdb08d92eb2d42fb3b47690dba6f4e28d6b2a032953b1067552346cc106d416`.
  The development download was signed again locally so it can use a
  consistent test certificate. All 714 payload entries and compression
  methods matched the original. Android API 24, 28, 30, 35 and 36 signature
  checks passed. This separate APK measures 154,024,430 bytes with SHA-256
  `cce4b6eb45e24577d9eb051cfb19bf295938636159a679ecb12bcf02dd332041`.
  The signers differ from 0.1.0. Android will block an in-place update.
  Keep signing keys and app data private. The final re-signed APK
  needs a physical-device test.
- [iOS](https://github.com/elbertdusk/mosaic-music/actions/runs/52516403682)
  at `c87197b` passed the same 23 Flutter tests on macOS 26. Xcode 26.6
  compiled the unsigned debug target. The bundle ID matched. Device signing,
  native glass presentation and Google consent on a provisioned iPhone
  remain open.
- The hosted schema inventory includes 70 policies across the application
  schemas, 35 non-internal triggers, 135 routines and 10 public relations in
  the Realtime publication. The six database checks inspect grants, private
  guards, buckets, publication, function hygiene and worker isolation.
  The Supabase security and health advisors returned no findings. The
  performance advisor grouped 28 [unused indexes](https://supabase.com/docs/guides/database/database-linter?lint=0005_unused_index)
  as informational. Reassess after representative traffic.
- Verified active Edge deployments for `mosaic-media`, `mosaic-voice`,
  `mosaic-playback`, `mosaic-upload` and `mosaic-worker`. Only the worker
  uses a private machine credential in place of gateway JWT checks. The old
  environment diagnostic endpoint was retired. Secret values were never
  required for the contract tests. Provider credential presence and rotation
  cannot be attested through the available connector.
- Local egress returned proxy HTTP 403 before reaching Supabase Auth,
  Audius and Google. This does not establish an outage at any provider.
  No real identity, push, voice or shared listening session was exercised.

## Failures and changes

| Observation | Action and result |
| --- | --- |
| External Google selection returned to localhost on Android 11 | Removed the web launch and callback path. Use the native Google driver, a fresh nonce and Supabase ID-token verification. A real account still needs a registered client and a device test. |
| The first animation could finish before a slow screen painted | Cap animation progress per frame. Verify white pixels after a simulated three-second stall and retain a static sky for reduced motion. |
| The lens did not move in two scrollable layout tests | Preserve drag deltas from pointer down and exercise a sequence of movement events on portrait, landscape, tablet and double-size text layouts. |
| The Linux workspace could fetch source but the official engine download was blocked | Used pinned Flutter on GitHub-hosted runners. No certificate checks were disabled. |
| Earlier Kotlin DSL resolution and native FFI download issues | Pinned the Gradle wrapper digest, Java, AGP, Kotlin and Flutter dependencies. Verified native archive checksums and built the application on hosted runners. |
| Android metadata required a higher compile SDK | Raised compile SDK to API 37 and kept Flutter minimum and target SDK defaults. |
| Xcode 16.4 could not resolve the Firebase Swift tools requirement | Switched to the standard macOS 26 runner. |
| Riverpod refresh result was ignored | Explicitly invalidated and re-read the provider before continuing. |
| Accepted DM requests could disappear before a first message and post-block edits were possible | Preserved approved contacts and rechecked actor, recipient, age and block policy in the action function. Added regression tests. |
| A block could arrive while a notification was pending | Retain the authenticated event actor and check blocks at read and delivery time. Historical rows were not changed. |
| Native push registration uses deprecated token APIs | The existing HTTP v1 sender requires registration tokens. Coordinate migration to installation IDs separately, then test old and new bindings. |

## Release risks and decisions

- Treat the old LiveKit credential as compromised. Keep the rotation flag
  disabled until an operator verifies revocation. Admission tokens expire
  after 60 seconds. An already connected participant requires server-side
  removal. Staff review access is time-limited and unassigned by default.
- The 10 MB room-file ceiling is enforced by the upload route and registration
  logic. The hosted bucket has no independent size cap. Authenticated clients
  cannot directly upload to it. Original files may retain metadata. Do not
  treat structural checks as malware scanning. The avatars bucket has a
  separate 5 MiB cap. No live object deletion or scheduler activation occurred.
- A 90-second reconnect grace period starts only on trusted, generation-bound
  transport loss. Minimizing the app is not a departure. Abandoned slots may
  persist until the transport event source and expiration job are operational.
- The mobile implementation uses feature folders, controllers, Riverpod and
  GoRouter. Some views still call Supabase directly. Continue extracting
  repository interfaces and add integration tests before a wider rollout.
- The matte SVG was transcribed from the supplied visual reference. The
  launcher is a temporary cyan-on-black treatment. The original glass bitmap
  was visible in chat but unavailable as a source file in the checkout.
  Verify asset geometry against the master files before distribution.
  The particle sequence, responsive navigation and reduced-motion path
  still need physical-device measurements at 60 and 120 Hz.

## Cost and next actions

The development target remains **Rp0 per month** within free quotas.
The Supabase organization was observed on Free. The public repository
uses standard hosted runners. Firebase Spark was previously reported and
needs an account-side check. Verify LiveKit minutes and bandwidth, YouTube
quota, Audius terms, Storage egress, Realtime connections and worker
invocations before inviting testers. Quota exhaustion may interrupt service.
Apple distribution membership and future infrastructure may cost extra.
Do not switch plans or incur a charge without approval, including within
the alternative Rp200,000 monthly ceiling.

1. Revoke and replace the exposed LiveKit credentials using the
   [activation guide](services.md#activation-and-verification). Keep voice closed until verified.
2. Use the [mobile guide](mobile.md) to verify native client registration,
   device account selection and local Firebase files. Use the actual APK
   certificate for registration. Ignore obsolete browser callbacks.
3. Run [connectivity checks](services.md#development-connectivity-checks)
   and the [two-device acceptance plan](acceptance.md). Use disposable
   accounts in development. Keep worker dispatch and jobs disabled until
   each service is ready and cleanup has separate approval.
4. Record fresh results for the open gates, complete the backlog, then
   review privacy, licenses, signing and release budgets.
