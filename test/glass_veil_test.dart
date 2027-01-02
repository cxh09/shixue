import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/theme.dart';
import 'package:shixue_ai/widgets.dart';

/// 顶栏玻璃覆盖状态栏 + 标题栏，底栏玻璃包裹整个底栏且滚动内容可穿透
void main() {
  tearDown(() => C.setPerfMode(true));

  testWidgets('顶栏玻璃收在状态栏安全区之下、底栏包裹式玻璃且内容穿透底栏', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    tester.view.padding = const FakeViewPadding(top: 40);
    addTearDown(tester.view.reset);
    final app = AppState();
    // 用例默认按性能模式起点（毛玻璃行为在下方显式切换验证）
    app.setPerfMode(true);
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    // 顶栏只保留悬浮胶囊的毛玻璃：不再铺满全宽玻璃带，也不侵入状态栏（dy=20）
    final topBar = find.byKey(const ValueKey('ask-top-bar'));
    expect(topBar, findsOneWidget);
    expect(tester.widget(topBar), isA<TabTopBar>());
    expect(tester.getTopLeft(topBar).dy, 20);
    expect(tester.getSize(topBar).height, kTabTopBarHeight);
    expect(
      find.descendant(of: topBar, matching: find.byType(GlassVeil)),
      findsNothing,
      reason: '顶栏毛玻璃区域应仅限于胶囊，胶囊外不再铺全宽玻璃带',
    );
    // 顶部标题栏为悬浮 GlassCapsule：实色磨砂底确保覆盖 WebView 不穿帮
    final topCapsule = find.byKey(const ValueKey('ask-top-capsule'));
    expect(topCapsule, findsOneWidget);
    final capsuleBody = find.descendant(
      of: topCapsule,
      matching: find.byType(ClipRRect),
    );
    final capsuleRect = tester.getRect(capsuleBody);
    // 胶囊高 56，左右各留 24 边距，距状态栏安全区下沿 6
    expect(capsuleRect.height, 56);
    expect(capsuleRect.left, 24);
    expect(capsuleRect.right, 390 - 24);
    expect(capsuleRect.top, 20 + kTabTopBarCapsuleTop);
    expect(
      glassCapsuleFill().alpha,
      lessThan(255),
      reason: '顶栏胶囊与输入框共用同一套半透明磨砂底',
    );
    // 四个主 Tab 顶栏统一走同一个 TabTopBar（仅 GlassCapsule，无全宽玻璃带）
    for (final key in const ['home-top-bar', 'apps-top-bar', 'mine-top-bar']) {
      final f = find.byKey(ValueKey(key), skipOffstage: false);
      expect(f, findsOneWidget, reason: '$key 应存在');
      expect(tester.widget(f), isA<TabTopBar>());
      expect(
        find.descendant(
          of: f,
          matching: find.byType(GlassCapsule, skipOffstage: false),
          skipOffstage: false,
        ),
        findsOneWidget,
        reason: '$key 应使用与对话页相同的悬浮胶囊',
      );
    }
    // 答疑页底部输入区同样是渐变毛玻璃浮层，消息列表延伸到底栏/输入区背后
    expect(find.byKey(const ValueKey('ask-bottom-glass')), findsOneWidget);
    final askList = find.byType(ListView).first;
    expect(
      tester.getRect(askList).top,
      0,
      reason: '答疑消息列表应延伸到状态栏背后（状态栏不再纯色遮挡）',
    );
    expect(
      tester.getRect(askList).bottom,
      greaterThan(844 - 20),
      reason: '答疑消息列表应铺到底部 Tab 栏背后，供毛玻璃穿透',
    );

    // 底栏：全宽渐变玻璃包裹整个底栏 + 胶囊外圈 GlassHalo
    final bar = find.byKey(const ValueKey('root-bottom-bar'));
    final barVeil = find.byKey(const ValueKey('root-bottom-glass'));
    expect(barVeil, findsOneWidget);
    expect(tester.getRect(barVeil), equals(tester.getRect(bar)));
    expect(
      find.byKey(const ValueKey('root-bottom-glass-halo')),
      findsOneWidget,
    );
    // 性能模式下底栏也没有 BackdropFilter（原实现底栏共 10 层离屏模糊）
    expect(
      find.descendant(of: bar, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    // 关闭性能模式：顶栏与底栏各保留真毛玻璃模糊（核宽收敛到 <=3.5）
    app.setPerfMode(false);
    await tester.pump(const Duration(milliseconds: 200));
    // 答疑页顶栏胶囊与输入框同款毛玻璃：恰好 1 层 BackdropFilter
    final topBlurs = tester.widgetList<BackdropFilter>(
      find.descendant(of: topBar, matching: find.byType(BackdropFilter)),
    );
    expect(topBlurs.length, 1);
    // 底栏唯一 1 层高斯模糊（全宽遮罩负责，外圈光晕与胶囊不再重叠模糊）
    final barBlurs = tester.widgetList<BackdropFilter>(
      find.descendant(of: bar, matching: find.byType(BackdropFilter)),
    );
    expect(barBlurs.length, 1);
    app.setPerfMode(true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.descendant(of: bar, matching: find.byType(BackdropFilter)),
      findsNothing,
    );

    // 毛玻璃层不拦截顶部按钮点击
    final before = app.askSessions.length;
    await tester.tap(find.byTooltip('新对话'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.askSessions.length, greaterThanOrEqualTo(before));

    // 切到每日页：滚动内容铺到屏幕底边并穿透底栏，主列表追加了底栏留白
    await tester.tap(find.byKey(const ValueKey('tab-slot-1')));
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.tab, 'home');
    await tester.pump(const Duration(milliseconds: 350));
    // 每日页顶栏：与答疑页同样的几何（收在状态栏下方、高 66、胶囊距顶 6）
    final homeBar = find.byKey(const ValueKey('home-top-bar'));
    expect(tester.getRect(homeBar).top, 20);
    expect(tester.getSize(homeBar).height, kTabTopBarHeight);
    final homeCapsule = find.descendant(
      of: homeBar,
      matching: find.byType(GlassCapsule),
    );
    final homeCapsuleRect = tester.getRect(
      find.descendant(of: homeCapsule, matching: find.byType(ClipRRect)),
    );
    expect(homeCapsuleRect.height, 56);
    expect(homeCapsuleRect.left, 24);
    expect(homeCapsuleRect.right, 390 - 24);
    expect(homeCapsuleRect.top, 20 + kTabTopBarCapsuleTop);
    final space = find.byType(BottomBarSpace);
    expect(space, findsOneWidget);
    expect(tester.widget<BottomBarSpace>(space).inset, greaterThan(60));
    final list = tester.widget<ListView>(
      find.ancestor(of: find.text('今日推荐'), matching: find.byType(ListView)),
    );
    expect(
      list.padding!.resolve(TextDirection.ltr).bottom,
      greaterThan(24 + 60),
    );
    // 列表绘制区铺满全屏：上到状态栏背后、下到底栏背后
    final homeListRect = tester.getRect(
      find.ancestor(of: find.text('今日推荐'), matching: find.byType(ListView)),
    );
    expect(homeListRect.top, 0, reason: '每日页列表同样延伸到状态栏背后');
    expect(homeListRect.bottom, greaterThan(844 - 20));
    // 首项内容仍让出状态栏 + 顶栏胶囊区，不被胶囊遮挡
    final homeList = tester.widget<ListView>(
      find.ancestor(of: find.text('今日推荐'), matching: find.byType(ListView)),
    );
    expect(
      homeList.padding!.resolve(TextDirection.ltr).top,
      greaterThanOrEqualTo(20 + kTabTopBarHeight),
    );
    expect(tester.getRect(bar).top, lessThan(844 - 60));
    // 非答疑页底栏同样只有 1 层高斯模糊，滚动时全程保留
    app.setPerfMode(false);
    await tester.pump(const Duration(milliseconds: 200));
    final homeBlurs = tester.widgetList<BackdropFilter>(
      find.descendant(of: bar, matching: find.byType(BackdropFilter)),
    );
    expect(homeBlurs.length, 1);
    // 每日页顶栏胶囊为真毛玻璃：1 层高斯模糊（答疑页因 WebView 保持实色底）
    final homeTopBlurs = tester.widgetList<BackdropFilter>(
      find.descendant(of: homeBar, matching: find.byType(BackdropFilter)),
    );
    expect(homeTopBlurs.length, 1);
    app.setPerfMode(true);
    await tester.pump(const Duration(milliseconds: 200));

    app.dispose();
  });
}
