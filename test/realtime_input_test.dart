import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  Future<AppState> boot(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    return app;
  }

  testWidgets('答疑：加号常驻，输入文字后发送按钮点亮；清空后置灰',
      (WidgetTester tester) async {
    final app = await boot(tester);
    app.switchTab('ask');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 450));

    final addBtn = find.byKey(const ValueKey('ask-add-btn'));
    expect(addBtn, findsOneWidget);
    final sendBtn = find.byKey(const ValueKey('ask-send-btn'));
    expect(sendBtn, findsOneWidget);
    GestureDetector sendTap() => tester.widget<GestureDetector>(sendBtn);

    final field = find.descendant(
        of: find.byType(PlainInput), matching: find.byType(TextField));
    // 大卡片输入框：多行文本顶部对齐
    expect(tester.widget<TextField>(field).textAlignVertical,
        TextAlignVertical.top);
    // 初始无内容：发送按钮置灰不可点
    expect(sendTap().onTap, isNull);

    await tester.enterText(field, '你好');
    await tester.pump(const Duration(milliseconds: 100));

    // 关键：全程没有点击空白处触发失焦，按钮也必须实时点亮
    expect(addBtn, findsOneWidget);
    expect(sendTap().onTap, isNotNull);
    expect(app.ask.input, '你好');

    // 清空文字后发送按钮恢复置灰
    await tester.enterText(field, '');
    await tester.pump(const Duration(milliseconds: 100));
    expect(addBtn, findsOneWidget);
    expect(sendTap().onTap, isNull);

    app.dispose();
  });

  testWidgets('助教 AI 讲题：逐字符输入时发送按钮灰/亮实时切换，无需失焦',
      (WidgetTester tester) async {
    final app = AppState();
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    app.goCorrect('single');
    app.startTutor();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('AI 讲题'), findsOneWidget);
    final field = find.descendant(
        of: find.byType(PlainInput), matching: find.byType(TextField));
    final send = find.bySemanticsLabel('发送');

    // 发送按钮的点击可用性由 GestureDetector.onTap 是否为 null 决定，
    // 它是 Semantics 的直接子节点，用 descendant 精确取。
    GestureDetector gdOf() => tester.widget<GestureDetector>(find.descendant(
        of: send, matching: find.byType(GestureDetector)));

    // 初始无内容：发送按钮存在但禁用
    expect(send, findsOneWidget);
    expect(gdOf().onTap, isNull);

    // 聚焦并逐字符输入，全程不点空白失焦
    await tester.tap(field);
    await tester.pump(const Duration(milliseconds: 80));
    for (final ch in ['为', '什', '么']) {
      await tester.enterText(field, app.single.input + ch);
      await tester.pump(const Duration(milliseconds: 50));
      expect(gdOf().onTap, isNotNull,
          reason: '输入「$ch」后发送按钮应立即可用，无需失焦');
    }
    expect(app.single.input, '为什么');

    // 清空后发送按钮恢复禁用
    await tester.enterText(field, '');
    await tester.pump(const Duration(milliseconds: 80));
    expect(gdOf().onTap, isNull);

    app.dispose();
  });
}
