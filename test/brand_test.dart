import 'dart:io';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:mosaic/core/brand.dart';

void main() {
  const sky = ValueKey('opening-particles');
  const still = ValueKey('welcome-particles');
  const flight = BrandFlight(
    home: false,
    returning: false,
    child: SizedBox.expand(),
  );

  testWidgets('white particles are painted even after a slow first frame', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const CupertinoApp(home: flight));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(sky));
    final bright = await tester.runAsync<int>(() async {
      final image = await layer.toImage();
      try {
        final rgba = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        var white = 0;
        for (var i = 0; i < rgba.lengthInBytes; i += 4) {
          if (rgba.getUint8(i) > 235 &&
              rgba.getUint8(i + 1) > 235 &&
              rgba.getUint8(i + 2) > 235 &&
              rgba.getUint8(i + 3) > 235) {
            white++;
          }
        }
        if (Platform.environment['GITHUB_ACTIONS'] == 'true') {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          await File('build/mosaic-particles.png').writeAsBytes(
            png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          );
        }
        return white;
      } finally {
        image.dispose();
      }
    });
    expect(bright, greaterThan(350));
    await tester.pumpAndSettle();
    expect(find.byKey(sky), findsNothing);
    expect(find.byKey(still), findsOneWidget);
  });

  testWidgets('Reduce Motion keeps only the static welcome particles', (
    tester,
  ) async {
    await tester.pumpWidget(
      const CupertinoApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: flight,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(sky), findsNothing);
    expect(find.byKey(still), findsOneWidget);
  });
}
