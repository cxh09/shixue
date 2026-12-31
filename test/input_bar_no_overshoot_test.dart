import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  testWidgets('系统键盘弹出与收起全程输入框位置严格单调，不越过边界再跳回', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    // 大卡片输入框：输入区下方还有工具栏，这里取整张卡片底边（发送按钮底边）
    double inputBottom() =>
        tester.getBottomLeft(find.byKey(const ValueKey('ask-send-btn'))).dy;

    final restBottom = inputBottom();

    // 模拟系统键盘以慢起曲线（easeInCubic）弹出 310 逻辑像素：
    // 旧实现底栏按 easeOutCubic 快速收起，二者叠加会让输入框先向下掉再猛升。
    const kFullLogical = 310.0;
    const steps = 18;
    var prevY = restBottom;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      final k = kFullLogical * Curves.easeInCubic.transform(t);
      tester.view.viewInsets = FakeViewPadding(bottom: k * 2);
      await tester.pump(const Duration(milliseconds: 16));
      final y = inputBottom();
      expect(
        y,
        lessThanOrEqualTo(prevY + 0.01),
        reason: '键盘弹出第 $i 帧输入框向下越过边界回退：$y > $prevY',
      );
      prevY = y;
    }
    await tester.pump(const Duration(milliseconds: 120));
    final openBottom = inputBottom();
    // 键盘完全展开后输入框直接贴在键盘上沿（底部仅保留约 10px 内边距，无残留底栏空隙）
    final kbTop = 844.0 - kFullLogical;
    expect(openBottom, lessThanOrEqualTo(kbTop));
    expect(kbTop - openBottom, lessThan(28.0));

    // 模拟系统键盘以先快后慢曲线（easeOutCubic）收起：
    // 旧实现底栏展开速度与新键盘 inset 不同步，输入框会先向上冲过落点再回落。
    prevY = openBottom;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      final k = kFullLogical * (1 - Curves.easeOutCubic.transform(t));
      tester.view.viewInsets = FakeViewPadding(bottom: k * 2);
      await tester.pump(const Duration(milliseconds: 16));
      final y = inputBottom();
      expect(
        y,
        greaterThanOrEqualTo(prevY - 0.01),
        reason: '键盘收起第 $i 帧输入框向上冲过边界回弹：$y < $prevY',
      );
      prevY = y;
    }
    tester.view.viewInsets = const FakeViewPadding(bottom: 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect((inputBottom() - restBottom).abs(), lessThan(0.5));

    app.dispose();
  });

  testWidgets('加号面板展开与收起全程输入框位置严格单调无尾抖', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    double inputBottom() =>
        tester.getBottomLeft(find.byType(PlainInput).first).dy;
    final restBottom = inputBottom();

    // 点开输入框右侧「+」展开图片面板，底栏同步收起
    await tester.tap(find.byKey(const ValueKey('ask-add-btn')));
    var prevY = restBottom;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final y = inputBottom();
      expect(y, lessThanOrEqualTo(prevY + 0.01), reason: '面板展开第 $i 帧输入框回弹');
      prevY = y;
    }

    // 收起加号面板，输入框回到原高度，单调向下无过冲
    await tester.tap(find.byKey(const ValueKey('ask-add-btn')));
    prevY = prevY;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final y = inputBottom();
      expect(y, greaterThanOrEqualTo(prevY - 0.01), reason: '面板收起第 $i 帧输入框过冲');
      prevY = y;
    }
    expect((inputBottom() - restBottom).abs(), lessThan(0.5));

    app.dispose();
  });

  testWidgets('内置输入法弹出与收起（含中途反向）输入框位置严格单调不跳变', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    app.settings.imeEnabled = true;
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));
    app.touch();
    await tester.pump(const Duration(milliseconds: 100));

    double inputBottom() =>
        tester.getBottomLeft(find.byType(PlainInput).first).dy;

    // 聚焦输入框触发内置输入法展开
    await tester.tap(find.byType(PlainInput).first);
    await tester.pump(const Duration(milliseconds: 16));
    expect(app.ime.visible, isTrue);

    var prevY = inputBottom();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final y = inputBottom();
      expect(y, lessThanOrEqualTo(prevY + 0.01), reason: '内置键盘展开第 $i 帧回退');
      prevY = y;
    }
    // 中途立刻收起：第一帧必须连续（无跳变），随后单调回落
    app.ime.hide();
    await tester.pump(const Duration(milliseconds: 16));
    final yAtReverse = inputBottom();
    expect((yAtReverse - prevY).abs(), lessThan(20.0), reason: '中途反向瞬间跳变过大');
    prevY = yAtReverse;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final y = inputBottom();
      expect(y, greaterThanOrEqualTo(prevY - 0.01), reason: '内置键盘收起第 $i 帧过冲');
      prevY = y;
    }
    // 再次完整展开到顶，确认贴键盘上沿且无过冲
    app.ime.hide();
    await tester.pump(const Duration(milliseconds: 300));
    final restY = inputBottom();
    await tester.tap(find.byType(PlainInput).first);
    await tester.pump(const Duration(milliseconds: 16));
    prevY = inputBottom();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final y = inputBottom();
      expect(y, lessThanOrEqualTo(prevY + 0.01), reason: '二次展开第 $i 帧回弹');
      prevY = y;
    }
    expect(inputBottom(), lessThan(restY));

    app.dispose();
  });
}
