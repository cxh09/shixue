import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('平板横屏：对话区左右留白也能拖动滚动列表', (tester) async {
    tester.view.physicalSize = const Size(1280 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    app.switchTab('ask');
    app.ask.messages = [
      for (var i = 0; i < 30; i++)
        ChatMsg(role: i.isEven ? 'user' : 'ai', text: '第 $i 条消息，用来撑高列表'),
    ];
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 树里同时挂着其它 tab 页的 ListView，取最外层第一个（答疑页消息列表）
    final list = find.byType(ListView).first;
    final rect = tester.getRect(list);
    expect(rect.width, greaterThan(1000), reason: '消息列表应铺满整屏');
    // 内容列限宽 720 居中，左右应存在留白
    expect(rect.width, greaterThan(720 + 100), reason: '消息列表应铺满整屏');

    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)).first,
    );
    final before = scrollable.position.pixels;

    // 列表初始停在底部，先在左侧留白区向下拖（往回滚）
    final start = Offset(rect.left + 30, rect.center.dy);
    expect(start.dx, lessThan(rect.left + (rect.width - 720) / 2),
        reason: '起点应落在左侧留白区');
    await tester.dragFrom(start, const Offset(0, 240));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final afterLeft = scrollable.position.pixels;
    expect(afterLeft, lessThan(before - 50),
        reason: '从左侧留白区拖动也应能滚动消息列表');

    // 右侧留白区同样可以拖动（向上拖，列表往前滚）
    await tester.dragFrom(
      Offset(rect.right - 30, rect.center.dy),
      const Offset(0, -240),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(scrollable.position.pixels, greaterThan(afterLeft + 50),
        reason: '从右侧留白区拖动也应能滚动消息列表');

    app.dispose();
  });
}
