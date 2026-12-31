import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/llm.dart';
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

Settings _settings(int port) => Settings(
  llmBaseUrl: 'http://127.0.0.1:$port/v1',
  llmKey: 'sk-test',
  llmModel: 'deepseek-chat',
);

String _sse(Map<String, dynamic> chunk) => 'data: ${jsonEncode(chunk)}\n\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => HttpOverrides.global = null);
  tearDown(() => Llm.setAppForeground(true));

  test('输出中切换会话：AI 在后台继续生成并写回原会话，切回可看到完整回复', () async {
    await AppStore.clearData();
    final gate = Completer<void>();
    var requests = 0;
    final server = await _serve((req) async {
      await req.drain<void>();
      requests++;
      req.response.bufferOutput = false;
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {'delta': {'content': '前半段'}},
        ],
      }));
      await req.response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      // 卡住等测试切换会话后再放行，确保切换发生在输出过程中
      await gate.future;
      req.response.write(_sse({
        'choices': [
          {'delta': {'content': '后半段'}},
        ],
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final app = AppState();
    await app.init();
    addTearDown(app.dispose);
    app.settings = _settings(server.port);

    final firstId = app.currentAskId;
    final sendFuture = app.sendAsk('这道函数题怎么做');
    // 等首段流式内容到达，确认正在输出
    for (var i = 0; i < 40 && !app.ask.messages.last.text.contains('前半段'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(app.ask.messages.last.text, contains('前半段'));
    expect(app.ask.asking, isTrue);
    expect(app.isAskRunning(firstId), isTrue);

    // 输出中途新建会话（旧会话自动保留）
    app.newAskSession();
    final secondId = app.currentAskId;
    expect(secondId, isNot(firstId));
    expect(app.ask.asking, isFalse, reason: '新会话自身没有在生成');
    expect(app.isAskRunning(firstId), isTrue, reason: '旧会话仍在后台生成');

    // 放行后台请求收尾
    gate.complete();
    await sendFuture;

    // 请求只发了一次、没有因切换会话被取消重发
    expect(requests, 1);
    expect(app.isAskRunning(firstId), isFalse);

    // 切回原会话，能看到完整回复
    app.openAskSession(firstId);
    final reply = app.ask.messages.last;
    expect(reply.text, contains('前半段'));
    expect(reply.text, contains('后半段'));
    expect(reply.error, isFalse);
    expect(app.toast.text, isNot('请求中断'));
  });

  test('删除正在后台生成的会话会取消其请求，不影响其他会话', () async {
    await AppStore.clearData();
    final gate = Completer<void>();
    final server = await _serve((req) async {
      await req.drain<void>();
      req.response.bufferOutput = false;
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {'delta': {'content': '开头'}},
        ],
      }));
      await req.response.flush();
      await gate.future;
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
      return server.close(force: true);
    });

    final app = AppState();
    await app.init();
    addTearDown(app.dispose);
    app.settings = _settings(server.port);
    final firstId = app.currentAskId;
    final sendFuture = app.sendAsk('问题一');
    for (var i = 0; i < 40 && !app.ask.messages.last.text.contains('开头'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(app.isAskRunning(firstId), isTrue);

    app.newAskSession();
    app.deleteAskSession(firstId);
    expect(app.isAskRunning(firstId), isFalse);
    gate.complete();
    await sendFuture;
    expect(app.ask.asking, isFalse);
  });
}
