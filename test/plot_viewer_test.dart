import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/plot.dart';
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
    const info = 'y = x² − 2x − 3';
    final app = await _pumpAskWithPlot(tester);
    final card = find.byType(PlotCard);
    expect(card, findsOneWidget);
    expect(find.byType(PlotView), findsOneWidget);

    // 图像信息只出现一次，且位于图像右上角（贴近顶部与右缘）
    final labelFinder = find.byKey(const ValueKey('plot-formula-card'));
    expect(labelFinder, findsOneWidget);
    expect(find.byType(PlotFormula), findsOneWidget);
    expect(tester.widget<PlotFormula>(labelFinder).spec.info, info);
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

    await tester.ensureVisible(find.byType(PlotCard));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byType(PlotCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));

    // 全屏查看器已打开：全屏 PlotView 铺满查看区域，并带动态视口参数
    expect(find.byType(PlotFormula), findsNWidgets(2)); // 卡片角标 + 查看器右上角
    expect(find.byKey(const ValueKey('plot-formula-full')), findsOneWidget);
    PlotView fullPlot() => tester
        .widgetList<PlotView>(find.byType(PlotView))
        .singleWhere((p) => p.fullscreen);
    final fullRect = tester.getRect(find.byWidget(fullPlot()));
    expect(fullRect.width, greaterThan(330));
    expect(fullRect.height, greaterThan(700));
    final initialSpan = fullPlot().viewXmax! - fullPlot().viewXmin!;

    // 双击以点击位置为中心放大：视口世界坐标跨度变小（放大）
    final c = tester.getCenter(find.byWidget(fullPlot()));
    await tester.tapAt(c);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(c);
    await tester.pump(const Duration(milliseconds: 120));
    final zoomedSpan = fullPlot().viewXmax! - fullPlot().viewXmin!;
    expect(zoomedSpan, lessThan(initialSpan * 0.6));
    expect(find.text('复原'), findsOneWidget);
    await tester.tap(find.text('复原'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(fullPlot().viewXmax! - fullPlot().viewXmin!, closeTo(initialSpan, initialSpan * 0.02));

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
    expect(fullPlot().viewXmax! - fullPlot().viewXmin!, lessThan(initialSpan * 0.8));

    // 拖动平移：视口中心发生位移
    final beforeCenter = (fullPlot().viewXmin! + fullPlot().viewXmax!) / 2;
    await tester.drag(find.byWidget(fullPlot()), const Offset(-50, -40));
    await tester.pump(const Duration(milliseconds: 200));
    final afterCenter = (fullPlot().viewXmin! + fullPlot().viewXmax!) / 2;
    expect((afterCenter - beforeCenter).abs(), greaterThan(0.01));

    // 关闭查看器
    await tester.tap(find.byKey(const ValueKey('viewer-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byKey(const ValueKey('viewer-close')), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('函数图像：平移严格按手指位移移动，触点偏离中心时轻微拖动不跳飞',
      (tester) async {
    final app = await _pumpAskWithPlot(tester);
    await tester.ensureVisible(find.byType(PlotCard));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byType(PlotCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));

    PlotView fullPlot() => tester
        .widgetList<PlotView>(find.byType(PlotView))
        .singleWhere((p) => p.fullscreen);
    final rect = tester.getRect(find.byWidget(fullPlot()));
    final spanY0 = fullPlot().viewYmax! - fullPlot().viewYmin!;
    final cy0 = (fullPlot().viewYmin! + fullPlot().viewYmax!) / 2;
    final worldPerPixelY = spanY0 / rect.height;

    // 从明显高于画面中心的位置向下轻拖 45 像素
    final start = Offset(rect.center.dx, rect.top + 180);
    await tester.dragFrom(start, const Offset(0, 45));
    await tester.pump(const Duration(milliseconds: 100));

    final spanY1 = fullPlot().viewYmax! - fullPlot().viewYmin!;
    final cy1 = (fullPlot().viewYmin! + fullPlot().viewYmax!) / 2;
    // 拖动不改变缩放
    expect(spanY1, closeTo(spanY0, spanY0 * 0.001));
    // 屏幕位移应与手指位移一致（约 20 像素），而不是放大成数百像素
    final movedPixels = (cy1 - cy0) / worldPerPixelY;
    expect(movedPixels, greaterThan(20));
    expect(movedPixels, lessThan(100));

    await tester.tap(find.byKey(const ValueKey('viewer-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('函数图像：卡片与全屏均按等比例坐标绘制，图像不再被拉伸变形',
      (tester) async {
    final app = await _pumpAskWithPlot(tester);
    await tester.ensureVisible(find.byType(PlotCard));
    await tester.pump(const Duration(milliseconds: 400));

    // 卡片：x、y 每个世界单位的像素长度一致（原生画笔等比例映射）
    final cardPlot = tester.widget<PlotView>(find.byType(PlotView));
    expect(cardPlot.fullscreen, isFalse);
    final cardCanvas = find.descendant(
        of: find.byType(PlotView),
        matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is PlotPainter));
    expect(cardCanvas, findsOneWidget);
    final cardPainter = tester.widget<CustomPaint>(cardCanvas).painter as PlotPainter;
    final cardSize = tester.getSize(cardCanvas);
    final cardPpuX = cardSize.width / (cardPainter.xmax - cardPainter.xmin);
    final cardPpuY = cardSize.height / (cardPainter.ymax - cardPainter.ymin);
    expect(cardPpuX, closeTo(cardPpuY, 0.01));
    // x 范围完整展示（quad：-2 ~ 4）
    expect(cardPainter.xmin, closeTo(-2, 0.01));
    expect(cardPainter.xmax, closeTo(4, 0.01));
    // 卡片高度按函数范围比例自适应，不再固定 360:264 压扁图像
    final spec = PlotSpec.tryParse('quad')!;
    final cardRect = tester.getRect(find.byType(PlotView));
    expect(cardRect.width / cardRect.height,
        closeTo(PlotView.cardAspect(spec), 0.01));
    expect(PlotView.cardAspect(spec), closeTo(0.85, 0.0001));

    // 打开全屏查看器：同样保持等比例，与卡片形状一致
    await tester.tap(find.byType(PlotCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    final fullPlotFinder = find.byWidgetPredicate(
        (w) => w is PlotView && w.fullscreen);
    final fullCanvasFinder = find.descendant(
        of: fullPlotFinder,
        matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is PlotPainter));
    final fullPainter = tester.widget<CustomPaint>(fullCanvasFinder).painter as PlotPainter;
    final fullSize = tester.getSize(fullCanvasFinder);
    final fullPpuX = fullSize.width / (fullPainter.xmax - fullPainter.xmin);
    final fullPpuY = fullSize.height / (fullPainter.ymax - fullPainter.ymin);
    expect(fullPpuX, closeTo(fullPpuY, 0.01));

    await tester.tap(find.byKey(const ValueKey('viewer-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  test('网格步长横纵统一，放大时按 1 → 0.5 → 0.2 → 0.1 递减', () {
    // 全屏目标每格约 48 像素：缩放 48 像素/单位时步长为 1，放大一倍后变为 0.5
    expect(PlotPainter.gridStepFor(48, fullscreen: true), closeTo(1, 1e-9));
    expect(PlotPainter.gridStepFor(96, fullscreen: true), closeTo(0.5, 1e-9));
    expect(PlotPainter.gridStepFor(240, fullscreen: true), closeTo(0.2, 1e-9));
    expect(PlotPainter.gridStepFor(480, fullscreen: true), closeTo(0.1, 1e-9));
    // 反向缩小：步长逐级增大
    expect(PlotPainter.gridStepFor(24, fullscreen: true), closeTo(2, 1e-9));
    expect(PlotPainter.gridStepFor(4.8, fullscreen: true), closeTo(10, 1e-9));
    // 卡片同理，只是目标格宽更小
    expect(PlotPainter.gridStepFor(44, fullscreen: false), closeTo(1, 1e-9));
    expect(PlotPainter.gridStepFor(88, fullscreen: false), closeTo(0.5, 1e-9));
    // 非法缩放不崩溃
    expect(PlotPainter.gridStepFor(0, fullscreen: true), 1);
    expect(PlotPainter.gridStepFor(double.nan, fullscreen: false), 1);
  });

  test('刻度数字格式化：去掉多余 0，极小 / 极大值用科学计数法', () {
    expect(PlotPainter.formatTick(1), '1');
    expect(PlotPainter.formatTick(0.5), '0.5');
    expect(PlotPainter.formatTick(-0.2), '-0.2');
    expect(PlotPainter.formatTick(2.5), '2.5');
    expect(PlotPainter.formatTick(10), '10');
    expect(PlotPainter.formatTick(0.30000000000000004), '0.3');
    expect(PlotPainter.formatTick(1000), '1000');
    expect(PlotPainter.formatTick(1e-5), '1e-5');
    expect(PlotPainter.formatTick(1e7), '1e+7');
  });
}
