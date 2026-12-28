import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mosaic/main.dart' as probe;

void main() {
  test('the entry point initializes without a screen or credentials', () {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    probe.main();
    expect(WidgetsBinding.instance, same(binding));
    expect(binding.rootElement, isNull);
  });

  test('Android and iOS use the registered app identity', () {
    const id = 'app.elbertdusk.mosaic';
    final android = File('android/app/build.gradle.kts').readAsStringSync();
    final ios = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(android, contains('applicationId = "$id"'));
    expect(android, contains('namespace = "$id"'));
    expect(ios, contains('PRODUCT_BUNDLE_IDENTIFIER = $id;'));
  });
}
