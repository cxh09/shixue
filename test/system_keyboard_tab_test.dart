import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';

void main() {
  testWidgets('系统输入法弹出时底部 4 个 Tab 收起，键盘收起后恢复', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    final bar = find.byKey(const ValueKey('root-bottom-bar'));
    expect(bar, findsOneWidget);
    expect(bar.hitTestable(), findsOneWidget);

    // 模拟系统键盘弹出（Scaffold 会从 body 的 MediaQuery 扣掉高度，这里直接改底层 view）
    tester.view.viewInsets = const FakeViewPadding(bottom: 620);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(bar.hitTestable(), findsNothing);

    // 键盘收起后底部栏恢复
    tester.view.viewInsets = const FakeViewPadding(bottom: 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(bar.hitTestable(), findsOneWidget);

    app.dispose();
  });
}
