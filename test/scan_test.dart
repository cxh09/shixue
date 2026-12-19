import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/scan.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  Future<AppState> boot(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    return app;
  }

  test('扫码内容工具：归一化与链接识别', () {
    expect(normalizeScanRaw('  https://example.com  '), 'https://example.com');
    expect(isScanLink('https://example.com/a?b=1'), isTrue);
    expect(isScanLink('http://192.168.1.1:8080/x'), isTrue);
    expect(isScanLink('www.example.com'), isFalse);
    expect(isScanLink('一段普通文字'), isFalse);
    expect(isScanLink('ftp://host/x'), isFalse);
  });

  testWidgets('侧边栏底部：设置齿轮已换成扫码按钮，点击打开扫一扫', (WidgetTester tester) async {
    final app = await boot(tester);
    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 500));

    final scanBtn = find.byKey(const ValueKey('drawer-scan'));
    expect(scanBtn, findsOneWidget);
    await tester.tap(scanBtn);
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.sheet, 'scan');
    expect(find.text('扫一扫'), findsOneWidget);

    app.dispose();
  });

  testWidgets('扫码结果面板：普通文本只显示复制与带去答疑', (WidgetTester tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    app.onScanDetect('  这是一段二维码文字  ');
    expect(app.scanRaw, '这是一段二维码文字');

    await tester.pumpWidget(ShixueApp(app));
    app.openSheet('scan');
    await tester.pump(const Duration(milliseconds: 400));

    // 直接单独渲染结果面板，避免测试环境触发真实相机
    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(body: Stack(children: [ScanResultPanel(app)])),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const ValueKey('scan-result-text')), findsOneWidget);
    expect(find.text('这是一段二维码文字'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-copy')), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-to-ask')), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-open-link')), findsNothing);
  });

  testWidgets('扫码结果面板：网址显示打开链接按钮', (WidgetTester tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    app.onScanDetect('https://example.com/notes');

    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(body: Stack(children: [ScanResultPanel(app)])),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const ValueKey('scan-open-link')), findsOneWidget);
    expect(find.text('打开链接'), findsOneWidget);
  });

  testWidgets('带去答疑：内容写入答疑输入框并切换 tab，结果随即清空', (WidgetTester tester) async {
    final app = await boot(tester);
    app.onScanDetect('帮我讲解二次函数');
    app.openSheet('scan');
    await tester.pump(const Duration(milliseconds: 300));

    app.scanToAsk();
    await tester.pump(const Duration(milliseconds: 400));

    expect(app.tab, 'ask');
    expect(app.ask.input, '帮我讲解二次函数');
    expect(app.scanRaw, '');
    expect(app.sheet, '');
    expect(find.text('帮我讲解二次函数'), findsWidgets);

    app.dispose();
  });

  testWidgets('关闭扫码页会清空结果；重复空内容不写入', (WidgetTester tester) async {
    final app = await boot(tester);
    app.onScanDetect('');
    expect(app.scanRaw, '');

    app.onScanDetect('  ABC  ');
    expect(app.scanRaw, 'ABC');
    app.openSheet('scan');
    app.closeSheet();
    expect(app.sheet, '');
    expect(app.scanRaw, '');

    app.dispose();
  });
}
