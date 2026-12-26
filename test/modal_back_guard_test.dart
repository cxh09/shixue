import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/widgets.dart';
import 'package:shixue_ai/image_viewer.dart';

Future<void> sendSystemBack(WidgetTester tester) async {
  final packet = const JSONMethodCodec().encodeMethodCall(
    const MethodCall('popRoute'),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    packet,
    (_) {},
  );
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> boot(WidgetTester tester) async {
    tester.view.physicalSize = const Size(844 * 2, 390 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    debugUrlViewBuilder = (_) => const ColoredBox(color: Colors.blueGrey);
    addTearDown(() => debugUrlViewBuilder = null);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.tab = 'ask';
    await tester.pumpWidget(ShixueApp(app));
    await settle(tester);
    addTearDown(() async {
      await tester.pump(const Duration(seconds: 4));
      app.dispose();
    });
    return app;
  }

  testWidgets('摸鱼三点菜单与反馈弹窗：返回键只关弹窗，再按才退出小程序', (tester) async {
    final app = await boot(tester);
    app.openSheet('moyuIntro');
    await settle(tester);
    app.openSheet('moyu');
    await settle(tester);
    expect(app.sheet, 'moyu');

    // 1. 三点菜单
    await tester.tap(find.byKey(const ValueKey('moyu-more-btn')));
    await settle(tester);
    expect(find.byKey(const ValueKey('moyu-menu-sheet')), findsOneWidget);
    expect(openSheetCount, 1);

    await sendSystemBack(tester);
    await settle(tester);
    expect(find.byKey(const ValueKey('moyu-menu-sheet')), findsNothing);
    expect(app.sheet, 'moyu', reason: '关闭三点菜单不应退出摸鱼小程序');
    expect(openSheetCount, 0);

    // 2. 反馈弹窗（叠在三点菜单之上或独立打开）
    await tester.tap(find.byKey(const ValueKey('moyu-more-btn')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('moyu-menu-feedback')));
    await settle(tester);
    expect(find.byKey(const ValueKey('moyu-feedback-input')), findsOneWidget);

    await sendSystemBack(tester);
    await settle(tester);
    expect(find.byKey(const ValueKey('moyu-feedback-input')), findsNothing);
    expect(app.sheet, 'moyu', reason: '关闭反馈弹窗不应退出摸鱼小程序');
    expect(openSheetCount, 0);

    // 2b. 评分弹窗
    await tester.tap(find.byKey(const ValueKey('moyu-more-btn')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('moyu-menu-rating')));
    await settle(tester);
    expect(find.byKey(const ValueKey('moyu-rating-dialog')), findsOneWidget);

    await sendSystemBack(tester);
    await settle(tester);
    expect(find.byKey(const ValueKey('moyu-rating-dialog')), findsNothing);
    expect(app.sheet, 'moyu', reason: '关闭评分弹窗不应退出摸鱼小程序');
    expect(openSheetCount, 0);

    // 3. 弹窗全部关闭后，返回键才退出小程序回详情页
    await sendSystemBack(tester);
    await settle(tester);
    expect(app.sheet, 'moyuIntro');
  });

  testWidgets('确认框与全屏图片预览：返回键只关弹窗，不穿透关闭底层 sheet', (tester) async {
    final app = await boot(tester);
    app.openSheet('about');
    await settle(tester);

    // showAppConfirm
    final ctx = tester.element(find.byType(Scaffold).first);
    showAppConfirm(ctx, title: '确认删除？', message: '测试内容');
    await settle(tester);
    expect(find.text('确认删除？'), findsOneWidget);
    expect(openSheetCount, 1);

    await sendSystemBack(tester);
    await settle(tester);
    expect(find.text('确认删除？'), findsNothing);
    expect(app.sheet, 'about');
    expect(openSheetCount, 0);

    // 全屏图片预览（1x1 透明 PNG dataUrl）
    const png =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
    showImageViewer(ctx, png);
    await settle(tester);
    expect(openSheetCount, 1);

    await sendSystemBack(tester);
    await settle(tester);
    expect(app.sheet, 'about');
    expect(openSheetCount, 0);
  });
}
