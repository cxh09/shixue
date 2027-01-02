import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';

void main() {
  tearDown(() {
    debugUrlViewBuilder = null;
    debugHtmlViewBuilder = null;
  });

  testWidgets('设备检测：常用工具提供网络测速与 WebView 检测并应用内打开', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 1400 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    String? seenUrl;
    String? seenHtml;
    debugUrlViewBuilder = (url) {
      seenUrl = url;
      return const SizedBox(key: ValueKey('fake-url-view'));
    };
    debugHtmlViewBuilder = (html, {key}) {
      seenHtml = html;
      return const SizedBox(key: ValueKey('fake-html-view'));
    };

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 200));
    app.openSheet('device');
    await tester.pump(const Duration(milliseconds: 300));

    // 「常用工具」与「能力检测」同级别栏目
    expect(find.text('能力检测'), findsOneWidget);
    expect(find.text('常用工具'), findsOneWidget);
    final netRow = find.byKey(const ValueKey('device-tool-network'));
    final wvRow = find.byKey(const ValueKey('device-tool-webview'));
    expect(netRow, findsOneWidget);
    expect(wvRow, findsOneWidget);

    // 网络测速：应用内 WebView 打开 m.speedtest.cn
    await tester.ensureVisible(netRow);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(netRow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('web-tool-page')), findsOneWidget);
    expect(seenUrl, 'https://m.speedtest.cn/');
    expect(find.byKey(const ValueKey('fake-url-view')), findsOneWidget);
    expect(find.text('网络测速'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('web-tool-back')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // WebView 检测：加载内置 webview_info.html
    await tester.ensureVisible(wvRow);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(wvRow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('web-tool-page')), findsOneWidget);
    expect(seenHtml, isNotNull);
    expect(seenHtml, contains('WebView 环境信息查询'));
    expect(find.byKey(const ValueKey('fake-html-view')), findsOneWidget);
    // 无标题栏，仅悬浮返回按钮；点它直接退出页面
    expect(find.byKey(const ValueKey('web-tool-back')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('web-tool-back')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey('web-tool-page')), findsNothing);

    app.dispose();
  });
}
