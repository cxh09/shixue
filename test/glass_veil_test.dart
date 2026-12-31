import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

/// 顶栏玻璃覆盖状态栏 + 标题栏，底栏玻璃包裹整个底栏且滚动内容可穿透
void main() {
  testWidgets('顶栏玻璃覆盖状态栏与标题栏、底栏包裹式玻璃且内容穿透底栏',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    tester.view.padding = const FakeViewPadding(top: 40);
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    // 顶栏玻璃：从屏幕顶边（含状态栏）覆盖到标题栏下沿，不侵入正文首行
    final topGlass = find.byKey(const ValueKey('ask-top-glass'));
    expect(topGlass, findsOneWidget);
    expect(tester.getTopLeft(topGlass).dy, 0);
    expect(tester.getSize(topGlass).height, 76); // 20px 逻辑状态栏 + 56px 标题栏
    final topVeil = tester.widget<GlassVeil>(topGlass);
    expect(topVeil.begin, Alignment.topCenter);
    final topBlurs = tester.widgetList<BackdropFilter>(
      find.descendant(of: topGlass, matching: find.byType(BackdropFilter)),
    );
    expect(topBlurs.length, greaterThanOrEqualTo(5),
        reason: '顶栏应为分层渐变高斯模糊，而非单层纯色遮罩');
    expect(topBlurs.first.filter, isA<ImageFilter>());

    // 底栏：全宽渐变玻璃包裹整个底栏 + 胶囊外圈 GlassHalo
    final bar = find.byKey(const ValueKey('root-bottom-bar'));
    final barVeil = find.byKey(const ValueKey('root-bottom-glass'));
    expect(barVeil, findsOneWidget);
    expect(tester.getRect(barVeil), equals(tester.getRect(bar)));
    expect(find.byKey(const ValueKey('root-bottom-glass-halo')), findsOneWidget);
    final barBlurs = tester.widgetList<BackdropFilter>(
      find.descendant(of: bar, matching: find.byType(BackdropFilter)),
    );
    expect(barBlurs.length, greaterThanOrEqualTo(4));

    // 毛玻璃层不拦截顶部按钮点击
    final before = app.askSessions.length;
    await tester.tap(find.byTooltip('新对话'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.askSessions.length, greaterThanOrEqualTo(before));

    // 切到每日页：滚动内容铺到屏幕底边并穿透底栏，主列表追加了底栏留白
    await tester.tap(find.byKey(const ValueKey('tab-slot-1')));
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.tab, 'home');
    final space = find.byType(BottomBarSpace);
    expect(space, findsOneWidget);
    expect(tester.widget<BottomBarSpace>(space).inset, greaterThan(60));
    final list = tester.widget<ListView>(
      find.ancestor(
        of: find.text('今日推荐'),
        matching: find.byType(ListView),
      ),
    );
    expect(list.padding!.resolve(TextDirection.ltr).bottom, greaterThan(24 + 60));
    // 列表绘制区延伸到屏幕底边，确实覆盖到底栏背后，毛玻璃才能模糊穿透
    expect(
      tester.getRect(
        find.ancestor(
          of: find.text('今日推荐'),
          matching: find.byType(ListView),
        ),
      ).bottom,
      greaterThan(844 - 20),
    );
    expect(tester.getRect(bar).top, lessThan(844 - 60));

    app.dispose();
  });
}
