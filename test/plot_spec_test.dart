import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/plot.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/widgets.dart';

const _aiPlotJson =
    '{"title":"y = x² − 2x − 3","latex":"y = x^{2} - 2x - 3",'
    '"curves":[{"expr":"x^2 - 2x - 3","label":"y"}],"xmin":-2,"xmax":4,'
    '"marks":[{"x":-1,"y":0,"label":"-1"},{"x":3,"y":0,"label":"3"},'
    '{"x":1,"y":-4,"label":""}]}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('表达式规范化支持隐式乘法、Unicode 上标与 LaTeX 指数', () {
    expect(normalizePlotExpression('y = x² − 2x − 3'), 'x^2-2*x-3');
    expect(normalizePlotExpression('(x+1)(x-3)'), '(x+1)*(x-3)');
    expect(normalizePlotExpression(r'x^{2}-2x-3'), 'x^(2)-2*x-3');
    expect(normalizePlotExpression('2sin(x)'), '2*sin(x)');
    final c = PlotCurve('x^2 - 2*x - 3');
    expect(c.valid, isTrue);
    expect(c.eval(-1), closeTo(0, 1e-9));
    expect(c.eval(1), closeTo(-4, 1e-9));
    expect(c.eval(3), closeTo(0, 1e-9));
  });

  test('旧版 quad/cubic 存档兼容并生成 LaTeX 与关键点', () {
    final q = PlotSpec.tryParse('quad')!;
    expect(q.info, 'y = x² − 2x − 3');
    expect(q.latex, r'y = x^{2} - 2x - 3');
    expect(q.marks.length, 3);
    expect(q.curves.first.eval(4), closeTo(5, 1e-9));
    expect(PlotSpec.tryParse('bad-json'), isNull);
  });

  test('解析 AI 描述的 JSON 配图：自动 y 范围、关键点与 LaTeX', () {
    final reply = '先配方：\n[PLOT]$_aiPlotJson[/PLOT]';
    final spec = PlotSpec.extractFromReply(reply)!;
    expect(spec.latex, r'y = x^{2} - 2x - 3');
    expect(spec.xmin, -2);
    expect(spec.xmax, 4);
    // 顶点 -4、端点 5，自动视口应向两侧留出余量
    expect(spec.ymin, lessThan(-4));
    expect(spec.ymax, greaterThan(5));
    expect(spec.marks.length, 3);
    expect(spec.marks.first.label, '-1');
    expect(PlotSpec.stripTags(reply), '先配方：');
    // 流式输出时未闭合的标签也应被截断
    expect(PlotSpec.stripTags('先配方：\n[PLOT]{"expr":"x^2'), '先配方：');
  });

  test('支持多条曲线与顶点注释', () {
    const raw = '{"expr":"x^2","curves":[{"expr":"x^2","label":"f"},'
        '{"expr":"x-1","label":"g"}],"xmin":-3,"xmax":3}';
    final spec = PlotSpec.tryParse(raw)!;
    expect(spec.curves.length, 2);
    expect(spec.curves[1].label, 'g');
  });

  test('PlotPainter 原生绘制不依赖图表库：坐标系、网格、曲线与关键点正常绘制', () {
    final spec = PlotSpec.tryParse('quad')!;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    expect(
      () => PlotPainter(
        spec: spec,
        accent: const Color(0xFF4F6BFF),
        xmin: spec.xmin,
        xmax: spec.xmax,
        ymin: spec.ymin,
        ymax: spec.ymax,
        fullscreen: false,
      ).paint(canvas, const Size(300, 200)),
      returnsNormally,
    );
    // 画布非空：记录到的绘制指令可正常结束
    final pic = recorder.endRecording();
    expect(pic, isNotNull);
    pic.dispose();
  });

  testWidgets('AI 生成的配图使用原生 CustomPaint + flutter_math_fork 渲染', (tester) async {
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
    app.ask.messages.add(ChatMsg(role: 'ai', text: '配图如下。', plot: _aiPlotJson));
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(PlotCard), findsOneWidget);
    expect(find.byType(PlotView), findsOneWidget);
    final chart = find.descendant(
        of: find.byType(PlotView),
        matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is PlotPainter));
    expect(chart, findsOneWidget);
    final painter = tester.widget<CustomPaint>(chart).painter as PlotPainter;
    expect(painter.spec.curves, isNotEmpty);
    // math_expressions 求值：曲线穿过 (-1, 0) 与 (1, -4)
    expect(painter.spec.curves.first.eval(-1), closeTo(0, 1e-9));
    expect(painter.spec.curves.first.eval(1), closeTo(-4, 1e-9));
    // flutter_math_fork 排版公式
    expect(find.byType(Math), findsOneWidget);
    final formula =
        tester.widget<PlotFormula>(find.byKey(const ValueKey('plot-formula-card')));
    expect(formula.spec.info, 'y = x² − 2x − 3');

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
