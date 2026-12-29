import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mosaic/core/platform.dart';

void main() {
  test('a native picker marker expires and never accepts future times', () {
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

  test('native identities match the account picker and consent defaults', () {
    const id = 'app.elbertdusk.mosaic';
    final android = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final ios = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(manifest, contains('android:launchMode="singleTask"'));
    expect(android, contains('applicationId = "$id"'));
    expect(android, contains('namespace = "$id"'));
    expect(manifest, isNot(contains('android:host="auth"')));
    expect(manifest, contains('android:usesCleartextTraffic="false"'));
    expect(manifest, contains('android:allowBackup="false"'));
    expect(
      manifest,
      contains('firebase_messaging_auto_init_enabled" android:value="false"'),
    );
    expect(ios, contains('PRODUCT_BUNDLE_IDENTIFIER = $id;'));
    expect(plist, contains(r'$(MOSAIC_GOOGLE_SCHEME)'));
    final platform = File('lib/core/platform.dart').readAsStringSync();
    expect(platform, contains('detectSessionInUri: false'));
    expect(platform, isNot(contains('signInWithOAuth')));
    expect(platform, isNot(contains('LaunchMode.externalApplication')));
    expect(
      plist,
      matches(
        RegExp(r'<key>FirebaseMessagingAutoInitEnabled</key>\s*<false/>'),
      ),
    );
  });
}
