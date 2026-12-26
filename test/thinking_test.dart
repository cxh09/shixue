import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

Future<HttpServer> _serve(
  Future<void> Function(HttpRequest req) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    try {
      await handler(req);
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  });
  return server;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? prev;
  setUpAll(() {
    prev = HttpOverrides.current;
    // 恢复真实网络以访问本机回环模拟接口
    HttpOverrides.global = null;
  });
  tearDownAll(() {
    HttpOverrides.global = prev;
  });

  test('答疑流式：思考过程实时累积到消息，回答完成后保留', () async {
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      req.response.write(
        'data: {"choices":[{"delta":{"reasoning_content":"先判断"}}]}\n\n',
      );
      req.response.write(
        'data: {"choices":[{"delta":{"reasoning_content":"题意"}}]}\n\n',
      );
      req.response.write('data: {"choices":[{"delta":{"content":"最终"}}]}\n\n');
      req.response.write('data: {"choices":[{"delta":{"content":"答案"}}]}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.settings
      ..mode = 'llm'
      ..llmBaseUrl = 'http://127.0.0.1:${server.port}/v1'
      ..llmKey = 'sk-test'
      ..llmModel = 'deepseek-chat'
      ..llmThinking = true;

    await app.sendAsk('这题怎么做');
    final last = app.ask.messages.last;
    expect(last.role, 'ai');
    expect(last.error, isFalse);
    expect(last.text, '最终答案');
    expect(last.reasoning, '先判断题意');
    expect(last.reasoningActive, isFalse);
    expect(last.reasoningMs, greaterThanOrEqualTo(0));
    // 持久化 JSON 中包含思考过程
    expect(last.toJson()['reasoning'], '先判断题意');
    app.dispose();
  });

  testWidgets('答疑页面展示思考过程：思考中展开，结束后自动折叠可手动展开', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages.add(ChatMsg(role: 'user', text: '求解'));
    final m = ChatMsg(
      role: 'ai',
      text: '',
      reasoning: '先分析题意，再列出方程',
      reasoningActive: true,
    );
    app.ask.messages.add(m);
    app.switchTab('ask');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    // 思考中：展开显示思考内容，正文为空时不显示消息操作栏
    expect(find.textContaining('深度思考中'), findsOneWidget);
    expect(find.textContaining('秒'), findsOneWidget);
    expect(find.byKey(const ValueKey('thinking-body')), findsOneWidget);
    expect(find.text('先分析题意，再列出方程'), findsOneWidget);
    expect(find.byIcon(LucideIcons.copy), findsNothing);

    // 回答开始：自动折叠为一行摘要
    m.reasoningActive = false;
    m.reasoningMs = 2000;
    m.text = '答案：x=2';
    app.touch();
    await tester.pump();
    expect(find.text('已深度思考（2 秒）'), findsOneWidget);
    expect(find.byKey(const ValueKey('thinking-body')), findsNothing);
    expect(find.textContaining('答案：x=2', findRichText: true), findsOneWidget);
    expect(find.byIcon(LucideIcons.copy), findsOneWidget);

    // 点击标题展开思考内容，再次点击收起
    await tester.tap(find.byKey(const ValueKey('thinking-toggle')));
    await tester.pump();
    expect(find.byKey(const ValueKey('thinking-body')), findsOneWidget);
    expect(find.text('先分析题意，再列出方程'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('thinking-toggle')));
    await tester.pump();
    expect(find.byKey(const ValueKey('thinking-body')), findsNothing);

    app.dispose();
  });

  testWidgets('思考中显示已思考秒数（含累计耗时），标题与内容之间有间距', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages.add(ChatMsg(role: 'user', text: '求解'));
    final m = ChatMsg(
      role: 'ai',
      text: '',
      reasoning: '先分析题意，再列出方程',
      reasoningMs: 3000,
      reasoningActive: true,
      reasoningStartedAt: DateTime.now(),
    );
    app.ask.messages.add(m);
    app.switchTab('ask');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    // 进行中：展示此前累计耗时，并实时换算当前秒数
    expect(find.text('深度思考中（3 秒）'), findsOneWidget);

    // 标题与思考内容框之间留出间距
    final titleBottom = tester
        .getBottomLeft(find.byKey(const ValueKey('thinking-title')))
        .dy;
    final bodyTop = tester
        .getTopLeft(find.byKey(const ValueKey('thinking-body')))
        .dy;
    expect(bodyTop - titleBottom, greaterThanOrEqualTo(8));

    // 思考结束后展示总耗时
    m.reasoningActive = false;
    m.reasoningStartedAt = null;
    m.reasoningMs = 5000;
    m.text = '答案：x=2';
    app.touch();
    await tester.pump();
    expect(find.text('已深度思考（5 秒）'), findsOneWidget);
    expect(find.byKey(const ValueKey('thinking-body')), findsNothing);

    app.dispose();
  });

  testWidgets('设置页提供深度思考开关，默认开启且可关闭', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.switchTab('mine');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    expect(app.settingsDraft.llmThinking, isTrue);
    app.openSettings();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // 滚动到模型接入的深度思考开关
    final strip = find.byKey(const ValueKey('llm-thinking'));
    await tester.ensureVisible(strip);
    await tester.pump();
    expect(find.text('深度思考'), findsWidgets);
    expect(
      find.descendant(of: strip, matching: find.text('开启')),
      findsOneWidget,
    );
    await tester.tap(find.descendant(of: strip, matching: find.text('关闭')));
    await tester.pump();
    expect(app.settingsDraft.llmThinking, isFalse);
    app.dispose();
  });
}
