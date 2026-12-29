# Mosaic development readiness

Assessment date 2026-12-29 UTC. Scope covers the development backend,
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
| 3 | Migration history | Pass | All 18 hosted versions, names and statement checksums matched Git after trimming boundary newlines. The original eight remain intact. |
| 4 | Database boundaries | Pass | Six read-only [checks](../supabase/check.sql) passed on development. 30 public and 9 private tables have RLS. Both buckets are private. |
| 5 | Room lifecycle and access | Pass | Isolated PostgreSQL tests cover permissions, temporary exit, permanent retention, capacity, reconnect generations and bans. |
| 6 | Multi-client contention | Pass | Three concurrent PostgreSQL tests cover the final seat, queue slot and speaker slot. |
| 7 | Account, chat, safety and files | Pass | SQL suites cover privacy defaults, requests, expiry, edit rights, restricted forwarding, reviewer conflicts, storage isolation and notification blocks. |
| 8 | Edge deployment parity | Pass | Five active handlers matched local deployed source files and gateway settings. |
| 9 | Edge contract and failure handling | Pass | 23 Deno tests with synthetic providers passed, including rights and rotation gates. |
| 10 | Worker scheduling and dispatch guards | Pass | Simulated extension tests verify inactive defaults, eligibility filtering, event shapes and duplicate protection. |
| 11 | Configuration and repository checks | Pass | Four auth and six Firebase configuration tests, actionlint and redacted Gitleaks scans passed. |
| 12 | Native toolchain and dependency lock | Pass | Flutter 3.50.4, Dart 3.14.4 and the committed dependency lock resolved on hosted runners. Android uses Java 21. |
| 13 | Flutter static analysis and automated tests | Pass | Hosted analysis passed with informational diagnostics. 13 Flutter tests cover callback parsing, config, navigation, debug setup, message privacy and themes. |
| 14 | Android debug target | Pass | APK built. Signature and package ID checks passed. The ephemeral CI certificate is for debug use. |
| 15 | iOS compile target | Pass | Unsigned iPhoneOS application built on macOS 26 and bundle ID verified. |
| 16 | Google authentication on phones | Open | Confirm the Google OAuth web client, tester, redirect and provider settings. Verify sign-in, recovery, logout and resume on Android and iOS. |
| 17 | Hosted app with two identities | Open | Exercise actual Realtime delivery, social privacy, storage isolation and multi-activity rooms with two test users. |
| 18 | Voice in a live room | Blocked | Revoke the previously exposed LiveKit pair, verify the replacement and test join, interruption, mute, kick and immediate removal. |
| 19 | Authorized background music | Blocked | Confirm Audius terms, recording rights, grant expiry and listener access. Test audio focus, drift, background and lock screen controls. |
| 20 | YouTube on real devices | Open | Verify the Data API, current quota, embed eligibility, official player visibility and pause on every background transition. |
| 21 | Firebase, FCM and APNs | Blocked | Both native Firebase files were missing. Verify sender permissions, APNs provisioning, token rotation, consent and actual delivery. |
| 22 | Live worker operations | Open | Trusted all-transport disconnect events, retry jobs, voice removal and approved physical cleanup still require activation and provider testing. |
| 23 | Security and safeguarding | Open | Review minors, staff access, abuse response, account recovery, uploads, third-party content and data retention before public onboarding. |
| 24 | Device quality and feature coverage | Open | Verify original artwork, accessibility, frame times, audio routes and load. Complete outstanding rich messaging and media work in the [module inventory](../supabase/MODULES.md). |
| 25 | Distribution | Open | Release signing, provisioning, production isolation, App Store login compliance, platform disclosures and store review have not been completed. |

## Verification evidence

- [Latest backend workflow](https://github.com/elbertdusk/mosaic-music/actions/runs/52465204839) at `3370836`.
  The local harness ran all 13 rollback SQL suites, three lock races,
  schedule and event simulations, 23 Edge tests and 10 Python checks. The
  ephemeral cluster uses real PostgreSQL with stub Auth and Storage schemas.
  Hosted database changes used new migrations only.
- [Android](https://github.com/elbertdusk/mosaic-music/actions/runs/52464726701)
  at `f4d1f66` and [iOS](https://github.com/elbertdusk/mosaic-music/actions/runs/52464691751)
  at `9401455` compile the same application code. The later Android change
  concerns APK packaging. Subsequent backend and documentation changes do
  not modify Flutter sources. Both runners passed all 13 Flutter tests.
  Analysis reported three informational deprecations for FCM registration
  token APIs, zero warnings and zero errors. Xcode 26.6 built the unsigned
  app. The APK contains arm64-v8a, armeabi-v7a and x86_64 Flutter libraries.
- The downloaded debug APK from Android run `52464726701` measured
  258,837,515 bytes. Its SHA-256 matched the build digest after transfer
  and every file passed the archive CRC check. The digest is
  `8518aac3b3f0067c003173a1bd22d0c21c546ebefd42fcbaaed4f6d92d3b65da`.
  This digest applies only to that build. Do not distribute the debug
  artifact as a release.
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
2. Use the [mobile guide](mobile.md) to verify the OAuth callback and local
   Firebase files. Use the actual local signing certificate for registration.
3. Run [connectivity checks](services.md#development-connectivity-checks)
   and the [two-device acceptance plan](acceptance.md). Use disposable
   accounts in development. Keep worker dispatch and jobs disabled until
   each service is ready and cleanup has separate approval.
4. Record fresh results for the open gates, complete the backlog, then
   review privacy, licenses, signing and release budgets.
