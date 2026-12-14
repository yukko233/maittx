import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/page/help_page.dart';
import 'package:maittx/page/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

// These goldens were captured BEFORE adding the responsive layouts.
// Update only when a deliberate mobile design change is approved.
void main() {
  for (final width in [390.0, 430.0, 599.0]) {
    for (final entry in <String, Widget Function()>{
      'help': () => const HelpPage(),
      'settings': () => const SettingsPage(),
    }.entries) {
      testWidgets('original mobile ${entry.key} at $width', (tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async =>
                  '${Directory.systemTemp.path}/maittx-widget-tests-no-data',
            );
        SharedPreferences.setMockInitialValues({});
        await tester.binding.setSurfaceSize(Size(width, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(MaterialApp(home: entry.value()));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(Scaffold).first,
          matchesGoldenFile('goldens/mobile_${entry.key}_${width.toInt()}.png'),
        );
      });
    }
  }
}
