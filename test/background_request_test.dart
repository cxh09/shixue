import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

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
      llmThinking: false,
    );

String _sse(Map<String, dynamic> chunk) => 'data: ${jsonEncode(chunk)}\n\n';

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
  setUp(() => Llm.setAppForeground(true));
  tearDown(() => Llm.setAppForeground(true));

  test('后台期间失败的请求不自动重试，也不会重新发起请求', () async {
    var count = 0;
    final server = await _serve((req) async {
      await req.drain<void>();
      count++;
      req.response.statusCode = 503;
      req.response.headers.set('content-type', 'application/json; charset=utf-8');
      req.response.write('{"error":{"message":"busy"}}');
      await req.response.close();
    });
    addTearDown(server.close);

    Llm.setAppForeground(false);
    await expectLater(
      Llm.chat(
        _settings(server.port),
        [
          {'role': 'user', 'content': 'hi'}
        ],
      ),
      throwsA(isA<LlmException>().having((e) => e.message, 'message', '请求中断')),
    );
    expect(count, 1);
  });

  test('请求中途切过后台（已回到前台）同样不重试', () async {
    var count = 0;
    final server = await _serve((req) async {
      await req.drain<void>();
      count++;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      req.response.statusCode = 503;
      req.response.headers.set('content-type', 'application/json; charset=utf-8');
      req.response.write('{"error":{"message":"busy"}}');
      await req.response.close();
    });
    addTearDown(server.close);

    final fut = Llm.chat(
      _settings(server.port),
      [
        {'role': 'user', 'content': 'hi'}
      ],
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    Llm.setAppForeground(false);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    Llm.setAppForeground(true);

    await expectLater(
      fut,
      throwsA(isA<LlmException>().having((e) => e.message, 'message', '请求中断')),
    );
    expect(count, 1);
  });

  test('后台停留的时间不计入超时，切回前台后请求仍能正常完成', () async {
    final server = await _serve((req) async {
      await req.drain<void>();
      // 总耗时 1.5s，但中间 0.9s 在后台：前台累计时长不足 1s，不应超时
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': '后台回来仍在'}
          }
        ]
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final fut = Llm.chat(
      _settings(server.port),
      [
        {'role': 'user', 'content': 'hi'}
      ],
      timeout: 1,
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    Llm.setAppForeground(false);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    Llm.setAppForeground(true);
    final out = await fut;
    expect(out, '后台回来仍在');
  });

  test('已产生思考内容的请求不因超时自动重试', () async {
    var count = 0;
    final hold = Completer<void>();
    final server = await _serve((req) async {
      await req.drain<void>();
      count++;
      req.response.bufferOutput = false;
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'reasoning_content': '先分析题意'}
          }
        ]
      }));
      await req.response.flush();
      await hold.future;
    });
    addTearDown(() {
      if (!hold.isCompleted) hold.complete();
      return server.close(force: true);
    });

    Object? err;
    try {
      await Llm.chat(
        _settings(server.port),
        [
          {'role': 'user', 'content': 'hi'}
        ],
        timeout: 1,
      );
    } catch (e) {
      err = e;
    }
    // 本身是可重试的超时错误，但已经输出了思考内容，不能再从头重来
    expect(err, isA<LlmException>());
    expect((err as LlmException).message, '请求超时');
    expect(err.retryable, isTrue);
    expect(count, 1);
  });

  test('生命周期回调同步前后台状态', () async {
    final app = AppState();
    addTearDown(app.dispose);
    final epoch = Llm.backgroundEpoch;
    app.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(Llm.appForeground, isFalse);
    expect(Llm.backgroundEpoch, epoch + 1);
    app.didChangeAppLifecycleState(AppLifecycleState.hidden);
    expect(Llm.backgroundEpoch, epoch + 1);
    app.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(Llm.appForeground, isTrue);
    expect(Llm.backgroundEpoch, epoch + 1);
  });

  test('答疑：后台中断后只请求一次并提示请求中断', () async {
    await AppStore.clearData();
    var count = 0;
    final server = await _serve((req) async {
      await req.drain<void>();
      count++;
      req.response.statusCode = 503;
      req.response.headers.set('content-type', 'application/json; charset=utf-8');
      req.response.write('{"error":{"message":"busy"}}');
      await req.response.close();
    });
    addTearDown(server.close);
    final app = AppState();
    await app.init();
    addTearDown(app.dispose);
    app.settings = _settings(server.port);

    Llm.setAppForeground(false);
    await app.sendAsk('这道题怎么做');
    expect(count, 1);
    final last = app.ask.messages.last;
    expect(last.error, isTrue);
    expect(last.text, '请求中断');
    expect(app.toast.text, '请求中断');
  });
}
