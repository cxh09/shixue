import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/scan.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  test('扫码结果分类与 Wi-Fi / 名片解析', () {
    expect(classifyScan('https://example.com'), ScanKind.link);
    expect(classifyScan('WIFI:T:WPA;S:MyNet;P:pass123;;'), ScanKind.wifi);
    expect(
      classifyScan('MECARD:N:张三;TEL:13800000000;EMAIL:a@b.com;;'),
      ScanKind.contact,
    );
    expect(classifyScan('一段普通文字'), ScanKind.text);
    expect(classifyScan(''), ScanKind.text);

    expect(scanKindLabel(ScanKind.link), '网址链接');
    expect(scanKindLabel(ScanKind.wifi), 'Wi-Fi 网络');
    expect(scanKindLabel(ScanKind.contact), '名片信息');
    expect(scanKindLabel(ScanKind.text), '文本内容');

    final wifi = parseScanWifi('WIFI:T:WPA;S:MyNet;P:pa\\;ss;;');
    expect(wifi, isNotNull);
    expect(wifi!['S'], 'MyNet');
    expect(wifi['T'], 'WPA');
    expect(wifi['P'], 'pa;ss');

    expect(parseScanWifi('not wifi'), isNull);
    expect(parseScanWifi('WIFI:'), isNull);

    final contact = parseScanContact('MECARD:N:李四;TEL:13900000000;ORG:拾学;;');
    expect(contact, isNotNull);
    expect(contact!['N'], '李四');
    expect(contact['TEL'], '13900000000');
    expect(contact['ORG'], '拾学');
    expect(parseScanContact('plain'), isNull);
  });

  test('取景框居中正方形，边长受屏宽/屏高双重约束', () {
    final r1 = scanFrameRect(const Size(390, 844));
    expect(r1.width, closeTo(390 * 0.66, 0.01));
    expect(r1.height, closeTo(390 * 0.66, 0.01));
    expect(r1.center.dx, closeTo(195, 0.01));
    expect(r1.center.dy, closeTo(422, 0.01));

    final r2 = scanFrameRect(const Size(844, 390));
    expect(r2.width, closeTo(390 * 0.62, 0.01));
    expect(r2.width, closeTo(r2.height, 0.01));
  });

  test('扫码历史：去重置顶、限制上限、点选与删除', () {
    final app = AppState();
    addTearDown(app.dispose);
    app.onScanDetect('A');
    app.onScanDetect('B');
    app.onScanDetect('A');
    expect(app.scanHistoryItems, ['A', 'B']);

    app.onScanDetect('A');
    expect(app.scanHistoryItems, ['A', 'B']);

    for (var i = 0; i < 20; i++) {
      app.onScanDetect('item-$i');
    }
    expect(app.scanHistoryItems.length, 12);
    expect(app.scanHistoryItems.first, 'item-19');

    app.pickScanHistory('B');
    expect(app.scanRaw, 'B');

    app.removeScanHistory('B');
    expect(app.scanHistoryItems.contains('B'), isFalse);

    app.clearScan();
    expect(app.scanRaw, '');
    app.onScanDetect('B');
    expect(app.scanRaw, 'B');
  });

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

  testWidgets('扫码结果面板：普通文本只显示文字框，不提供复制与填入答疑按钮', (WidgetTester tester) async {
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
    expect(find.byKey(const ValueKey('scan-copy')), findsNothing);
    expect(find.byKey(const ValueKey('scan-to-ask')), findsNothing);
    expect(find.byKey(const ValueKey('scan-open-link')), findsNothing);
  });

  testWidgets('扫描到网址：直接进入应用内 WebView，不再显示结果卡片按钮', (WidgetTester tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    String? opened;
    debugUrlViewBuilder = (url) {
      opened = url;
      return Text('WEBVIEW:$url');
    };
    addTearDown(() => debugUrlViewBuilder = null);
    app.onScanDetect('https://example.com/notes');

    await tester.pumpWidget(ShixueApp(app));
    app.openSheet('scan');
    await tester.pump();
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byKey(const ValueKey('scan-webview')), findsOneWidget);
    expect(find.text('WEBVIEW:https://example.com/notes'), findsOneWidget);
    expect(opened, 'https://example.com/notes');
    expect(find.byKey(const ValueKey('scan-result-card')), findsNothing);
    expect(find.byKey(const ValueKey('scan-open-link')), findsNothing);

    // 返回后清空结果、退出网页视图
    await tester.tap(find.byKey(const ValueKey('scan-web-back')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(app.scanRaw, '');
    expect(find.byKey(const ValueKey('scan-webview')), findsNothing);
  });

  testWidgets('扫码结果面板：网址只显示文本，不提供操作按钮', (WidgetTester tester) async {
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

    expect(find.byKey(const ValueKey('scan-result-text')), findsOneWidget);
    expect(find.text('https://example.com/notes'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-open-link')), findsNothing);
    expect(find.byKey(const ValueKey('scan-copy')), findsNothing);
    expect(find.byKey(const ValueKey('scan-to-ask')), findsNothing);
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

  testWidgets('扫码结果面板：显示类型标签；Wi-Fi 二维码展示网络名与密码', (WidgetTester tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    app.onScanDetect('WIFI:T:WPA;S:MyNet;P:secret;;');

    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(body: Stack(children: [ScanResultPanel(app)])),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const ValueKey('scan-result-kind')), findsOneWidget);
    expect(find.text('Wi-Fi 网络'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-wifi-ssid')), findsOneWidget);
    expect(find.text('MyNet'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-wifi-pass')), findsOneWidget);
    expect(find.text('密码：secret'), findsOneWidget);
    expect(find.text('复制 Wi-Fi'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-to-ask')), findsOneWidget);

    // 点击遮罩空白处收起结果（重建由 AppScope 通知驱动）
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    expect(app.scanRaw, '');
    // 无结果时面板让出画面
    expect(find.byKey(const ValueKey('scan-result-card')), findsNothing);
  });

  testWidgets('扫码结果面板：名片类型展示姓名电话', (WidgetTester tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    app.onScanDetect('MECARD:N:王五;TEL:13512345678;;');

    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(body: Stack(children: [ScanResultPanel(app)])),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('名片信息'), findsOneWidget);
    expect(find.text('姓名：王五'), findsOneWidget);
    expect(find.text('电话：13512345678'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-open-link')), findsNothing);
  });

  testWidgets('扫码结果面板：关闭按钮清空结果', (WidgetTester tester) async {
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

    await tester.tap(find.byKey(const ValueKey('scan-close')));
    await tester.pump();
    expect(app.scanRaw, '');
  });
}
