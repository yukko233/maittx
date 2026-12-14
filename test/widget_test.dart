import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:maittx/main.dart';

void main() {
  testWidgets('home page shows non-tool navigation', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: HomePage()));

    expect(find.text('听歌'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
    expect(find.text('工具'), findsNothing);
  });
}
