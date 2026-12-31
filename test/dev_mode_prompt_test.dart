import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';

/// AI 通过 DeveloperMode 工具请求后，只弹「开发者选项」确认框，由用户决定开关
void main() {
  testWidgets('开发者模式弹框需用户确认后才改变状态', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    expect(app.devMode, isFalse);

    app.requestDevModePrompt();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('开发者选项'), findsWidgets);
    expect(find.text('开启后可查看请求日志并调试 AI 回复'), findsOneWidget);
    expect(app.devMode, isFalse, reason: '弹框出现时不应直接开启');

    // 选择「开启」并确认
    await tester.tap(find.text('开启').last);
    await tester.pump();
    expect(app.devMode, isFalse, reason: '仅选中不应改变状态');
    await tester.tap(find.byKey(const ValueKey('choice-sheet-confirm')));
    await tester.pumpAndSettle();
    expect(app.devMode, isTrue);

    app.dispose();
  });
}
