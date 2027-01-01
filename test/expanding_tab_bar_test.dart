import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';

/// 底部「伸缩标签」栏：悬浮胶囊条 + 选中项展开为反色胶囊（图标+文字）、
/// 未选中收起为纯图标；点击未选中项仍能正常切换 Tab。
void main() {
  // 底部伸缩标签文字为 14 号字，借此与页面同名标题区分；
  // 未选中项文字收起为 0 宽但仍可被查找、点击
  Finder tabLabel(String label) => find.byWidgetPredicate(
      (w) => w is Text && w.data == label && w.style?.fontSize == 14.0);

  testWidgets('伸缩标签：选中项展开文字、未选中收起为 0 宽但仍可点击切换', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    // 胶囊条存在
    final bar = find.byKey(const ValueKey('root-bottom-bar'));
    expect(bar, findsOneWidget);
    expect(tabLabel('答疑'), findsOneWidget);
    expect(tabLabel('我的'), findsOneWidget);

    // 选中的「答疑」展开（宽度 > 0），未选中的「我的」收起为 0 宽
    final askW = tester.getSize(tabLabel('答疑')).width;
    final mineW = tester.getSize(tabLabel('我的')).width;
    expect(askW, greaterThan(20), reason: '选中项应展开显示文字');
    expect(mineW, 0, reason: '未选中项应收起为 0 宽（仅图标）');

    // 从左到右依次为 答疑/每日/应用/我的
    final x = (String label) => tester.getCenter(tabLabel(label)).dx;
    expect(x('答疑'), lessThan(x('每日')));
    expect(x('每日'), lessThan(x('应用')));
    expect(x('应用'), lessThan(x('我的')));

    // 点击收起状态的「应用」应正常切换到 correct
    await tester.tap(tabLabel('应用'));
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.tab, 'correct');
    await tester.pump(const Duration(milliseconds: 300));

    // 切换后「应用」展开、「答疑」收起
    expect(tester.getSize(tabLabel('应用')).width, greaterThan(20));
    expect(tester.getSize(tabLabel('答疑')).width, 0);

    // 再点「我的」切到 mine
    await tester.tap(tabLabel('我的'));
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.tab, 'mine');

    app.dispose();
  });

  testWidgets('底栏样式：有底部间距、无阴影、四个槽位固定等宽且切换不重排',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    final bar = find.byKey(const ValueKey('root-bottom-bar'));

    // 有底部间距：底栏总高 = 64 + kBottomGap(10) + 底部安全区（测试环境为 0）
    expect(tester.getSize(bar).height, 74);

    // 无阴影：底栏内任何 DecoratedBox 都不带 boxShadow
    final shadows = tester.widgetList<DecoratedBox>(find.descendant(
      of: bar,
      matching: find.byType(DecoratedBox),
    )).where((d) =>
        d.decoration is BoxDecoration &&
        (d.decoration as BoxDecoration).boxShadow != null &&
        (d.decoration as BoxDecoration).boxShadow!.isNotEmpty);
    expect(shadows, isEmpty, reason: '底栏不应有阴影');

    // 槽位宽度：四个槽位固定等宽（不再随选中态伸缩重排）
    final slotRect = (int i) => tester.getRect(find.byKey(ValueKey('tab-slot-$i')));
    final first = List.generate(4, (i) => slotRect(i));
    for (var i = 1; i < 4; i++) {
      expect(first[i].width, closeTo(first[0].width, 0.5),
          reason: '四个 tab 槽位应等宽');
      expect(first[i].left, closeTo(first[i - 1].right, 0.5),
          reason: '槽位应首尾相接、无重叠');
    }

    // 往右切换：槽位位置/宽度全程不变，选中椭圆单向滑到目标槽位
    final pill = find.byKey(const ValueKey('tab-active-pill'));
    await tester.tap(tabLabel('应用'), warnIfMissed: false);
    await tester.pump();
    var prevLeft = tester.getRect(pill).left;
    for (var f = 0; f < 24; f++) {
      await tester.pump(const Duration(milliseconds: 16));
      final left = tester.getRect(pill).left;
      expect(left, greaterThanOrEqualTo(prevLeft - 0.01),
          reason: '往右切换时选中椭圆不应出现反向回弹帧');
      prevLeft = left;
      for (var i = 0; i < 4; i++) {
        final r = slotRect(i);
        expect(r.left, closeTo(first[i].left, 0.01),
            reason: '切换过程中槽位不应挤动');
      }
    }
    expect(prevLeft, closeTo(first[2].left, 0.5),
        reason: '选中椭圆应停在目标槽位');

    app.dispose();
  });

  testWidgets('切换 tab 时唯一的选中椭圆平滑移动到目标位置', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    final pill = find.byKey(const ValueKey('tab-active-pill'));
    expect(pill, findsOneWidget, reason: '全栏只有一个选中椭圆');
    double pillLeft() => tester.getRect(pill).left;
    final startLeft = pillLeft();

    // 切到「应用」：椭圆从旧位置向右滑到目标位置
    await tester.tap(tabLabel('应用'), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final midLeft = pillLeft();
    await tester.pump(const Duration(milliseconds: 350));
    final endLeft = pillLeft();

    expect(endLeft, greaterThan(startLeft), reason: '椭圆应移动到右侧目标 tab');
    expect(midLeft, greaterThan(startLeft));
    expect(midLeft, lessThan(endLeft), reason: '椭圆移动应有中间过渡帧');
    expect(pill, findsOneWidget, reason: '切换过程仍是同一个椭圆实例');

    // 再切到「我的」：继续向右移动
    await tester.tap(tabLabel('我的'), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(pillLeft(), greaterThan(endLeft));
    expect(pill, findsOneWidget);

    app.dispose();
  });
}
