import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mosaic/core/platform.dart';

void main() {
  const origin = 'app.elbertdusk.mosaic://auth/callback';

  test('a browser launch marker expires and never accepts future times', () {
    final now = DateTime.utc(2026, 12, 24, 18);
    for (final stamp in [
      null,
      '',
      'invalid',
      '2026-12-24T18:00:01Z',
      '2026-12-24T17:50:00Z',
    ]) {
      expect(recentGoogleLaunch(stamp, now), isFalse);
    }
    expect(recentGoogleLaunch('2026-12-24T17:50:01Z', now), isTrue);
  });

  test('a single nonempty PKCE result goes to the native callback', () {
    expect(isMosaicAuthCallback(Uri.parse('$origin?code=fixture')), isTrue);
    expect(
      isMosaicAuthCallback(
        Uri.parse('$origin?error=cancelled&error_description=Dismissed'),
      ),
      isTrue,
    );
  });

  test('unrelated and ambiguous links cannot initiate a session exchange', () {
    for (final link in [
      origin,
      '$origin?code=',
      '$origin?code=%20',
      '$origin?code=first&code=second',
      '$origin?error=denied&code=second',
      '$origin?code=a&access_token=fixture',
      '$origin?code=a#fragment',
      '$origin#access_token=fixture',
      'app.elbertdusk.mosaic://auth/elsewhere?code=fixture',
      'app.elbertdusk.mosaic://user@auth/callback?code=fixture',
      'app.elbertdusk.mosaic://auth:443/callback?code=fixture',
      'https://auth/callback?code=fixture',
    ]) {
      expect(isMosaicAuthCallback(Uri.parse(link)), isFalse);
    }
  });

  test('native identities match the OAuth callback and consent defaults', () {
    const id = 'app.elbertdusk.mosaic';
    final android = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final ios = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(origin, mosaicCallback);
    expect(
      File('supabase/config.toml').readAsStringSync(),
      contains('additional_redirect_urls = ["$origin"]'),
    );
    expect(manifest, contains('android:launchMode="singleTask"'));
    expect(android, contains('applicationId = "$id"'));
    expect(android, contains('namespace = "$id"'));
    expect(
      manifest,
      contains(
        'android:scheme="$id" android:host="auth" android:path="/callback"',
      ),
    );
    expect(manifest, contains('android:usesCleartextTraffic="false"'));
    expect(manifest, contains('android:allowBackup="false"'));
    expect(
      manifest,
      contains('firebase_messaging_auto_init_enabled" android:value="false"'),
    );
    expect(ios, contains('PRODUCT_BUNDLE_IDENTIFIER = $id;'));
    expect(plist, contains('<string>$id</string>'));
    expect(
      plist,
      matches(
        RegExp(r'<key>FirebaseMessagingAutoInitEnabled</key>\s*<false/>'),
      ),
    );
  });
}
