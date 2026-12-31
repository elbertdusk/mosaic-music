# Mosaic · Better Together.

Mosaic is a Flutter application for Android and iOS. Share a room, chat,
present a document or follow an authorized media queue. The current branch
connects to the existing development backend. Access to voice, background
music, push delivery and cleanup depends on separate service gates.

## Start here

- [Readiness report and verification evidence](docs/readiness.md)
- [Android, iOS, signing and Firebase setup](docs/mobile.md)
- [Liquid Glass layout and motion](docs/design.md)
- [Device acceptance checklist](docs/acceptance.md)
- [Feature contracts and remaining scope](supabase/MODULES.md)
- [Room admission, reconnect and shared queues](docs/rooms.md)
- [Edge APIs, worker setup and provider limits](docs/services.md)

## Android internal build 0.4.1

The [private ARM build](docs/mobile.md#preconfigured-android-build-041)
opens the Google account selector directly. Users can opt into notifications
at the end of onboarding or on their first return to Home. Install this
update manually over 0.4.0. Future internal releases can announce a new
build through the [Android release feed](docs/mobile.md#future-internal-android-updates). Public CI artifacts contain no
client configuration. The development build still requires a matching
Android OAuth registration and allowed audience. Check the
[readiness report](docs/readiness.md) before distribution.

## Run the app

Use Flutter 3.50.4 and Dart 3.14.4. Check out `setup/mosaic-flutter`. Install
the Android or iOS toolchain in the [mobile guide](docs/mobile.md).

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-fatal-infos
flutter test
flutter run
```

The debug welcome screen runs without client configuration. Follow the
[native Google setup](docs/mobile.md#connect-google-authentication) first.
On Android, match the installed signing fingerprint and package to a Google
client. Select **Continue with Google** and enter the development Supabase
publishable key and Google Web client ID once on the device. The app stores
both in secure storage. For preconfigured builds use the private Dart defines
in the mobile guide. iOS additionally requires the reversed Google scheme.
Keep provider secrets on the server.

Complete onboarding and navigate between Home, Explore, Messages and
Profile. The separate plus button creates a room. Home → Join room accepts a room ID,
a Mosaic link or an existing invitation. Explore searches room names.
Messages includes active friends, chat previews, a separate requests inbox
and swipe-to-reply. Open Music from Home
or Explore to find artists and songs, save tracks locally, play an approved
recording or request shared listening in the active session. Choose Artists for profile images and paginated public releases. Two
Mosaic Studio originals ship in the app. See the [0.4.0 test plan](docs/verification-040.md)
for account, push and multi-device verification.
The Android debug APK is available under **Artifacts** on a successful
[Mosaic Android run](https://github.com/elbertdusk/mosaic-music/actions/workflows/mobile-probe.yml).
The `mosaic-android-debug` artifact expires after one day. CI uses a temporary
signing certificate. Verify it before registering a test client or updating
an installed app.

## Repository layout

- [lib/main.dart](lib/main.dart) configures Cupertino, GoRouter, session
  changes, navigation and the persistent brand element.
- [lib/core](lib/core) contains platform setup, shared components, session
  state, secure auth storage and local Drift bookmarks.
- [lib/features](lib/features) groups account, discovery, rooms, messages,
  media and profile code. Riverpod supplies shared state and media gateways.
- [supabase](supabase) includes migrations, SQL tests, function source,
  read-only checks and optional operator scripts.
- [tools](tools) contains isolated database tests, configuration verification
  and native build scripts. CI uses the application in the repository root.

## Verify the backend

Use PostgreSQL 17.12, Python 3 with psycopg 3.3.11 and Deno 2.9.10.
The database harness creates its own Unix-socket-only cluster. It applies
each migration once on that new cluster. Auth and Storage fixtures contain
synthetic data and perform no external calls.

```sh
PGBIN=/path/to/postgresql-17.12/bin tools/database/test.sh
(cd supabase/functions && deno task check)
python3 -B -m unittest discover -s tools -p 'test_*.py'
python3 -B -m unittest discover -s tools/mobile_probe -p 'test_*.py'
```

Use [check.sql](supabase/check.sql) for six read-only checks on the intended
project. Compare migration history before any deployment. Never reset a hosted
database, replay applied files or edit migration history.

## Deployment boundaries

Use native Google account selection and Supabase ID token verification. Keep
provider keys, worker credentials and signing material out of Git. Revoke
the exposed LiveKit pair and confirm its replacement before enabling voice.
Review Audius rights per recording and use only a visible official YouTube
player. Keep paid plans, production deployment and irreversible cleanup
subject to explicit approval.
