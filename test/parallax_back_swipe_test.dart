import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/overlays.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/transitions.dart';

/// 多帧推进：避免单次 pump(700ms) 让「本帧刚 push 的动画」停在动画起点。
Future<void> advance(WidgetTester tester, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  group('视差侧滑返回', () {
    testWidgets('左边缘右滑：当前页 1:1 跟手，底层旧页 0.3× 视差同步且从暗变亮', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final mutablePages = <Page<void>>[
        const ParallaxBackPage<void>(
          key: ValueKey('p0'),
          child: ColoredBox(key: ValueKey('box0'), color: Colors.white),
        ),
        const ParallaxBackPage<void>(
          key: ValueKey('p1'),
          child: ColoredBox(key: ValueKey('box1'), color: Colors.blue),
        ),
      ];
      var poppedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Navigator(
                pages: List<Page<void>>.of(mutablePages),
                onPopPage: (route, result) {
                  if (!route.didPop(result)) return false;
                  setState(() {
                    mutablePages.removeLast();
                    poppedCount++;
                  });
                  return true;
                },
              );
            },
          ),
        ),
      );
      await advance(tester);

      final box0 = find.byKey(const ValueKey('box0'), skipOffstage: false);
      final box1 = find.byKey(const ValueKey('box1'), skipOffstage: false);
      expect(box1, findsOneWidget);

      final g = await tester.startGesture(const Offset(8, 400));
      // 先跨过 touch slop 触发拖拽（底层旧页随之解除遮挡开始布局）
      await g.moveBy(
        const Offset(40, 0),
        timeStamp: const Duration(milliseconds: 60),
      );
      await tester.pump(const Duration(milliseconds: 16));

      final base0 = tester.getTopLeft(box0).dx;
      final base1 = tester.getTopLeft(box1).dx;

      // 再向右拖 120px，检查纯增量：当前页 120、底层旧页 36（120 × 0.3）
      await g.moveBy(
        const Offset(120, 0),
        timeStamp: const Duration(milliseconds: 160),
      );
      await tester.pump(const Duration(milliseconds: 16));

      final d1 = tester.getTopLeft(box1).dx - base1;
      final d0 = tester.getTopLeft(box0).dx - base0;
      expect(d1, closeTo(120, 1.0), reason: '当前页必须与手指 1:1 跟手');
      expect(d0, closeTo(36, 1.0), reason: '底层旧页必须以 0.3× 视差同步回位');
      expect(base0, lessThan(0), reason: '底层旧页被覆盖时应偏左显示视差');

      // 底层压暗蒙层透明度应随露出减少（从暗变亮）
      final scrimFinder = find.byWidgetPredicate(
        (w) =>
            w is ColoredBox &&
            w.color.a > 0.02 &&
            w.color.a <
                ParallaxBackPageTransitionsBuilder.kMaxDimOpacity - 0.01,
      );
      expect(scrimFinder, findsWidgets);

      // 继续滑过一半后松手 -> 返回底层页
      await g.moveBy(
        const Offset(200, 0),
        timeStamp: const Duration(milliseconds: 260),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await g.up(timeStamp: const Duration(milliseconds: 300));
      await advance(tester);

      expect(poppedCount, 1);
      expect(box1, findsNothing);
      expect(tester.getTopLeft(box0).dx, closeTo(0, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('慢速拖不到一半松手：回弹不返回，位置恢复 1:1', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            pages: const [
              ParallaxBackPage<void>(
                key: ValueKey('p0'),
                child: ColoredBox(key: ValueKey('box0'), color: Colors.white),
              ),
              ParallaxBackPage<void>(
                key: ValueKey('p1'),
                child: ColoredBox(key: ValueKey('box1'), color: Colors.blue),
              ),
            ],
            onPopPage: (route, result) => route.didPop(result),
          ),
        ),
      );
      await advance(tester);

      final box1 = find.byKey(const ValueKey('box1'), skipOffstage: false);
      final g = await tester.startGesture(const Offset(8, 400));
      await g.moveBy(
        const Offset(20, 0),
        timeStamp: const Duration(milliseconds: 100),
      );
      await g.moveBy(
        const Offset(70, 0),
        timeStamp: const Duration(milliseconds: 450),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopLeft(box1).dx, greaterThan(40));
      await g.up(timeStamp: const Duration(milliseconds: 500));
      await advance(tester);

      expect(box1, findsOneWidget, reason: '不足半屏且低速松手不应返回');
      expect(tester.getTopLeft(box1).dx, closeTo(0, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('快速向右甩动（不足半屏也触发）：当前页滑出并完成返回', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final mutablePages = <Page<void>>[
        const ParallaxBackPage<void>(
          key: ValueKey('p0'),
          child: ColoredBox(key: ValueKey('box0'), color: Colors.white),
        ),
        const ParallaxBackPage<void>(
          key: ValueKey('p1'),
          child: ColoredBox(key: ValueKey('box1'), color: Colors.blue),
        ),
      ];
      var popped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Navigator(
                pages: List<Page<void>>.of(mutablePages),
                onPopPage: (route, result) {
                  if (!route.didPop(result)) return false;
                  setState(() {
                    mutablePages.removeLast();
                    popped = true;
                  });
                  return true;
                },
              );
            },
          ),
        ),
      );
      await advance(tester);

      final g = await tester.startGesture(const Offset(6, 300));
      await g.moveBy(
        const Offset(30, 0),
        timeStamp: const Duration(milliseconds: 10),
      );
      await g.moveBy(
        const Offset(50, 0),
        timeStamp: const Duration(milliseconds: 30),
      );
      await g.up(timeStamp: const Duration(milliseconds: 35));
      await advance(tester);

      expect(popped, isTrue, reason: '向右高速甩动即使位移不足一半也应返回');
      expect(find.byKey(const ValueKey('box1')), findsNothing);
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('box0'), skipOffstage: false))
            .dx,
        closeTo(0, 0.5),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('swipeBackBlocked 时禁用侧滑返回', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final mutablePages = <Page<void>>[
        const ParallaxBackPage<void>(
          key: ValueKey('p0'),
          child: ColoredBox(key: ValueKey('box0'), color: Colors.white),
        ),
        ParallaxBackPage<void>(
          key: const ValueKey('p1'),
          swipeBackBlocked: () => true,
          child: const ColoredBox(key: ValueKey('box1'), color: Colors.blue),
        ),
      ];
      var popped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Navigator(
                pages: List<Page<void>>.of(mutablePages),
                onPopPage: (route, result) {
                  if (!route.didPop(result)) return false;
                  setState(() {
                    mutablePages.removeLast();
                    popped = true;
                  });
                  return true;
                },
              );
            },
          ),
        ),
      );
      await advance(tester);

      final g = await tester.startGesture(const Offset(8, 300));
      await g.moveBy(
        const Offset(100, 0),
        timeStamp: const Duration(milliseconds: 100),
      );
      await g.moveBy(
        const Offset(100, 0),
        timeStamp: const Duration(milliseconds: 200),
      );
      await g.up(timeStamp: const Duration(milliseconds: 250));
      await advance(tester);

      expect(popped, isFalse);
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('box1'), skipOffstage: false))
            .dx,
        closeTo(0, 0.5),
      );
    });

    testWidgets('应用内嵌套设置页：边缘右滑返回同步 app.goBack 栈且不报错', (tester) async {
      tester.binding.window.physicalSizeTestValue = const Size(
        390 * 3,
        844 * 3,
      );
      tester.binding.window.devicePixelRatioTestValue = 3.0;
      addTearDown(() {
        tester.binding.window.clearPhysicalSizeTestValue();
        tester.binding.window.clearDevicePixelRatioTestValue();
      });

      final app = AppState();
      await tester.pumpWidget(ShixueApp(app));
      await advance(tester);

      app.switchTab('ask');
      await advance(tester);
      app.openAppearance();
      await advance(tester);
      app.openSettings();
      await advance(tester);
      expect(app.sheet, 'settings');
      expect(app.sheetBack, ['appearance']);
      expect(find.byType(SheetPage), findsOneWidget);

      // 从屏幕左边缘右滑越过半屏后松手返回
      await tester.timedDragFrom(
        const Offset(8, 420),
        const Offset(240, 0),
        const Duration(milliseconds: 150),
      );
      await advance(tester, 15);

      expect(app.sheet, 'appearance');
      expect(app.sheetBack, isEmpty);
      expect(find.byType(SheetPage), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 再滑一次回到根页面
      await tester.timedDragFrom(
        const Offset(8, 420),
        const Offset(230, 0),
        const Duration(milliseconds: 150),
      );
      await advance(tester, 15);
      expect(app.sheet, '');
      expect(find.byType(SheetPage), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
      app.dispose();
    });

    testWidgets('点击打开新页面 / 返回键返回：与边缘滑动返回同一套整屏侧滑 + 0.3× 视差 + 压暗', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final navKey = GlobalKey<NavigatorState>();
      final mutablePages = <Page<void>>[
        const ParallaxBackPage<void>(
          key: ValueKey('p0'),
          child: ColoredBox(key: ValueKey('box0'), color: Colors.white),
        ),
      ];

      void Function(VoidCallback)? setOuterState;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              setOuterState = setState;
              return Navigator(
                key: navKey,
                pages: List<Page<void>>.of(mutablePages),
                onPopPage: (route, result) {
                  if (!route.didPop(result)) return false;
                  setState(() => mutablePages.removeLast());
                  return true;
                },
              );
            },
          ),
        ),
      );
      await advance(tester);

      // 点击打开新页面：新页整屏从右滑入，底层旧页 0.3× 视差偏左并压暗
      setOuterState!(() {
        mutablePages.add(
          const ParallaxBackPage<void>(
            key: ValueKey('p1'),
            child: ColoredBox(key: ValueKey('box1'), color: Colors.blue),
          ),
        );
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));

      final box0 = find.byKey(const ValueKey('box0'), skipOffstage: false);
      final box1 = find.byKey(const ValueKey('box1'), skipOffstage: false);
      final pushDx = tester.getTopLeft(box1).dx;
      expect(pushDx, greaterThan(20), reason: '打开新页面时当前页从右侧整屏滑入');
      expect(tester.getTopLeft(box0).dx, lessThan(0), reason: '打开时底层旧页同步 0.3× 视差');
      final pushScrims = tester.widgetList<ColoredBox>(find.byType(ColoredBox)).where((
        w,
      ) {
        final c = w.color;
        return c.r == 0 && c.g == 0 && c.b == 0 && c.a > 0.01;
      });
      expect(pushScrims, isNotEmpty, reason: '打开时底层旧页同步压暗');

      await advance(tester);
      expect(tester.getTopLeft(box1).dx, closeTo(0, 0.5));
      expect(
        tester.getTopLeft(box0).dx,
        closeTo(-400 * ParallaxBackPageTransitionsBuilder.kParallaxFactor, 1.0),
      );

      // 非手势 pop（按钮/系统返回）：与侧滑返回同公式，整屏滑出 + 视差回位 + 从暗变亮
      navKey.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      final dxMid = tester.getTopLeft(box1).dx;
      expect(dxMid, greaterThan(130), reason: '返回中途当前页应持续向右完整滑出');
      expect(
        tester.getTopLeft(box0).dx,
        lessThan(0),
        reason: '非手势返回底层旧页同样以 0.3× 视差同步回位',
      );

      final scrims = tester.widgetList<ColoredBox>(find.byType(ColoredBox)).where((
        w,
      ) {
        final c = w.color;
        return c.r == 0 && c.g == 0 && c.b == 0 && c.a > 0.001 && c.a < 0.5;
      });
      expect(scrims, isNotEmpty, reason: '非手势返回同样有压暗蒙层从暗变亮');

      await tester.pump(const Duration(milliseconds: 130));
      final dxLate = tester.getTopLeft(box1).dx;
      expect(dxLate, greaterThan(350), reason: '移除前当前页已滑出屏幕外');

      await advance(tester, 8);
      expect(box1, findsNothing);
      expect(tester.getTopLeft(box0).dx, closeTo(0, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('全屏弹层：点击打开与返回键关闭都按整屏侧滑位移进出', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showGeneralDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    barrierColor:
                        ParallaxBackPageTransitionsBuilder.barrierColor,
                    transitionDuration: const Duration(milliseconds: 220),
                    pageBuilder: (ctx, a1, a2) => EdgeSwipeDismiss(
                      openAnimation: a1,
                      child: const ColoredBox(
                        key: ValueKey('viewer'),
                        color: Colors.black,
                      ),
                    ),
                    transitionBuilder: (ctx, a1, a2, child) => child,
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      // 打开中途：整屏从右侧滑入（left > 0）
      final dxOpen = tester.getTopLeft(
        find.byKey(const ValueKey('viewer'), skipOffstage: false),
      ).dx;
      expect(dxOpen, greaterThan(20), reason: '点击打开时弹层由右侧整屏滑入');

      await tester.pump(const Duration(milliseconds: 220));
      expect(
        tester.getTopLeft(
          find.byKey(const ValueKey('viewer'), skipOffstage: false),
        ).dx,
        closeTo(0, 0.5),
      );

      // 系统返回键关闭：同样整屏向右滑出
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final dxClose = tester.getTopLeft(
        find.byKey(const ValueKey('viewer'), skipOffstage: false),
      ).dx;
      expect(dxClose, greaterThan(20), reason: '返回键关闭时弹层同样整屏向右滑出');

      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byKey(const ValueKey('viewer')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('edgeShadowOpacity：左缘阴影随滑出进度从浅到深', () {
      double o(double f) =>
          ParallaxBackPageTransitionsBuilder.edgeShadowOpacity(f);
      expect(o(0), closeTo(0.04, 1e-6));
      expect(o(1), closeTo(0.22, 1e-6));
      expect(o(0.2), lessThan(o(0.5)));
      expect(o(0.5), lessThan(o(0.8)));
    });

    testWidgets('边缘侧滑：左缘阴影随拖动进度从浅到深', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      double? shadowAlpha() {
        final finder = find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).gradient is LinearGradient &&
              ((w.decoration as BoxDecoration).gradient! as LinearGradient)
                      .colors
                      .first
                      .a >
                  0.005,
        );
        if (finder.evaluate().isEmpty) return null;
        final box = tester.widget<DecoratedBox>(finder.first);
        return ((box.decoration as BoxDecoration)
                    .gradient! as LinearGradient)
                .colors
                .first
                .a;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            pages: const [
              ParallaxBackPage<void>(
                key: ValueKey('p0'),
                child: ColoredBox(key: ValueKey('box0'), color: Colors.white),
              ),
              ParallaxBackPage<void>(
                key: ValueKey('p1'),
                child: ColoredBox(key: ValueKey('box1'), color: Colors.blue),
              ),
            ],
            onPopPage: (route, result) {
              if (!route.didPop(result)) return false;
              return true;
            },
          ),
        ),
      );
      await advance(tester);

      final g = await tester.startGesture(const Offset(8, 400));
      await g.moveBy(
        const Offset(60, 0),
        timeStamp: const Duration(milliseconds: 60),
      );
      await tester.pump(const Duration(milliseconds: 16));
      // 触发转场后再小幅拖动（浅）
      await g.moveBy(
        const Offset(20, 0),
        timeStamp: const Duration(milliseconds: 100),
      );
      await tester.pump(const Duration(milliseconds: 16));
      final light = shadowAlpha();
      expect(light, isNotNull, reason: '拖动中左缘阴影应出现');

      // 继续加大拖动力度（滑得更远）
      await g.moveBy(
        const Offset(180, 0),
        timeStamp: const Duration(milliseconds: 200),
      );
      await tester.pump(const Duration(milliseconds: 16));
      final deep = shadowAlpha();
      expect(deep, isNotNull);
      expect(deep!, greaterThan(light!),
          reason: '滑动力度越大，阴影必须更深（从浅到深）');

      // 拖回起点，阴影随进度回到最浅并消失
      await g.moveBy(
        const Offset(-260, 0),
        timeStamp: const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 16));
      final reset = shadowAlpha();
      expect(reset, isNull, reason: '回到在位状态时阴影应隐藏');
      await g.up(timeStamp: const Duration(milliseconds: 340));
      await advance(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
