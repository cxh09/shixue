import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/dev.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/perf.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/theme.dart';

const _mb = 1024 * 1024;

/// 查找富文本（RichText）中纯文本包含 [fragment] 的组件
Finder _richTextContaining(String fragment) => find.byWidgetPredicate(
      (w) =>
          w is RichText && w.text.toPlainText().contains(fragment),
    );

Future<AppState> _boot(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final app = AppState();
  await tester.runAsync(() async {
    await AppStore.clearData();
    await app.init();
  });
  app.settings.devMode = true;
  app.settings.devFps = true;
  app.tab = 'ask';
  await tester.pumpWidget(ShixueApp(app));
  await tester.pump(const Duration(milliseconds: 350));
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    PerfService.debugNativeStats = null;
  });

  test('formatBytes：按 GB / MB 自适应格式化', () {
    expect(formatBytes(512 * 1024), '0.5 MB');
    expect(formatBytes(12 * _mb), '12.0 MB');
    expect(formatBytes(340 * _mb), '340 MB');
    expect(formatBytes((1.82 * 1024 * _mb).round()), '1.82 GB');
  });

  test('PerfService：本应用内存直接取应用 PSS，其他应用/系统 = 已用 - PSS', () async {
    PerfService.debugNativeStats = () async => const PerfNativeStats(
      totalMem: 8 * 1024 * _mb,
      availMem: 4 * 1024 * _mb,
      appPss: 400 * _mb,
      cpuPercent: 23.4,
      appCpuPercent: 5.2,
      gpuPercent: 31.6,
    );

    final snap = await PerfService.sample(fps: 60, uiMs: 3, rasterMs: 4);
    expect(snap.hasNative, isTrue);
    expect(snap.totalMem, 8 * 1024 * _mb);
    expect(snap.usedMem, 4 * 1024 * _mb);
    expect(snap.appPss, 400 * _mb);
    expect(snap.appBytes, 400 * _mb);
    // 已用 4GB - 本应用 400MB = 其他应用与系统 3.6GB
    expect(snap.otherSystemBytes, (4 * 1024 - 400) * _mb);
    expect(snap.cpuPercent, closeTo(23.4, 0.01));
    expect(snap.appCpuPercent, closeTo(5.2, 0.01));
    expect(snap.gpuPercent, closeTo(31.6, 0.01));
    expect(snap.gpuEstimated, isFalse);
    expect(snap.cpuEstimated, isFalse);
  });

  test('CPU 读取受限时标记为估算值；原生字段解析兼容', () async {
    final parsed = PerfNativeStats.fromMap({
      'totalMem': 1,
      'availMem': 0,
      'appPss': 1,
      'cpuPercent': 42.0,
      'appCpuPercent': 3.5,
      'cpuEstimated': true,
    });
    expect(parsed.cpuEstimated, isTrue);
    expect(parsed.cpuPercent, 42.0);
    expect(parsed.appCpuPercent, 3.5);

    PerfService.debugNativeStats = () async => const PerfNativeStats(
      cpuPercent: 25,
      appCpuPercent: 4,
      cpuEstimated: true,
    );
    final snap = await PerfService.sample(fps: 60, uiMs: 1, rasterMs: 1);
    expect(snap.cpuEstimated, isTrue);
    expect(snap.cpuPercent, 25);
  });

  test('PerfService：无 GPU 节点时用光栅帧耗时估算', () async {
    PerfService.debugNativeStats = () async => const PerfNativeStats(
      totalMem: 0,
      availMem: 0,
      appPss: 0,
      cpuPercent: null,
      appCpuPercent: null,
      gpuPercent: null,
    );
    final snap = await PerfService.sample(fps: 50, uiMs: 4, rasterMs: 6);
    // 帧间隔 20ms，光栅 6ms → 30%
    expect(snap.gpuPercent, closeTo(30, 0.5));
    expect(snap.gpuEstimated, isTrue);
    expect(snap.appBytes, isNull);
    expect(snap.otherSystemBytes, isNull);
  });

  testWidgets('性能监控浮窗：不显示 WebView 内存、背景不透明、本应用取 PSS、可拖动可关闭', (tester) async {
    PerfService.debugNativeStats = () async => const PerfNativeStats(
      totalMem: 8 * 1024 * _mb,
      availMem: 4 * 1024 * _mb,
      appPss: 400 * _mb,
      cpuPercent: 23.4,
      appCpuPercent: 5.2,
      gpuPercent: 31.6,
    );

    final app = await _boot(tester);
    expect(find.byType(DevFpsOverlay), findsOneWidget);
    expect(find.text('性能监控'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(find.text('23%'), findsOneWidget);
    expect(find.text('本应用 5%'), findsOneWidget);
    expect(find.text('32%'), findsOneWidget);
    // 不再出现 WebView 行与 Flutter 页面拆分
    expect(find.textContaining('WebView'), findsNothing);
    expect(find.text('Flutter 页面'), findsNothing);
    expect(find.text('本应用'), findsOneWidget);
    expect(find.text('400 MB'), findsOneWidget);
    expect(find.text('其他应用和系统'), findsOneWidget);
    expect(find.text('3.61 GB'), findsOneWidget);
    expect(find.text('空闲'), findsOneWidget);
    expect(find.text('4.00 GB'), findsOneWidget);

    // 三色横向堆叠条：颜色区分、宽度之和等于整条宽度且比例与字节占比一致
    final barFinder = find.byKey(const ValueKey('dev-mem-bar'));
    final appSeg = find.byKey(const ValueKey('dev-mem-seg-app'));
    final otherSeg = find.byKey(const ValueKey('dev-mem-seg-other'));
    final freeSeg = find.byKey(const ValueKey('dev-mem-seg-free'));
    expect(appSeg, findsOneWidget);
    expect(otherSeg, findsOneWidget);
    expect(freeSeg, findsOneWidget);
    final barW = tester.getSize(barFinder).width;
    final appW = tester.getSize(appSeg).width;
    final otherW = tester.getSize(otherSeg).width;
    final freeW = tester.getSize(freeSeg).width;
    expect(appW + otherW + freeW, closeTo(barW, 0.5));
    expect(appW / barW, closeTo(400 / 8192, 0.01));
    expect(otherW / barW, closeTo(3696 / 8192, 0.01));
    expect(freeW / barW, closeTo(4096 / 8192, 0.01));
    final barX = tester.getTopLeft(barFinder).dx;
    expect(tester.getTopLeft(appSeg).dx, closeTo(barX, 0.5));
    expect(tester.getTopLeft(otherSeg).dx, closeTo(barX + appW, 0.5));
    expect(tester.getTopLeft(freeSeg).dx, closeTo(barX + appW + otherW, 0.5));
    expect((tester.widget<Container>(appSeg).color), const Color(0xFF04D99A));
    expect((tester.widget<Container>(otherSeg).color), const Color(0xFFFFA94D));
    expect((tester.widget<Container>(freeSeg).color), const Color(0xFF687386));

    // 浮窗背景为完全不透明色，不叠加下方页面文字
    final overlay = find.byKey(const ValueKey('dev-perf-overlay'));
    final box = tester.widget<Container>(
      find.descendant(of: overlay, matching: find.byType(Container)).first,
    );
    final deco = box.decoration as BoxDecoration;
    expect(deco.color!.a, 1.0);
    expect(tester.getSize(overlay).height, lessThan(268.0));
    final before = tester.getTopLeft(overlay);
    await tester.drag(overlay, const Offset(60, 70));
    await tester.pump();
    final after = tester.getTopLeft(overlay);
    expect(after.dx, closeTo(before.dx + 60, 1));
    expect(after.dy, closeTo(before.dy + 70, 1));

    await tester.tap(find.byKey(const ValueKey('dev-perf-close')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.devFps, isFalse);
    expect(find.byType(DevFpsOverlay), findsNothing);

    app.dispose();
  });

  testWidgets('整机 CPU 被系统禁用时主行直接显示本应用占用，不显示「系统限制」', (tester) async {
    PerfService.debugNativeStats = () async => const PerfNativeStats(
      totalMem: 8 * 1024 * _mb,
      availMem: 4 * 1024 * _mb,
      appPss: 300 * _mb,
      cpuPercent: null,
      appCpuPercent: 22.4,
      gpuPercent: null,
    );
    final app = await _boot(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('系统限制'), findsNothing);
    expect(find.text('22%'), findsOneWidget);
    expect(find.text('本应用占用'), findsOneWidget);
    expect(find.text('300 MB'), findsOneWidget);
    expect(tester.takeException(), isNull);
    app.dispose();
  });

  testWidgets('开发者选项开启紧凑模式：浮窗缩为迷你两行 + 细内存条，可切回标准模式', (tester) async {
    PerfService.debugNativeStats = () async => const PerfNativeStats(
      totalMem: 8 * 1024 * _mb,
      availMem: 4 * 1024 * _mb,
      appPss: 400 * _mb,
      cpuPercent: 23.4,
      appCpuPercent: 5.2,
      gpuPercent: 31.6,
    );
    final app = await _boot(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    final overlay = find.byKey(const ValueKey('dev-perf-overlay'));
    final normalSize = tester.getSize(overlay);
    expect(normalSize.width, greaterThan(200));
    expect(normalSize.height, greaterThan(240));
    expect(app.devPerfCompact, isFalse);

    // 通过开发者选项面板中的「紧凑模式」行开启
    app.openSheet('dev');
    await tester.pump(const Duration(milliseconds: 600));
    final row = find.byKey(const ValueKey('dev-perf-compact-row'));
    await tester.ensureVisible(row);
    await tester.pump(const Duration(milliseconds: 100));
    // 浮窗在左上角可能遮挡列表行左侧，点击该行靠右区域
    await tester.tapAt(
      Offset(340, tester.getCenter(row).dy),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('开启（迷你浮窗）'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('choice-sheet-confirm')));
    await tester.pump(const Duration(milliseconds: 600));

    expect(app.devPerfCompact, isTrue);
    // 关闭 sheet 后测量紧凑浮窗（浮窗常驻帧回调，不能用 pumpAndSettle）
    app.closeSheet();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    final compactSize = tester.getSize(overlay);
    // 紧凑浮窗已加宽，避免「CPU 8%（本应用）· GPU 36%」被省略号截断
    expect(compactSize.width, greaterThan(180));
    expect(compactSize.width, lessThan(390));
    expect(compactSize.height, lessThan(90));
    expect(
      compactSize.width * compactSize.height,
      lessThan(normalSize.width * normalSize.height * 0.25),
    );
    expect(find.textContaining('FPS '), findsOneWidget);
    // FPS 后显示平均值与 Low 值
    expect(find.textContaining('平均 '), findsOneWidget);
    expect(find.textContaining('Low '), findsOneWidget);
    // CPU 与 GPU 百分比在同一行，且整行靠左
    final cpuRow = _richTextContaining('CPU 23% · GPU 32%');
    expect(cpuRow, findsOneWidget);
    final panelLeft = tester.getTopLeft(overlay).dx;
    expect(tester.getTopLeft(cpuRow).dx, closeTo(panelLeft + 9, 1));
    // 内存行最左侧标注 RAM
    expect(find.text('RAM'), findsOneWidget);
    expect(tester.getTopLeft(find.text('RAM')).dx, closeTo(panelLeft + 9, 1));
    // 内存显示本应用使用量（PSS），而非整机已用内存
    expect(find.text('400 MB'), findsOneWidget);
    expect(find.text('4.00 GB'), findsNothing);
    // 图例行隐藏，但三色细条仍在
    expect(find.text('其他应用和系统'), findsNothing);
    expect(find.byKey(const ValueKey('dev-mem-seg-app')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-mem-seg-free')), findsOneWidget);

    // 双击浮窗切回标准模式
    await tester.tap(find.byKey(const ValueKey('dev-perf-overlay')));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byKey(const ValueKey('dev-perf-overlay')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.devPerfCompact, isFalse);

    // 再双击切回紧凑模式
    await tester.tap(find.byKey(const ValueKey('dev-perf-overlay')));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byKey(const ValueKey('dev-perf-overlay')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.devPerfCompact, isTrue);

    // 关闭按钮仍可用
    await tester.tap(find.byKey(const ValueKey('dev-perf-close')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.devFps, isFalse);
    app.dispose();
  });

  testWidgets('紧凑模式：整机 CPU 读不到时，本应用 CPU 百分比后小字标注「（本应用）」', (tester) async {
    PerfService.debugNativeStats = () async => const PerfNativeStats(
      totalMem: 8 * 1024 * _mb,
      availMem: 4 * 1024 * _mb,
      appPss: 300 * _mb,
      cpuPercent: null,
      appCpuPercent: 22.4,
      gpuPercent: null,
    );
    final app = await _boot(tester);
    app.setDevPerfCompact(true);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(_richTextContaining('CPU 22%（本应用）'), findsOneWidget);
    expect(find.text('300 MB'), findsOneWidget);
    expect(find.text('系统限制'), findsNothing);
    app.dispose();
  });

  testWidgets('紧凑模式：CPU/GPU 整行完整显示，不被宽度截断（用省略号）', (tester) async {
    PerfService.debugNativeStats = () async => const PerfNativeStats(
      totalMem: 8 * 1024 * _mb,
      availMem: 4 * 1024 * _mb,
      appPss: 300 * _mb,
      cpuPercent: null,
      appCpuPercent: 22.4,
      gpuPercent: 31.6,
    );
    final app = await _boot(tester);
    app.setDevPerfCompact(true);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    final rich = _richTextContaining('CPU 22%（本应用）');
    expect(rich, findsOneWidget);
    // 不允许用省略号截断
    expect(tester.widget<RichText>(rich).overflow, TextOverflow.clip);

    // 整行文本的自然宽度必须小于浮窗内容区宽度（否则会被压缩显示）
    final painter = TextPainter(
      text: TextSpan(
        style: ts(9.5, w: FontWeight.w600),
        children: [
          const TextSpan(text: 'CPU 22%'),
          TextSpan(text: '（本应用）', style: ts(7.5)),
          TextSpan(text: ' · GPU 32%', style: ts(9)),
        ],
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final overlay = find.byKey(const ValueKey('dev-perf-overlay'));
    final panelW = tester.getSize(overlay).width;
    // 面板左右内边距 9 + 5，CPU/GPU 行右侧再留 4
    final available = panelW - 9 - 5 - 4;
    expect(painter.width, lessThanOrEqualTo(available),
        reason: 'CPU/GPU 整行放不下，浮窗宽度还需再加宽');
    app.dispose();
  });
}
