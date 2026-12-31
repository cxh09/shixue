import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/models.dart';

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

Future<void> _sseDone(HttpResponse resp) async {
  resp.headers.set('content-type', 'text/event-stream; charset=utf-8');
  resp.write('data: ${jsonEncode({
        'choices': [
          {'delta': {'content': '你好'}},
        ],
      })}\n\n');
  resp.write('data: [DONE]\n\n');
  await resp.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? prev;
  setUpAll(() {
    prev = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() {
    HttpOverrides.global = prev;
    Llm.onGeneratingChanged = null;
  });

  setUp(() {
    Llm.onGeneratingChanged = null;
  });

  test('AI 流式请求期间开启保活，结束后自动关闭', () async {
    final events = <bool>[];
    Llm.onGeneratingChanged = events.add;
    final server = await _serve((req) async => _sseDone(req.response));
    addTearDown(server.close);

    final reply = await Llm.ask(_settings(server.port), const [], '你好', '');
    expect(reply.text, '你好');
    expect(events, [true]);

    await Future<void>.delayed(const Duration(milliseconds: 1400));
    expect(events, [true, false]);
  });

  test('并发请求：全部结束前不提前关闭保活', () async {
    final events = <bool>[];
    Llm.onGeneratingChanged = events.add;
    final gates = [Completer<void>(), Completer<void>()];
    var n = 0;
    final server = await _serve((req) async {
      final g = gates[n++];
      await g.future;
      await _sseDone(req.response);
    });
    addTearDown(server.close);

    final s = _settings(server.port);
    final f1 = Llm.ask(s, const [], '第一个', '');
    final f2 = Llm.ask(s, const [], '第二个', '');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(events, [true]);

    gates[0].complete();
    await f1;
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    // 第二个请求仍在进行，保活不能关
    expect(events, [true]);

    gates[1].complete();
    await f2;
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    expect(events, [true, false]);
  });

  test('请求失败也会释放保活，不会残留前台服务', () async {
    final events = <bool>[];
    Llm.onGeneratingChanged = events.add;
    final server = await _serve((req) async {
      req.response.statusCode = 500;
      req.response.write('{"error":"boom"}');
      await req.response.close();
    });
    addTearDown(server.close);

    await expectLater(
      Llm.ask(_settings(server.port), const [], '你好', ''),
      throwsA(isA<LlmException>()),
    );
    // 可重试错误会再次发起请求；两次请求间隔小于防抖窗口，保活不应中途关闭
    expect(events, isNotEmpty);
    expect(events.first, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(events.contains(false), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    expect(events.last, isFalse);
  });
}
