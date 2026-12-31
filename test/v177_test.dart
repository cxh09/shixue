import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/dev.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/md.dart';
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

  // 底部 tab 伸缩标签文字为 14 号字，借此与顶部同名标题区分
  // （未选中项文字收起为 0 宽但仍可被查找、点击）
  Finder tabText(String label) => find.byWidgetPredicate((w) =>
      w is Text && w.data == label && w.style?.fontSize == 14.0);

  testWidgets('底部导航从左到右为 答疑/每日/应用/我的，且显示「应用」',
      (WidgetTester tester) async {
    final app = await boot(tester);

    expect(tabText('答疑'), findsOneWidget);
    expect(tabText('每日'), findsOneWidget);
    expect(tabText('应用'), findsOneWidget);
    expect(tabText('批改'), findsNothing);
    expect(tabText('助教'), findsNothing);

    final askX = tester.getCenter(tabText('答疑')).dx;
    final dailyX = tester.getCenter(tabText('每日')).dx;
    final tutorX = tester.getCenter(tabText('应用')).dx;
    final mineX = tester.getCenter(tabText('我的')).dx;
    expect(askX, lessThan(dailyX));
    expect(dailyX, lessThan(tutorX));
    expect(tutorX, lessThan(mineX));

    // 点击第二项「每日」应切到 home，第三项「应用」应切到 correct
    await tester.tap(tabText('每日'));
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.tab, 'home');
    await tester.tap(tabText('应用'));
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.tab, 'correct');

    app.dispose();
  });

  testWidgets('FPS 浮层：开启后持续刷新且不卡死，页面仍可正常交互',
      (WidgetTester tester) async {
    final app = await boot(tester);
    app.toggleDevMode(value: true);
    app.toggleDevFps();
    expect(app.devFps, isTrue);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(DevFpsOverlay), findsOneWidget);

    // 连续推进多帧：旧实现会因回调指数翻倍而卡死/抛错，新实现保持流畅
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.takeException(), isNull);
    expect(find.byType(DevFpsOverlay), findsOneWidget);

    // 浮层开启状态下仍能点击切换 Tab（验证画面没有被卡住）
    await tester.tap(tabText('答疑'));
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.tab, 'ask');

    // 关闭浮层后从树中移除
    app.toggleDevFps();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(DevFpsOverlay), findsNothing);

    app.dispose();
  });

  testWidgets('MdText typing：光标 ▌ 存在，且随 ticker 明灭',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: AppState(),
        child: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: MdText('正在输出内容', typing: true),
          ),
        ),
      ),
    ));
    await tester.pump();
    String plain() => tester.allWidgets
        .whereType<RichText>()
        .map((w) => w.text.toPlainText())
        .join();
    // 初始帧光标可见
    expect(plain().contains('▌'), isTrue);
    // 推进到光标熄灭区间（>550ms）
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
    expect(plain().contains('▌'), isFalse);
    // 再推进到下一个明亮区间
    await tester.pump(const Duration(milliseconds: 400));
    expect(plain().contains('▌'), isTrue);
  });
}
