import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mosaic/core/android_google_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const client = '1-web.apps.googleusercontent.com';
  const mobile = '1-mobile.apps.googleusercontent.com';
  final identity = AndroidIdentity(
    developmentPackage,
    List.filled(20, 'AB').join(':'),
    'enabled',
  );

  List<int> sample({
    String? hash,
    String app = developmentPackage,
    String project = 'subtle-sublime-519102-r7',
    bool multiple = false,
  }) => utf8.encode(
    jsonEncode({
      'project_info': {'project_id': project, 'project_number': '1'},
      'client': [
        {
          'client_info': {
            'android_client_info': {'package_name': app},
          },
          'oauth_client': [
            {
              'client_type': 1,
              'client_id': mobile,
              'android_info': {
                'package_name': app,
                'certificate_hash': hash ?? 'ab' * 20,
              },
            },
            {'client_type': 3, 'client_id': client},
            if (multiple)
              {
                'client_type': 3,
                'client_id': '1-other.apps.googleusercontent.com',
              },
            {
              'client_type': 3,
              'client_id': '2-cross.apps.googleusercontent.com',
            },
          ],
        },
      ],
    }),
  );

  test('check installed Android certificate independently of Web ID', () {
    final file = AndroidGoogleExport.parse(sample(), identity);
    expect(file.web.single, client);
    expect(file.certificateFound, isTrue);
    expect(file.invalidReason(client), isNull);
    expect(file.invalidReason(mobile), contains('Android'));
    expect(
      file.invalidReason('2-web.apps.googleusercontent.com'),
      contains('different project'),
    );
    expect(file.status(client), isNot(contains(client)));
    final other = AndroidGoogleExport.parse(
      sample(hash: 'cd' * 20, multiple: true),
      identity,
    );
    expect(other.certificateFound, isFalse);
    expect(other.web.length, 2);
    expect(other.status(''), contains('Several'));
  });

  test('bad files and other projects cannot supply a client', () {
    for (final bytes in [
      sample(project: 'other'),
      sample(app: 'other'),
      utf8.encode('invalid'),
      [0xff],
      List.filled(1048577, 0),
    ]) {
      expect(
        () => AndroidGoogleExport.parse(bytes, identity),
        throwsA(isA<SetupProblem>()),
      );
    }
  });
  test('native setup loads the current signer and handles cancel', () async {
    const channel = MethodChannel('app.elbertdusk.mosaic/setup');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'identity') {
        return {
          'package': identity.package,
          'fingerprint': identity.sha1,
          'services': 'enabled',
        };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final installed = await AndroidIdentity.installed();
    expect(installed?.sha1, identity.sha1);
    expect(await AndroidGoogleExport.choose(identity), isNull);
  });
}
