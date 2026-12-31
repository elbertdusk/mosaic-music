import 'dart:convert';
import 'dart:io';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mosaic/core/app_prompts.dart';

void main() {
  testWidgets('The notification dialog gives a choice and closes cleanly', (
    tester,
  ) async {
    bool? choice;
    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () async {
              choice = await notificationOffer(context);
            },
            child: const Text('Ask'),
          ),
        ),
      ),
    );
    for (final allow in [false, true]) {
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
      expect(find.text('Allow notifications?'), findsOneWidget);
      await tester.tap(find.text(allow ? 'Allow' : 'Not now'));
      await tester.pumpAndSettle();
      expect(choice, allow);
      expect(find.text('Allow notifications?'), findsNothing);
    }
  });
  test(
    'Onboarding and Home share one offer per account; declining never binds a token',
    () async {
      final remembered = {'already-enabled'};
      var asks = 0, binds = 0;
      final prompt = PushOffer(
        shouldAsk: (id) async => !remembered.contains(id),
        ask: () async => ++asks > 1,
        saveDismissal: (id) async {
          remembered.add(id);
        },
        enable: () async {
          binds++;
          return true;
        },
      );
      for (final id in ['already-enabled', 'new', 'new']) {
        expect(await prompt.run(id, () => true), isNull);
      }
      expect(asks, 1);
      expect(binds, 0);
      expect(await prompt.run('returning', () => true), isTrue);
      expect(await prompt.run('returning', () => true), isNull);
      expect(asks, 2);
      expect(binds, 1);
    },
  );
  test(
    'An account switch during consent cannot register another account',
    () async {
      var active = true;
      final prompt = PushOffer(
        shouldAsk: (_) async => true,
        ask: () async {
          active = false;
          return true;
        },
        saveDismissal: (_) async {
          fail('unrelated choice persisted');
        },
        enable: () async {
          fail('wrong account enrolled');
        },
      );
      expect(await prompt.run('first', () => active), isNull);
    },
  );
  test(
    'Internal updates accept only newer Mosaic builds and direct Drive identifiers',
    () {
      final release = File('releases/android.json').readAsStringSync();
      expect(
        File('pubspec.yaml').readAsStringSync(),
        contains('+$internalBuild\n'),
      );
      expect(newerRelease(release), isNull);
      final fixture = {
        'package': 'app.elbertdusk.mosaic',
        'version': '1.1.0',
        'build': internalBuild + 1,
        'driveFileId': 'testFile0123456789abc',
      };
      expect(newerRelease(jsonEncode(fixture))?.link.host, 'drive.google.com');
      for (final invalid in [
        {'package': 'other'},
        {'build': internalBuild},
        {'build': 0},
        {'driveFileId': 'https://example.org/untrusted'},
        {'version': '1.1.0\ntext'},
      ]) {
        expect(newerRelease(jsonEncode({...fixture, ...invalid})), isNull);
      }
      expect(newerRelease('invalid'), isNull);
    },
  );
}
