import 'dart:io';
import 'dart:ui' as ui;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mosaic/core/brand.dart';
import 'package:mosaic/core/data.dart';
import 'package:mosaic/core/design.dart';
import 'package:mosaic/core/local.dart';
import 'package:mosaic/features/account/onboarding.dart';
import 'package:mosaic/features/messages/messages.dart';
import 'package:mosaic/features/profile/profile.dart';
import 'package:mosaic/main.dart';
import 'package:mosaic/features/media/library.dart';

const frame = ValueKey('layout-test');
final capture =
    Platform.isLinux && Platform.environment['GITHUB_ACTIONS'] == 'true';
Future<void> fonts() async {
  if (!capture) return;
  final normal = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
  if (await normal.exists()) {
    for (final family in [
      'Review Sans',
      '.SF Pro Text',
      '.SF Pro Display',
      'Roboto',
    ]) {
      await (FontLoader(family)..addFont(
            normal.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
          ))
          .load();
    }
  }
  await (FontLoader('packages/cupertino_icons/CupertinoIcons')..addFont(
        rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
      ))
      .load();
}

Widget layout({bool reduced = true, bool home = true, double scale = 1}) {
  const user = Account('fixture', 'Alex', 'alex', null);
  return ProviderScope(
    overrides: [
      alertsProvider.overrideWith(
        (_) async => [
          {'read_at': null},
        ],
      ),
      directoryProvider.overrideWith(
        (_) async => [
          for (final room in const [
            ('1', 'Sunday Sessions', 4),
            ('2', 'After Hours', 3),
            ('3', 'Late Night Radio', 6),
          ])
            {
              'id': room.$1,
              'title': room.$2,
              'occupancy': room.$3,
              'capacity': 8,
              'visibility': 'public',
              'session_id': room.$1,
              'member': room.$1 != '1',
            },
        ],
      ),
      savedRooms(user.id).overrideWith((_) async => {'2'}),
      contactsProvider.overrideWith(
        (_) async => [
          for (final friend in ['Maya', 'Leo', 'Elena'])
            {
              'display_name': friend,
              'id': friend,
              'username': friend.toLowerCase(),
              'relation': 'friend',
            },
        ],
      ),
      activityProvider.overrideWith(
        (_) async => [
          {'id': 'Maya', 'online': true},
        ],
      ),
      requestsProvider.overrideWith((_) async => []),
      reviewAccessProvider.overrideWith((_) async => false),
    ],
    child: CupertinoApp(
      debugShowCheckedModeBanner: false,
      theme: CupertinoThemeData(
        textTheme: capture
            ? const CupertinoTextThemeData(
                textStyle: TextStyle(
                  fontFamily: 'Review Sans',
                  color: snow,
                  fontSize: 17,
                ),
                actionTextStyle: TextStyle(
                  fontFamily: 'Review Sans',
                  color: cyan,
                  fontSize: 17,
                ),
              )
            : null,
        brightness: Brightness.dark,
        primaryColor: cyan,
      ),
      builder: (context, child) => RepaintBoundary(
        key: frame,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
      ),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(scale),
            padding: const EdgeInsets.only(top: 28, bottom: 12),
          ),
          child: RepaintBoundary(
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontFamily: capture ? 'Review Sans' : null,
                color: snow,
              ),
              child: BrandFlight(
                home: home,
                returning: false,
                child: home
                    ? HomeLayout(
                        account: user,
                        onRefresh: () async {},
                        onLogout: () async {},
                      )
                    : Welcome(onSignIn: () {}, pending: false),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> snapshot(WidgetTester tester, String name) async {
  if (!capture) return;
  final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(frame));
  await tester.runAsync(() async {
    final image = await layer.toImage(pixelRatio: 2);
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await Directory('build/layout').create(recursive: true);
      await File('build/layout/$name.png').writeAsBytes(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts);
  void size(WidgetTester tester, Size value) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = value;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets(
    'the five destinations work on a compact phone and retain state',
    (tester) async {
      size(tester, const Size(375, 812));
      await tester.pumpWidget(layout());
      await tester.pumpAndSettle();
      expect(find.text('Sunday Sessions'), findsOneWidget);
      await snapshot(tester, 'home');
      var edited = false;
      for (final tab in [1, 2, 3, 4, 2]) {
        await tester.tapAt(
          tester.getCenter(find.byKey(ValueKey('nav-$tab')).last),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await snapshot(
          tester,
          ['home', 'explore', 'create', 'messages', 'profile'][tab],
        );
        if (tab == 2) {
          final field = find.descendant(
            of: find.byKey(const ValueKey('create-title')),
            matching: find.byType(CupertinoTextField),
          );
          final title = tester.widget<CupertinoTextField>(field).controller!;
          if (!edited) {
            edited = true;
            await tester.enterText(field, 'Friday club');
            FocusManager.instance.primaryFocus?.unfocus();
            await tester.pumpAndSettle();
          }
          expect(title.text, 'Friday club');
          await tester.tap(find.byKey(const ValueKey('close-create')));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('close-create')), findsNothing);
          await tester.pumpAndSettle();
        }
      }
      expect(find.text('Profile'), findsWidgets);
    },
  );
  test('saving a track keeps labels and excludes URLs or playback grants', () {
    final track = SavedTrack.from({
      'id': 'abc_X',
      'title': 'Demo track',
      'artist': {'name': 'Artist'},
      'private': 'x',
      'shared_playback_allowed': true,
    })!;
    expect(track.toJson(), {
      'id': 'abc_X',
      'title': 'Demo track',
      'artist': 'Artist',
    });
    expect(SavedTrack.from(track.toJson())!.id, track.id);
    expect(SavedTrack.from({...track.toJson(), 'id': '../other'}), isNull);
    expect(SavedTrack.from({...track.toJson(), 'title': null}), isNull);
  });
  testWidgets('people filters respect server presence', (tester) async {
    size(tester, const Size(375, 812));
    await tester.pumpWidget(layout());
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('nav-3')).last),
    );
    await tester.pumpAndSettle();
    expect(find.text('Leo'), findsOneWidget);
    await tester.tap(find.text('Online').first);
    await tester.pumpAndSettle();
    expect(find.text('Maya'), findsOneWidget);
    expect(find.text('Leo'), findsNothing);
    await tester.tap(find.text('Unread').first);
    await tester.pumpAndSettle();
    expect(find.text('All caught up.'), findsOneWidget);
  });
  testWidgets(
    'normal motion expands the separate glass action and dismisses the form',
    (tester) async {
      size(tester, const Size(375, 812));
      await tester.pumpWidget(layout(reduced: false));
      Future<void> runFrames(int count) async {
        for (int i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 40));
        }
      }

      await runFrames(86);
      await tester.tapAt(
        tester.getCenter(find.byKey(const ValueKey('nav-2')).last),
      );
      await runFrames(40);
      expect(find.byKey(const ValueKey('create-title')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('close-create')));
      await runFrames(40);
      expect(find.byKey(const ValueKey('close-create')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
  for (final viewport in const [
    Size(375, 812),
    Size(812, 375),
    Size(1024, 1366),
    Size(320, 620),
  ]) {
    testWidgets('welcome lens and accessible login at $viewport', (
      tester,
    ) async {
      size(tester, viewport);
      await tester.pumpWidget(
        layout(home: false, scale: viewport.width == 320 ? 2 : 1),
      );
      await tester.pumpAndSettle();
      if (viewport.width == 375) await snapshot(tester, 'welcome');
      final lens = find.byKey(const ValueKey('sound-lens'));
      await tester.ensureVisible(lens);
      await tester.pumpAndSettle();
      final old = tester.getCenter(lens);
      final drag = await tester.startGesture(old);
      await drag.moveBy(const Offset(-32, 0));
      await tester.pump();
      await drag.moveBy(const Offset(-132, 0));
      await drag.up();
      await tester.pumpAndSettle();
      final center = tester.getCenter(lens);
      expect(center.dx, lessThan(old.dx));
      expect(center.dx, greaterThan(0));
      final signIn = find.text('Continue with Google');
      await tester.ensureVisible(signIn);
      await tester.pumpAndSettle();
      expect(signIn.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
