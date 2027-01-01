import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tdesign_flutter/tdesign_flutter.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/overlays.dart';
import 'package:shixue_ai/shell.dart';
import 'package:shixue_ai/state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('侧边栏动画：面板滑入 + 主页面同速平移，关闭后复位', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await app.init();
    });
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    final page = find.byType(RootTabs);
    expect(page, findsOneWidget);
    expect(find.byType(DrawerOverlay), findsOneWidget);
    // 关闭状态：抽屉内容不在树中，主页面没有偏移
    expect(find.byKey(const ValueKey('drawer-panel')), findsNothing);
    expect(tester.getTopLeft(page).dx, 0);

    final panelW = drawerPanelWidth(390); // 327.6
    final maxShift = panelW * kDrawerPageShiftRatio; // 327.6（与面板同宽、同速）

    // 打开：中途页面已在向右移动但尚未到终点
    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final mid = tester.getTopLeft(page).dx;
    expect(mid, greaterThan(20));
    expect(mid, lessThan(maxShift - 5));
    // 抽屉面板内容已在树中
    expect(find.byKey(const ValueKey('drawer-panel')), findsOneWidget);
    // 抽屉会话同列分为「置顶 / 最近」两段，不再重复底部 Tab 的置顶入口
    expect(find.byKey(const ValueKey('drawer-section-pinned')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-section-recent')), findsOneWidget);
    expect(find.text('自主答疑'), findsNothing);

    // 打开完成：页面停在「面板宽度 × 0.9」处（面板右缘压住页面左缘一小条）
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getTopLeft(page).dx, closeTo(maxShift, 0.5));
    // 页面被整体裁出屏幕右侧（宽度不变，仅平移）
    expect(tester.getSize(page).width, closeTo(390, 0.5));

    // 关闭：页面从左往右回位，结束后抽屉移除
    app.drawerOpen = false;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));
    final closing = tester.getTopLeft(page).dx;
    expect(closing, lessThan(maxShift));
    expect(closing, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getTopLeft(page).dx, 0);
    expect(find.byKey(const ValueKey('drawer-panel')), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  test('抽屉动画曲线与位移比例', () {
    // 打开曲线：起步快、尾巴长，且在 0/1 处端点正确、全程单调
    expect(easeDrawer(0), 0);
    expect(easeDrawer(1), closeTo(1, 1e-6));
    expect(easeDrawer(0.15), greaterThan(0.35));
    expect(easeDrawer(0.3), greaterThan(easeDrawer(0.15)));
    expect(easeDrawer(0.6), greaterThan(easeDrawer(0.3)));
    expect(easeDrawer(0.6), lessThan(1));
    // 关闭曲线（closing=true）：先快后慢收回——前半程快速落下，后半程缓慢贴回
    expect(easeDrawer(1, closing: true), closeTo(1, 1e-6));
    expect(easeDrawer(0, closing: true), closeTo(0, 1e-6));
    expect(easeDrawer(0.75, closing: true), lessThan(0.5));
    expect(
      easeDrawer(0.75, closing: true) - easeDrawer(0.5, closing: true),
      greaterThan(easeDrawer(0.25, closing: true) - easeDrawer(0, closing: true)),
    );
    expect(easeDrawer(1, closing: true), greaterThan(easeDrawer(0.75, closing: true)));
    expect(easeDrawer(0.75, closing: true), greaterThan(easeDrawer(0.5, closing: true)));
    expect(easeDrawer(0.5, closing: true), greaterThan(easeDrawer(0.25, closing: true)));
    expect(easeDrawer(0.25, closing: true), greaterThan(easeDrawer(0, closing: true)));
    // 主页面与面板 1:1 同速平移：位移量与面板宽度完全相等
    expect(kDrawerPageShiftRatio, 1.0);
    expect(drawerPanelWidth(390) * kDrawerPageShiftRatio, closeTo(drawerPanelWidth(390), 0.001));
    expect(drawerPanelWidth(390), closeTo(327.6, 0.01));
    expect(drawerPanelWidth(500), 340); // 大屏封顶
  });


  testWidgets('侧边栏可以跟手划出 / 划回，页面与面板同速移动', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await app.init();
    });
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    final page = find.byType(RootTabs);
    final panelW = drawerPanelWidth(390);
    final maxShift = panelW * kDrawerPageShiftRatio;

    // 从左侧起手向右拖：页面位移跟随手指，不直接跳满
    final g = await tester.startGesture(const Offset(60, 400));
    await tester.pump();
    await g.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 40));
    await g.moveBy(const Offset(120, 0));
    await tester.pump(const Duration(milliseconds: 40));
    final dragging = tester.getTopLeft(page).dx;
    expect(dragging, greaterThan(40));
    expect(dragging, lessThan(maxShift - 20));
    // 1:1 跟手：手势触发后第二次拖动 120px，页面位移与面板同步走满 120px
    expect(dragging, closeTo(120, 2));
    expect(find.byKey(const ValueKey('drawer-panel')), findsOneWidget);

    // 松手：位移过半直接吸附到打开位置
    await g.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.getTopLeft(page).dx, closeTo(maxShift, 0.5));
    expect(app.drawerOpen, isTrue);

    // 从右往左划回：中途跟手，松手回到关闭态
    final g2 = await tester.startGesture(const Offset(320, 400));
    await tester.pump();
    await g2.moveBy(const Offset(-60, 0));
    await tester.pump(const Duration(milliseconds: 40));
    await g2.moveBy(const Offset(-260, 0));
    await tester.pump(const Duration(milliseconds: 40));
    final back = tester.getTopLeft(page).dx;
    expect(back, greaterThan(0));
    expect(back, lessThan(maxShift - 20));
    await g2.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.getTopLeft(page).dx, 0);
    expect(app.drawerOpen, isFalse);
    expect(find.byKey(const ValueKey('drawer-panel')), findsNothing);

    // 助教页与答疑页判定一致：关闭状态下从右侧起手右滑同样拉出抽屉
    final g3 = await tester.startGesture(const Offset(210, 400));
    await tester.pump();
    await g3.moveBy(const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g3.moveBy(const Offset(140, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g3.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.drawerOpen, isTrue);
    expect(tester.getTopLeft(page).dx, greaterThan(0));

    // 关闭抽屉后切到「我的」：非对话区域仍保持左 30% 起手限制，从右侧右滑不误触发
    app.drawerOpen = false;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    app.switchTab('mine');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.dragFrom(const Offset(320, 400), const Offset(60, 0));
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.drawerOpen, isFalse);
    expect(tester.getTopLeft(page).dx, 0);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('提示使用 TDesign TMessage，顶部通栏展示', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    app.tip('示例已填入', 'success');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final toast = find.text('示例已填入');
    expect(toast, findsOneWidget);
    final message = find.byType(TMessage);
    expect(message, findsOneWidget);
    expect(tester.widget<TMessage>(message).status, TMessageStatus.success);
    // TDesign Message 顶部通栏：左右各留 16 边距，图标 + 文案左对齐
    final msg = tester.getRect(message);
    expect(msg.left, 16);
    expect(msg.right, 1264);
    expect(msg.top, closeTo(56, 1));
    final text = tester.getRect(toast);
    expect(text.left, greaterThan(msg.left + 30));
    expect(text.right, lessThan(msg.right));
    app.dispose();
  });

  testWidgets('抽屉内容随 Tab 切换：答疑=会话列表，批改=批改记录',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await app.init();
    });
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '你好'),
      ChatMsg(role: 'user', text: '导数怎么判断单调性？'),
      ChatMsg(role: 'ai', text: '先求导再看符号'),
    ];
    app.history = [
      HistoryEntry(
        kind: 'single',
        title: '单调性错题',
        time: DateTime.now().toIso8601String(),
        report: {'score': 6, 'fullScore': 12},
      ),
    ];
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    app.drawerOpen = true;
    app.touch();
    await tester.pump(const Duration(milliseconds: 500));
    final drawer = find.byKey(const ValueKey('drawer-panel'));
    expect(find.descendant(of: drawer, matching: find.byKey(const ValueKey('drawer-section-pinned'))), findsOneWidget);
    expect(find.descendant(of: drawer, matching: find.byKey(const ValueKey('drawer-section-recent'))), findsOneWidget);
    expect(find.descendant(of: drawer, matching: find.text('批改记录')), findsNothing);
    expect(find.descendant(of: drawer, matching: find.textContaining('导数怎么判断单调性')), findsWidgets);

    app.drawerOpen = false;
    app.touch();
    await tester.pump(const Duration(milliseconds: 400));
    app.switchTab('correct');
    await tester.pump(const Duration(milliseconds: 400));
    app.drawerOpen = true;
    app.touch();
    await tester.pump(const Duration(milliseconds: 500));
    final drawer2 = find.byKey(const ValueKey('drawer-panel'));
    expect(find.descendant(of: drawer2, matching: find.text('批改记录')), findsOneWidget);
    expect(find.descendant(of: drawer2, matching: find.byKey(const ValueKey('drawer-section-pinned'))), findsNothing);
    expect(find.descendant(of: drawer2, matching: find.byKey(const ValueKey('drawer-section-recent'))), findsNothing);
    expect(find.descendant(of: drawer2, matching: find.textContaining('单调性错题')), findsWidgets);
    app.dispose();
  });

  testWidgets('侧边栏阴影：随打开进度从浅到深（拖动跟手、全开最深）', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await app.init();
    });
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    // 找面板投影：实现为「常量阴影（50% 黑）+ Opacity 随进度淡入」，
    // 阴影本身不再随进度重建（避免拖动时每帧重绘 50px 高斯模糊），
    // 因此这里断言 Opacity 的 alpha 跟随打开进度变化。
    ({double? opacity, double? shadowAlpha}) shadowState() {
      final finder = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).boxShadow != null &&
            (w.decoration as BoxDecoration).boxShadow!.isNotEmpty &&
            (w.decoration as BoxDecoration).boxShadow!.first.blurRadius == 50,
      );
      if (finder.evaluate().isEmpty) return (opacity: null, shadowAlpha: null);
      final d = tester.widget<DecoratedBox>(finder.first).decoration
          as BoxDecoration;
      final shadowAlpha = d.boxShadow!.first.color.a;
      // 向上找包裹阴影的 Opacity
      double? opacity;
      Opacity? op = tester.element(finder.first).findAncestorWidgetOfExactType<Opacity>();
      if (op != null) opacity = op.opacity;
      return (opacity: opacity, shadowAlpha: shadowAlpha);
    }

    // 刚开始打开：阴影很浅（< 0.5）
    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final early = shadowState();
    expect(early.shadowAlpha, isNotNull, reason: '打开中应有面板投影');
    expect(early.shadowAlpha, closeTo(0.5, 0.01), reason: '阴影本体为常量 50% 黑');
    final earlyOp = early.opacity;
    expect(earlyOp, isNotNull, reason: '阴影应包在 Opacity 里随进度淡入');
    expect(earlyOp!, lessThan(0.9), reason: '刚拉开时阴影应浅于全开');

    // 全开：阴影最深（Opacity = 1）
    await tester.pump(const Duration(milliseconds: 700));
    final full = shadowState();
    expect(full.opacity, closeTo(1.0, 0.01), reason: '全开时阴影最深');

    // 拖动/关闭中段：阴影随进度变浅但不为 0（关闭时长 280ms，取 100ms 处）
    app.drawerOpen = false;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final mid = shadowState();
    expect(mid.opacity, isNotNull);
    expect(mid.opacity!, greaterThan(0.03), reason: '关闭中段阴影仍存在');
    expect(mid.opacity, lessThan(0.99), reason: '关闭中段阴影比全开浅');
    app.dispose();
  });
}
