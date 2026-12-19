import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  testWidgets('点击输入框外部立即释放焦点', (WidgetTester tester) async {
    tester.binding.window.physicalSizeTestValue = const Size(390 * 3, 844 * 3);
    tester.binding.window.devicePixelRatioTestValue = 3.0;
    addTearDown(() {
      tester.binding.window.clearPhysicalSizeTestValue();
      tester.binding.window.clearDevicePixelRatioTestValue();
    });

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    // 进入单题输入页（页面内有多个 MTextArea）
    app.goCorrect('single');
    await tester.pump(const Duration(milliseconds: 450));
    final fields = find.descendant(of: find.byType(MTextArea), matching: find.byType(TextField));
    expect(fields, findsWidgets);

    // 聚焦第一个输入框并输入
    await tester.ensureVisible(fields.first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(fields.first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(fields.first, '测试内容');
    await tester.pump(const Duration(milliseconds: 100));
    final node = FocusManager.instance.primaryFocus;
    expect(node, isNotNull);
    expect(node!.hasFocus, isTrue);

    // 从第一个输入框直接点第二个输入框：焦点应转移到第二个，而不是被清空后跳回原处
    await tester.ensureVisible(fields.at(1));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(fields.at(1));
    await tester.pump(const Duration(milliseconds: 100));
    final node2 = FocusManager.instance.primaryFocus;
    expect(node2, isNotNull);
    expect(node2!.hasFocus, isTrue);
    expect(node2 != node, isTrue);
    expect(node.hasFocus, isFalse);
    expect(tester.takeException(), isNull);

    // 点击页面空白处（标题栏区域）应立刻失焦
    await tester.tapAt(const Offset(195, 28));
    await tester.pump(const Duration(milliseconds: 100));
    expect(node2.hasFocus, isFalse);
    expect(tester.takeException(), isNull);

    // 切到答疑页：输入框聚焦后点其它按钮也应失焦
    app.switchTab('ask');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    final askInput = find.descendant(of: find.byType(PlainInput), matching: find.byType(TextField));
    await tester.tap(askInput);
    await tester.pump(const Duration(milliseconds: 100));
    final askNode = FocusManager.instance.primaryFocus;
    expect(askNode, isNotNull);
    expect(askNode!.hasFocus, isTrue);
    await tester.tapAt(const Offset(195, 560));
    await tester.pump(const Duration(milliseconds: 100));
    expect(askNode.hasFocus, isFalse);
    expect(tester.takeException(), isNull);

    // 清理定时器（toast 等）
    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
