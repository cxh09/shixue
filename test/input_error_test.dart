import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/engine.dart';
import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/tabs/ask.dart';

Future<HttpServer> _serve(Future<void> Function(HttpRequest req) handler) async {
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

  HttpOverrides? prev;
  setUpAll(() {
    prev = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() {
    HttpOverrides.global = prev;
  });

  test('invalidInputMessage：提取 error / inputError / invalidInput 字段', () {
    expect(invalidInputMessage({'error': ' 图片看不清 '}), '图片看不清');
    expect(invalidInputMessage({'inputError': '内容无关'}), '内容无关');
    expect(invalidInputMessage({'invalidInput': '空白'}), '空白');
    expect(invalidInputMessage({'error': ''}), isNull);
    expect(invalidInputMessage({'score': 8}), isNull);
    expect(invalidInputMessage('not a map'), isNull);
    expect(
        invalidInputMessage({'error': {'message': '反光严重'}}), '反光严重');
  });

  test('normalizeReport / normalizeExamReport：error 字段抛 InvalidInputException', () {
    expect(
      () => normalizeReport({'error': '题目照片拍糊了，请重新上传'}),
      throwsA(predicate((e) =>
          e is InvalidInputException && e.message.contains('重新上传'))),
    );
    expect(
      () => normalizeExamReport({'error': '作答区域是空白的'}),
      throwsA(predicate((e) =>
          e is InvalidInputException && e.message.contains('空白'))),
    );
    // 正常报告仍可解析，不受影响
    final rep = normalizeReport({'score': 9, 'fullScore': 10, 'comment': 'ok'});
    expect(rep.score, 9);
  });

  test('Llm.single：模型返回 error 时抛出 InvalidInputException（端到端）', () async {
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      final payload = jsonEncode({'error': '题目照片太模糊，无法辨认，请重新上传清晰照片'});
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write('data: ${jsonEncode({'choices': [
        {'delta': {'content': payload}}
      ]})}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    await expectLater(
      Llm.single(_settings(server.port), SingleForm(question: '题目')),
      throwsA(predicate((e) =>
          e is InvalidInputException && e.message.contains('重新上传'))),
    );
  });

  test('提示词包含上传异常处理规则（源码层）', () {
    final src = File('lib/llm.dart').readAsStringSync();
    expect(src.contains('上传异常处理'), isTrue);
    expect(src.contains('禁止'), isTrue);
    expect(src.contains('[INPUT_ERROR]'), isTrue);
  });

  testWidgets('答疑收到 [INPUT_ERROR] 回复时显示错误提示条且正文不含标记',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await app.init();
    });
    // 模拟 AI 已返回的异常回复（同步写消息，绕过网络）
    app.ask.messages.add(ChatMsg(role: 'user', text: '（图片）'));
    app.ask.inputError = '这张图片比较模糊，请重新拍一张清晰的照片上传';
    app.ask.messages.add(ChatMsg(
        role: 'ai', text: '这张图片比较模糊，请重新拍一张清晰的照片上传'));
    app.switchTab('ask');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(AskTab), findsOneWidget);
    expect(find.text('无法辨认图片内容'), findsOneWidget);
    expect(find.text('这张图片比较模糊，请重新拍一张清晰的照片上传'), findsWidgets);

    // 关闭提示条后消失
    await tester.tap(find.byKey(const ValueKey('input-error-dismiss')));
    await tester.pump();
    expect(app.ask.inputError, isEmpty);
    expect(find.text('无法辨认图片内容'), findsNothing);
    app.dispose();
  });
}
