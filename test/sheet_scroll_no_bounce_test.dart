import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_runner.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/theme.dart';
import 'package:shixue_ai/widgets.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _verifyScrollAndLongPress(
  WidgetTester tester, {
  required Finder sheetFinder,
  required Finder textFinder,
}) async {
  final svFinder = find
      .descendant(of: sheetFinder, matching: find.byType(SingleChildScrollView))
      .first;
  final sc = tester.state<ScrollableState>(
    find.descendant(of: svFinder, matching: find.byType(Scrollable)).first,
  );

  // 使用夹紧滚动（不回弹），且弹层内只有外层这一个 Scrollable（无内部假滚动器抢手势）
  expect(sc.position.physics, isA<ClampingScrollPhysics>());
  expect(sc.position.physics, isNot(isA<BouncingScrollPhysics>()));
  expect(
    find.descendant(of: sheetFinder, matching: find.byType(Scrollable)),
    findsOneWidget,
  );

  final sheetTop0 = tester.getTopLeft(sheetFinder).dy;
  final center = tester.getCenter(svFinder);

  // 1. 手指在正文上向上滑动：正文正常向下滚动，弹层不动
  final g = await tester.createGesture(kind: PointerDeviceKind.touch);
  await g.down(center);
  for (int i = 0; i < 20; i++) {
    await g.moveBy(const Offset(0, -20));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await tester.pumpAndSettle();
  expect(sc.position.pixels, greaterThan(200));
  expect(tester.getTopLeft(sheetFinder).dy, closeTo(sheetTop0, 0.5));

  // 2. 快甩回顶部：位置始终夹在 [0, max] 内，最终停在 0，不回弹，弹层不动
  await tester.fling(svFinder, const Offset(0, 700), 3500);
  for (int i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 30));
    expect(sc.position.pixels, greaterThanOrEqualTo(0));
    expect(sc.position.pixels, lessThanOrEqualTo(sc.position.maxScrollExtent));
  }
  await tester.pumpAndSettle();
  expect(sc.position.pixels, closeTo(0, 0.5));
  expect(tester.getTopLeft(sheetFinder).dy, closeTo(sheetTop0, 0.5));

  // 3. 已在顶部时慢速下拉再松手：不拉伸、不回弹
  final g2 = await tester.createGesture(kind: PointerDeviceKind.touch);
  await g2.down(center);
  for (int i = 0; i < 20; i++) {
    await g2.moveBy(const Offset(0, 12.5));
    await tester.pump(const Duration(milliseconds: 20));
    expect(sc.position.pixels, 0);
  }
  await g2.up();
  await tester.pumpAndSettle();
  expect(sc.position.pixels, 0);
  expect(tester.getTopLeft(sheetFinder).dy, closeTo(sheetTop0, 0.5));

  // 4. 长按正文：SelectionArea 依然能触发文字选择工具栏（节选复制核心功能）
  await tester.longPress(textFinder, warnIfMissed: false);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 300));
  final toolbarFound =
      find.byType(AdaptiveTextSelectionToolbar).evaluate().isNotEmpty ||
      find.text('复制').evaluate().isNotEmpty ||
      find.text('Copy').evaluate().isNotEmpty;
  expect(toolbarFound, isTrue, reason: '长按文字应弹出系统选择复制工具栏');
  // 关闭可能打开的工具栏/选择，避免影响后续收尾
  await tester.tapAt(const Offset(5, 5));
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('节选复制弹层：正文滑动不回弹，长按可选中文字', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => null,
        );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final longText = List.generate(30, (i) => '第 $i 行 draw on').join('\n');
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages = [ChatMsg(role: 'user', text: longText)];
    app.tab = 'ask';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    final bubble = find.byKey(const ValueKey('user-msg-0'));
    await tester.ensureVisible(bubble);
    await tester.pumpAndSettle();
    final topLeft = tester.getTopLeft(bubble);
    // 顶栏为悬浮毛玻璃，消息可滚到其下方；长按点避开顶栏按钮区
    await tester.longPressAt(topLeft + const Offset(30, 100));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('msg-action-select')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('msg-action-select')));
    await _settle(tester);

    await _verifyScrollAndLongPress(
      tester,
      sheetFinder: find.byKey(const ValueKey('msg-select-copy-sheet')),
      textFinder: find.byKey(const ValueKey('msg-select-copy-text')),
    );

    await tester.pump(const Duration(seconds: 4));
    app.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('HTML 源代码弹层：正文滑动不回弹，长按可选中文字', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    debugHtmlViewBuilder = (html, {key}) => SizedBox.expand(key: key);
    addTearDown(() => debugHtmlViewBuilder = null);

    final longHtml =
        '<!DOCTYPE html>\n<html>\n<body>\n${List.generate(150, (i) => '<p>line $i</p>').join('\n')}\n</body>\n</html>';
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const AppScrollBehavior(),
        home: AppScope(
          app: app,
          child: HtmlRunnerPage(html: longHtml, title: '介词搭配速记', app: app),
        ),
      ),
    );
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('html-runner-source')));
    await _settle(tester);

    await _verifyScrollAndLongPress(
      tester,
      sheetFinder: find.byKey(const ValueKey('html-runner-source-sheet')),
      textFinder: find.byKey(const ValueKey('html-runner-source-text')),
    );

    await tester.pump(const Duration(seconds: 4));
    app.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
