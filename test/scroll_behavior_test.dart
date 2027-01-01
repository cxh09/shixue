import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/overlays.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/tabs/mine.dart';
import 'package:shixue_ai/theme.dart';

bool _hasPhysics<T extends ScrollPhysics>(ScrollPhysics physics) {
  ScrollPhysics? cur = physics;
  while (cur != null) {
    if (cur is T) return true;
    cur = cur.parent;
  }
  return false;
}

Future<AppState> _boot(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final app = AppState();
  await tester.pumpWidget(ShixueApp(app));
  await tester.pump(const Duration(milliseconds: 350));
  return app;
}

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets('除底部弹层外：页面滚动使用 iOS 回弹并移除 Android 边缘拉伸',
      (WidgetTester tester) async {
    final app = await _boot(tester);
    final material = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(material.scrollBehavior, isA<AppScrollBehavior>());
    final behavior = material.scrollBehavior!;
    final ctx = tester.element(find.byType(MineTab, skipOffstage: false));
    expect(behavior.getScrollPhysics(ctx), isA<BouncingScrollPhysics>());
    // 不再叠加 Android 的拉伸/荧光边缘提示
    final child = const SizedBox.shrink();
    final wrapped = behavior.buildOverscrollIndicator(
      ctx,
      child,
      const ScrollableDetails(direction: AxisDirection.down),
    );
    expect(identical(wrapped, child), isTrue);

    await tester.tap(find.text('我的').last);
    await tester.pump(const Duration(milliseconds: 300));

    final mine = find.byType(MineTab);
    final scrollable = find.descendant(of: mine, matching: find.byType(Scrollable)).first;
    final state = tester.state<ScrollableState>(scrollable);
    expect(_hasPhysics<BouncingScrollPhysics>(state.position.physics), isTrue);

    // 位于顶部继续下拉：允许越界回弹（pixels < 0），松手回到顶部
    final gesture = await tester.startGesture(tester.getCenter(scrollable));
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 80));
    await tester.pump();
    expect(state.position.pixels, lessThan(0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(state.position.pixels, closeTo(0, 0.01));

    // 设置子页面（非底部弹层）同样使用回弹
    app.openSheet('profile');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    final pageScrollable = find.descendant(
      of: find.byType(Scaffold).last,
      matching: find.byType(Scrollable),
    );
    expect(
      _hasPhysics<BouncingScrollPhysics>(
          tester.state<ScrollableState>(pageScrollable.first).position.physics),
      isTrue,
    );
    app.dispose();
  });

  testWidgets('底部弹层内部保持夹紧滚动，不启用回弹', (WidgetTester tester) async {
    final app = await _boot(tester);
    app.goCorrect('single');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    // 点当前模式打开底部选择面板
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '单题答疑' && w.style?.fontSize == 16));
    await tester.pumpAndSettle();
    final sheetCtx =
        tester.element(find.byKey(const ValueKey('choice-sheet-confirm')));
    final sheetPhysics =
        ScrollConfiguration.of(sheetCtx).getScrollPhysics(sheetCtx);
    expect(_hasPhysics<ClampingScrollPhysics>(sheetPhysics), isTrue);
    expect(_hasPhysics<BouncingScrollPhysics>(sheetPhysics), isFalse);
    // 弹层外仍是回弹
    final pageCtx = tester.element(find.byType(Navigator).first);
    expect(ScrollConfiguration.of(pageCtx).getScrollPhysics(pageCtx),
        isA<BouncingScrollPhysics>());

    await tester.tap(find.byKey(const ValueKey('choice-sheet-close')));
    await tester.pumpAndSettle();
    app.dispose();
  });

  testWidgets('底部弹层滚动行为：越界拖动停在边界，不产生回弹位移',
      (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      scrollBehavior: const AppScrollBehavior(),
      home: Scaffold(
        body: ScrollConfiguration(
          behavior: const SheetScrollBehavior(),
          child: ListView.builder(
            itemCount: 30,
            itemBuilder: (_, i) => SizedBox(height: 48, child: Text('行 $i')),
          ),
        ),
      ),
    ));
    await tester.pump();
    final scrollable = find.byType(Scrollable).first;
    final state = tester.state<ScrollableState>(scrollable);
    expect(_hasPhysics<ClampingScrollPhysics>(state.position.physics), isTrue);
    expect(_hasPhysics<BouncingScrollPhysics>(state.position.physics), isFalse);

    // 先确认列表可以正常滚动
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(state.position.pixels, greaterThan(0));

    // 回到顶部后继续下拉：被边界夹紧，不产生越界位移
    state.position.jumpTo(0);
    await tester.pump();
    final gesture = await tester.startGesture(tester.getCenter(find.byType(ListView)));
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 80));
    await tester.pump();
    expect(state.position.pixels, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(state.position.pixels, 0);
  });

  testWidgets('桌面端设置页使用夹紧滚动：触控板滑动不会越界回弹卡回底部',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    app.openSheet('settings');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    final pageScrollable = find.descendant(
      of: find.byType(SheetPage),
      matching: find.byType(Scrollable),
    ).first;
    final state = tester.state<ScrollableState>(pageScrollable);
    final pos = state.position;
    expect(_hasPhysics<ClampingScrollPhysics>(pos.physics), isTrue);
    expect(_hasPhysics<BouncingScrollPhysics>(pos.physics), isFalse);
    expect(pos.maxScrollExtent, greaterThan(0));

    // 在底部继续大幅上划：始终夹紧在底部，不产生越界拉伸与回弹
    final center = tester.getCenter(pageScrollable);
    final g = await tester.startGesture(center);
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(0, -50));
      await tester.pump(const Duration(milliseconds: 16));
      expect(pos.pixels, lessThanOrEqualTo(pos.maxScrollExtent + 0.01));
      expect(pos.pixels, greaterThanOrEqualTo(0));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(pos.pixels, closeTo(pos.maxScrollExtent, 0.5));

    // 从底部反向滑动：可以直接离开底部，不会被拽回
    final g2 = await tester.startGesture(center);
    for (var i = 0; i < 4; i++) {
      await g2.moveBy(const Offset(0, 25));
      await tester.pump(const Duration(milliseconds: 16));
      expect(pos.pixels, lessThan(pos.maxScrollExtent));
    }
    await g2.up();
    await tester.pumpAndSettle();
    expect(pos.pixels, lessThan(pos.maxScrollExtent - 10));
    app.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
