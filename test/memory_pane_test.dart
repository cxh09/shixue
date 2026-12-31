import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/widgets.dart';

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

Settings _settings(int port) => Settings(
  llmBaseUrl: 'http://127.0.0.1:$port/v1',
  llmKey: 'sk-test',
  llmModel: 'deepseek-chat',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => HttpOverrides.global = null);

  tearDown(() => Llm.memoryContextProvider = null);

  test('个人描述持久化与 Memory 工具只读约束', () async {
    final app = AppState();
    await AppStore.clearData();
    await app.init();
    addTearDown(app.dispose);

    expect(app.personalDescription, '');
    app.setPersonalDescription('  高三理科生，函数易失分  ');
    expect(app.personalDescription, '高三理科生，函数易失分');
    // 重新加载后仍在（等待异步落盘完成，避免测试竞态）
    await app.saveNow();
    final restored = AppState();
    await restored.init();
    addTearDown(restored.dispose);
    expect(restored.personalDescription, '高三理科生，函数易失分');

    // AI 试图通过 Memory 工具修改个人描述会被拒绝
    final res = jsonDecode(app.runMemoryTool(jsonEncode({
      'action': 'add',
      'kind': 'personal',
      'content': '改成别的描述',
    }))) as Map;
    expect(res['ok'], isFalse);
    expect(app.personalDescription, '高三理科生，函数易失分');
    expect(app.agentMemoryNotes, isEmpty);

    // 但正常补充薄弱点信息是允许的
    final ok = jsonDecode(app.runMemoryTool(jsonEncode({
      'action': 'add',
      'kind': 'weakness',
      'content': '解析几何计算慢',
    }))) as Map;
    expect(ok['ok'], isTrue);
    expect(app.agentMemoryNotes, hasLength(1));
  });

  test('记忆上下文含「个人描述」与「薄弱点信息」两段，并随每次 AI 请求附上', () async {
    final captured = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
      captured.add(Map<String, dynamic>.from(body));
      if (body['stream'] == false) {
        req.response.headers.set('content-type', 'application/json');
        req.response.write(jsonEncode({
          'choices': [{'message': {'content': '[{"subject":"数学","kp":"导数","stem":"求 y=x^2 的导数","level":"★★★☆☆","time":"5 分钟","reason":"巩固导数","answer":"2x","analysis":"幂函数求导"}]'}}],
        }));
      } else {
        req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
        req.response.write('data: ${jsonEncode({'choices': [{'delta': {'content': 'OK'}}]})}\n\n');
        req.response.write('data: [DONE]\n\n');
      }
      await req.response.close();
    });
    addTearDown(server.close);

    final app = AppState();
    await AppStore.clearData();
    await app.init();
    addTearDown(app.dispose);
    app.setPersonalDescription('我是高三学生，喜欢简洁讲解');
    app.runMemoryTool(jsonEncode({
      'action': 'add',
      'kind': 'weakness',
      'content': '导数恒成立问题',
    }));

    final summary = app.memoryPromptSummary();
    expect(summary, contains('【用户个人描述'));
    expect(summary, contains('我是高三学生，喜欢简洁讲解'));
    expect(summary, contains('严禁通过 Memory 工具修改'));
    expect(summary, contains('【薄弱点信息'));
    expect(summary, contains('导数恒成立问题'));

    final s = _settings(server.port);
    // 多个不同入口（普通对话 / 自由答疑）都自动带上
    await Llm.chat(s, [
      {'role': 'system', 'content': 'sys'},
      {'role': 'user', 'content': '你好'},
    ]);
    await Llm.ask(s, const [], '你好', '');

    expect(captured, hasLength(2));
    for (final payload in captured) {
      final msgs = (payload['messages'] as List).cast<Map>();
      final sys = msgs.where((m) => m['role'] == 'system').map((m) => '${m['content']}').join('\n');
      expect(sys, contains('我是高三学生，喜欢简洁讲解'));
      expect(sys, contains('导数恒成立问题'));
    }
  });

  testWidgets('我的页「记忆」入口：个人描述可编辑保存并展示薄弱点信息，无空状态插画', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    app.settings.devMode = true;
    app.tab = 'mine';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('memory-entry-row')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('个人描述'), findsOneWidget);
    expect(find.text('自己设定 · AI 只读'), findsNothing);
    expect(find.text('每次对话都会附上'), findsNothing);
    expect(find.text('保存'), findsOneWidget);
    expect(find.byType(CatBotArt), findsNothing);
    expect(find.text('薄弱点信息'), findsOneWidget);
    expect(find.byKey(const ValueKey('daily-personal-desc-input')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('daily-personal-desc-input')),
      '高三学生，偏向图像理解',
    );
    await tester.tap(find.byKey(const ValueKey('daily-personal-desc-save')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.personalDescription, '高三学生，偏向图像理解');
    expect(find.text('已保存'), findsOneWidget);
  });
}
