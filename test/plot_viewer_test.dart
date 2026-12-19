import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/widgets.dart';

Future<AppState> _pumpAskWithPlot(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final app = AppState();
  await tester.runAsync(() async {
    await AppStore.clearData();
    await app.init();
  });
  await tester.pumpWidget(ShixueApp(app));
  await tester.pump(const Duration(milliseconds: 350));
  app.tab = 'ask';
  app.ask.messages.add(ChatMsg(role: 'ai', text: '这是函数图像。', plot: 'quad'));
  app.touch();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('函数图像：下方说明已删除，图像信息显示在图像右上角', (tester) async {
    final app = await _pumpAskWithPlot(tester);
    const info = 'Python 绘图 · y = x² − 2x − 3';

    final card = find.byType(PlotCard);
    expect(card, findsOneWidget);
    expect(find.byType(PlotView), findsOneWidget);

    // 图像信息只出现一次，且位于图像右上角（贴近顶部与右缘）
    final labelFinder = find.text(info);
    expect(labelFinder, findsOneWidget);
    final img = tester.getRect(find.byType(PlotView));
    final label = tester.getRect(labelFinder);
    expect(label.top - img.top, inInclusiveRange(6, 16));
    expect(img.right - label.right, inInclusiveRange(6, 16));
    expect(label.left, greaterThan(img.left + (img.width - label.width) / 2));

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('函数图像：点击进入全屏查看，支持缩放、拖动并可关闭', (tester) async {
    final app = await _pumpAskWithPlot(tester);
    const info = 'Python 绘图 · y = x² − 2x − 3';

    await tester.ensureVisible(find.byType(PlotCard));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byType(PlotCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));

    // 全屏查看器已打开：包含可交互的图像与图像信息
    final viewer = find.byType(InteractiveViewer);
    expect(viewer, findsOneWidget);
    expect(find.text(info), findsNWidgets(2)); // 卡片角标 + 查看器右上角
    // 全屏查看铺满查看区域（无卡片边界），坐标轴与网格延伸到整个画布
    final fullPlot = tester
        .widgetList<PlotView>(find.byType(PlotView))
        .singleWhere((p) => p.fullscreen);
    final fullRect = tester.getRect(find.byWidget(fullPlot));
    expect(fullRect.width, greaterThan(330));
    expect(fullRect.height, greaterThan(700));
    final iv = tester.widget<InteractiveViewer>(viewer);
    final ctrl = iv.transformationController!;
    expect(ctrl.value.getMaxScaleOnAxis(), closeTo(1.0, 0.001));

    // 双击以点击位置为中心放大，再点「复原」还原
    final c = tester.getCenter(viewer);
    await tester.tapAt(c);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(c);
    await tester.pump(const Duration(milliseconds: 120));
    expect(ctrl.value.getMaxScaleOnAxis(), closeTo(2.5, 0.05));
    expect(find.text('复原'), findsOneWidget);
    await tester.tap(find.text('复原'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(ctrl.value.getMaxScaleOnAxis(), closeTo(1.0, 0.001));

    // 双指张开放大
    final g1 = await tester.createGesture(pointer: 1);
    final g2 = await tester.createGesture(pointer: 2);
    await g1.down(c - const Offset(24, 0));
    await g2.down(c + const Offset(24, 0));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await g1.moveBy(const Offset(-16, 0));
      await g2.moveBy(const Offset(16, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(milliseconds: 160));
    expect(ctrl.value.getMaxScaleOnAxis(), greaterThan(1.5));

    // 放大后单指拖动平移，矩阵发生位移
    final before = ctrl.value.getTranslation();
    await tester.drag(viewer, const Offset(-50, -40));
    await tester.pump(const Duration(milliseconds: 200));
    final after = ctrl.value.getTranslation();
    expect((after - before).length, greaterThan(8));

    // 关闭查看器
    await tester.tap(find.byKey(const ValueKey('viewer-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byType(InteractiveViewer), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
