import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';

void main() {
  testWidgets('App boots to shell (dark)', (WidgetTester tester) async {
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(MaterialApp), findsOneWidget);
  });

  testWidgets('App boots to shell (light)', (WidgetTester tester) async {
    final app = AppState();
    app.settings.theme = 'light';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
