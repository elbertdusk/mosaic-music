import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mosaic/core/brand.dart';
import 'package:mosaic/main.dart';
import 'package:mosaic/features/account/onboarding.dart';
import 'package:mosaic/features/messages/messages.dart';

void main() {
  test('handles match server syntax and reject arbitrary input', () {
    expect(validHandle('ab_1'), isTrue);
    for (final s in [
      'ab',
      'mixedCase',
      'name.with.dot',
      'space here',
      'a' * 25,
    ]) {
      expect(validHandle(s), isFalse);
    }
  });
  test('presence falls back to a handle when the server withholds fields', () {
    final peer = {'id': 'peer', 'username': 'mosaic'};
    expect(activityLine(peer, []), '@mosaic');
    expect(
      activityLine(peer, [
        {'id': 'peer', 'online': true},
      ]),
      'Online',
    );
  });
  testWidgets(
    'a cold start reaches Google sign-in without a backend or app secrets',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const ProviderScope(child: MosaicApp()));
      await tester.pumpAndSettle();
      expect(find.text('Welcome to Mosaic.'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.byType(BrandFlight), findsOneWidget);
      expect(find.byType(CenteredNav), findsNothing);
    },
  );
  testWidgets('the capsule exposes each destination on a narrow phone', (
    tester,
  ) async {
    final taps = <int>[];
    await tester.pumpWidget(
      CupertinoApp(
        home: Center(
          child: SizedBox(
            width: 294,
            child: CenteredNav(index: 0, onSelect: taps.add),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < CenteredNav.entries.length; i++) {
      await tester.tapAt(tester.getCenter(find.byKey(ValueKey('nav-$i')).last));
      await tester.pumpAndSettle();
    }
    expect(taps, [0, 1, 2, 3, 4]);
  });
}
