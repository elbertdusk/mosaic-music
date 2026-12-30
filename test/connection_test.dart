import 'dart:convert';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:mosaic/core/platform.dart';
import 'package:mosaic/main.dart';

void main() {
  final fixture = 'sb_publishable_${'x' * 24}';

  test('internal builds accept only the two public mobile settings', () {
    final sample = {
      'GOOGLE_WEB_CLIENT_ID': '1-web.apps.googleusercontent.com',
      'SUPABASE_PUBLISHABLE_KEY': fixture,
    };
    expect(parseMobileSettings(jsonEncode(sample)).key, fixture);
    for (final invalid in [
      {...sample, 'private': 'never'},
      {...sample, 'SUPABASE_PUBLISHABLE_KEY': 'bad'},
      {},
    ]) {
      expect(() => parseMobileSettings(jsonEncode(invalid)), throwsA(anything));
    }
  });
  test('invalid or privileged config never leaves the device', () async {
    final network = MockClient((_) async => fail('Unexpected request'));
    for (final value in [
      '',
      'sb_secret_${'x' * 24}',
      'sb_publishable_',
      'a.b.c',
      '$fixture\nextra',
    ]) {
      expect(await verifyDevelopmentKey(network, value), isFalse);
    }
  });

  test(
    'debug connection targets only the intended Google-only project',
    () async {
      String flags = '{"google":true,"email":false}';
      int status = 200;
      final network = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://axtmeyundmvaunyfxkjt.supabase.co/auth/v1/settings',
        );
        expect(request.followRedirects, isFalse);
        expect(request.headers['apikey'], fixture);
        return Response('{"external":$flags}', status);
      });
      expect(await verifyDevelopmentKey(network, fixture), isTrue);
      status = 302;
      expect(await verifyDevelopmentKey(network, fixture), isFalse);
      status = 200;
      for (final other in [
        '{}',
        '{"google":false}',
        '{"google":true,"email":true}',
      ]) {
        flags = other;
        expect(await verifyDevelopmentKey(network, fixture), isFalse);
      }
    },
  );

  testWidgets(
    'an interrupted native picker skips the intro and allows manual retry',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(child: MosaicApp(resumeGoogle: true)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Finishing sign-in…'), findsNothing);
      expect(find.byKey(const ValueKey('opening-particles')), findsNothing);
      expect(find.text('Continue with Google'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.textContaining('interrupted'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Connect to mosaic-dev'), findsNothing);
      expect(find.byKey(const ValueKey('opening-particles')), findsNothing);
    },
  );

  testWidgets(
    'debug setup can be cancelled on a small phone without signing in',
    (tester) async {
      tester.view.physicalSize = const Size(340, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const ProviderScope(child: MosaicApp()));
      await tester.pumpAndSettle();
      final cta = find.text('Continue with Google');
      await tester.ensureVisible(cta);
      await tester.tap(cta);
      await tester.pumpAndSettle();
      expect(find.text('Connect to mosaic-dev'), findsOneWidget);
      expect(
        tester
            .widget<CupertinoTextField>(find.byType(CupertinoTextField))
            .obscureText,
        isTrue,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(CenteredNav), findsNothing);
      expect(cta, findsOneWidget);
    },
  );
}
