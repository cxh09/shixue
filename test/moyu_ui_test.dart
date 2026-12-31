import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/moyu_page.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('小程序改为在线访问：直接加载 yy2g.cxhhh.cn，不再内置离线资源', () async {
    expect(kMoyuUrl, 'https://yy2g.cxhhh.cn/play/');
    final yaml = await File('pubspec.yaml').readAsString();
    expect(yaml, isNot(contains('assets/moyu/')), reason: '离线资源不应再打包进 APK');
    expect(yaml, contains('assets/moyu_emblem.png'));
    expect(File('lib/moyu_offline_server.dart').existsSync(), isFalse);
    final ioSrc = await File('lib/html_view_io.dart').readAsString();
    expect(ioSrc, isNot(contains('MoyuOfflineServer')));
    expect(ioSrc, contains('loadRequest(Uri.parse(kMoyuUrl))'));
    expect(ioSrc, contains('yy2g.cxhhh.cn'));
    // 3D 全屏游戏仍使用 SurfaceView 直出合成，避免混合合成逐帧拷贝
    final moyuIdx = ioSrc.indexOf('class _MoyuWebViewState');
    expect(moyuIdx, greaterThan(0));
    final moyuSrc = ioSrc.substring(moyuIdx);
    expect(moyuSrc, contains('displayWithHybridComposition: false'));
    expect(moyuSrc, contains('setTextZoom(100)'));
    expect(moyuSrc, contains('WebViewOverScrollMode.never'));
    final webSrc = await File('lib/html_view_web.dart').readAsString();
    expect(webSrc, contains('..src = kMoyuUrl'));
    expect(webSrc, isNot(contains('/moyu/index.html')));
  });

  Future<AppState> _pumpMoyu(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    debugUrlViewBuilder = (url) => const ColoredBox(color: Colors.blueGrey);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.sheet = 'moyu';
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(app: app, child: MoyuPage(app)),
      ),
    );
    await tester.pump();
    return app;
  }

  testWidgets('全屏横屏顶部为三点按钮，呼出的底部菜单左右不占满且含圈选内容', (tester) async {
    addTearDown(() => debugUrlViewBuilder = null);
    addTearDown(() => debugMoyuBridgeForTest = null);
    addTearDown(tester.view.reset);
    final app = await _pumpMoyu(tester, const Size(844, 390));
    addTearDown(app.dispose);

    expect(find.byKey(const ValueKey('moyu-back')), findsNothing);
    expect(find.byKey(const ValueKey('moyu-landscape')), findsNothing);
    expect(find.byKey(const ValueKey('moyu-fullscreen-exit')), findsNothing);
    final moreBtn = find.byKey(const ValueKey('moyu-more-btn'));
    expect(moreBtn, findsOneWidget);

    await tester.tap(moreBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const ValueKey('moyu-menu-sheet')), findsOneWidget);
    expect(find.text('云游二高'), findsOneWidget);
    expect(find.text('汤镕彰@二高创客'), findsOneWidget);
    expect(find.text('评分'), findsOneWidget);
    expect(find.text('反馈与投诉'), findsOneWidget);
    expect(find.text('重新进入小程序'), findsOneWidget);
    expect(find.text('此服务由yy2g.cxhhh.cn提供'), findsOneWidget);
    // 主菜单不带「取消」栏（用户已划掉）
    expect(find.text('取消'), findsNothing);

    // 仿平板横屏：底部弹层宽度收窄居中、左右不占满
    final sheetRect = tester.getRect(
      find.byKey(const ValueKey('moyu-menu-sheet')),
    );
    expect(sheetRect.width, lessThan(844 * 0.7));
    expect(sheetRect.left, greaterThan(0));
    expect(sheetRect.right, lessThan(844));
    expect((sheetRect.center.dx - 422).abs(), lessThan(2.0));

    await tester.tap(find.byKey(const ValueKey('moyu-menu-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('moyu-menu-sheet')), findsNothing);

    app.goBack();
    await tester.pump();
    expect(app.sheet, isEmpty);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('三点菜单的评分、重新进入与反馈功能均可触发', (tester) async {
    addTearDown(() => debugUrlViewBuilder = null);
    addTearDown(() => debugMoyuBridgeForTest = null);
    addTearDown(tester.view.reset);
    final actions = <String>[];
    debugMoyuBridgeForTest = actions.add;
    final app = await _pumpMoyu(tester, const Size(568, 320));
    addTearDown(app.dispose);

    Future<void> openMenu() async {
      await tester.tap(find.byKey(const ValueKey('moyu-more-btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
    }

    await openMenu();
    await tester.tap(find.byKey(const ValueKey('moyu-menu-rating')));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(find.byKey(const ValueKey('moyu-rating-dialog')), findsOneWidget);
    expect(find.text('点击星星评分'), findsOneWidget);
    final ratingRect = tester.getRect(
      find.byKey(const ValueKey('moyu-rating-card')),
    );
    expect(ratingRect.width, lessThan(568 * 0.62));
    expect((ratingRect.center.dx - 284).abs(), lessThan(2.0));
    // 点第 4 颗星左半边 -> 3.5 星
    final star4 = tester.getCenter(
      find.byKey(const ValueKey('moyu-rating-star-3')),
    );
    await tester.tapAt(Offset(star4.dx - 8, star4.dy));
    await tester.pump();
    expect(find.text('3.5 分'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('moyu-rating-submit')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(app.toast.text, '评分已提交，感谢你的支持');
    expect(find.byKey(const ValueKey('moyu-rating-dialog')), findsNothing);

    await openMenu();
    await tester.tap(find.byKey(const ValueKey('moyu-menu-reload')));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(actions, ['reload']);

    await openMenu();
    await tester.tap(find.byKey(const ValueKey('moyu-menu-feedback')));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 200));
    final input = find.byKey(const ValueKey('moyu-feedback-input'));
    expect(input, findsOneWidget);
    final feedbackRect = tester.getRect(
      find.byKey(const ValueKey('moyu-feedback-card')),
    );
    expect(feedbackRect.width, lessThan(568 * 0.62));
    expect((feedbackRect.center.dx - 284).abs(), lessThan(2.0));
    expect(find.textContaining('剪贴板'), findsNothing);
    expect(find.textContaining('离线小程序'), findsNothing);
    await tester.enterText(input, '希望传送点增加收藏功能');
    await tester.tap(find.byKey(const ValueKey('moyu-feedback-submit')));
    expect(tester.takeException(), isNull);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(app.toast.text, '反馈已提交，感谢你的反馈');
    expect(find.byKey(const ValueKey('moyu-feedback-input')), findsNothing);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('三点菜单含「退出小程序」按钮：点击关闭弹层并退出游戏页', (tester) async {
    addTearDown(() => debugUrlViewBuilder = null);
    addTearDown(() => debugMoyuBridgeForTest = null);
    addTearDown(tester.view.reset);
    final app = await _pumpMoyu(tester, const Size(568, 320));
    addTearDown(app.dispose);
    expect(app.sheet, 'moyu');

    await tester.tap(find.byKey(const ValueKey('moyu-more-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('moyu-menu-sheet')), findsOneWidget);

    final exitBtn = find.byKey(const ValueKey('moyu-menu-exit'));
    expect(exitBtn, findsOneWidget);
    expect(find.text('退出小程序'), findsOneWidget);
    await tester.ensureVisible(exitBtn);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(exitBtn);
    await tester.pump(const Duration(milliseconds: 120));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byKey(const ValueKey('moyu-menu-sheet')), findsNothing);
    expect(app.sheet, isEmpty, reason: '退出小程序应通过 goBack 关闭 moyu 页面栈');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 4));
  });

  test('退出小程序解除方向锁定，不再检测平板设备', () async {
    final src = await File('lib/moyu_page.dart').readAsString();
    expect(src, isNot(contains('SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp])')));
    expect(src, contains('resetPreferredOrientations()'));
    expect(src, isNot(contains('Native.cachedTablet')));
    final resp = await File('lib/responsive.dart').readAsString();
    expect(resp, contains('Future<void> resetPreferredOrientations()'));
    expect(resp, contains('isLandscape => size.width > size.height'));
    final kt = await File('android/app/src/main/kotlin/com/cxh09/shixue/MainActivity.kt').readAsString();
    // 原生不再检测设备类型、不再锁方向，完全交由系统传感器旋转
    expect(kt, isNot(contains('isTablet')));
    expect(kt, isNot(contains('deviceSmallestWidthDp')));
    expect(kt, isNot(contains('SCREEN_ORIENTATION_PORTRAIT')));
    expect(kt, isNot(contains('SCREEN_ORIENTATION_SENSOR_LANDSCAPE')));
  });
}
