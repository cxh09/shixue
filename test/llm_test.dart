import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/models.dart';

/// 用本机回环 HTTP 服务模拟 OpenAI 兼容接口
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

Settings _settings(int port, {String vision = ''}) => Settings(
      llmBaseUrl: 'http://127.0.0.1:$port/v1',
      llmKey: 'sk-test',
      llmModel: 'deepseek-chat',
      llmVisionModel: vision,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? prev;
  setUpAll(() {
    prev = HttpOverrides.current;
    // 测试框架默认会把 HttpClient 换成固定返回 400 的假实现，这里恢复真实网络以访问本机回环服务
    HttpOverrides.global = null;
  });
  tearDownAll(() {
    HttpOverrides.global = prev;
  });

  test('isReasoningModel: 识别常见推理 / 思考模型', () {
    expect(Llm.isReasoningModel('deepseek-reasoner'), true);
    expect(Llm.isReasoningModel('DeepSeek-R1'), true);
    expect(Llm.isReasoningModel('deepseek-r1-distill-qwen'), true);
    expect(Llm.isReasoningModel('qwq-32b'), true);
    expect(Llm.isReasoningModel('o1-mini'), true);
    expect(Llm.isReasoningModel('o3-mini'), true);
    expect(Llm.isReasoningModel('gemini-2.5-thinking'), true);
    expect(Llm.isReasoningModel('deepseek-chat'), false);
    expect(Llm.isReasoningModel('gpt-4o'), false);
    expect(Llm.isReasoningModel('gpt-4o-mini'), false);
    expect(Llm.isReasoningModel('qwen-plus'), false);
    expect(Llm.isReasoningModel(''), false);
  });

  test('流式 SSE：逐块累积并通过 onDelta 回调', () async {
    final server = await _serve((req) async {
      await req.drain<void>();
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write('data: {"choices":[{"delta":{"role":"assistant"}}]}\n\n');
      req.response.write('data: {"choices":[{"delta":{"content":"你"}}]}\n\n');
      req.response.write('data: {"choices":[{"delta":{"content":"好"}}]}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final deltas = <String>[];
    final out = await Llm.chat(
      _settings(server.port),
      [
        {'role': 'user', 'content': 'hi'}
      ],
      onDelta: deltas.add,
    );
    expect(out, '你好');
    expect(deltas, ['你', '你好']);
  });

  test('服务端忽略 stream 返回整段 JSON 时自动兼容', () async {
    final server = await _serve((req) async {
      await req.drain<void>();
      req.response.headers.set('content-type', 'application/json; charset=utf-8');
      req.response.write(jsonEncode({
        'choices': [
          {
            'message': {'content': '整段回复'}
          }
        ]
      }));
      await req.response.close();
    });
    addTearDown(server.close);

    final out = await Llm.chat(
      _settings(server.port),
      [
        {'role': 'user', 'content': 'hi'}
      ],
    );
    expect(out, '整段回复');
  });

  test('临时错误 5xx 自动重试一次后成功', () async {
    var count = 0;
    final server = await _serve((req) async {
      await req.drain<void>();
      count++;
      if (count == 1) {
        req.response.statusCode = 503;
        req.response.headers.set('content-type', 'application/json; charset=utf-8');
        req.response.write('{"error":{"message":"busy"}}');
        await req.response.close();
        return;
      }
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write('data: {"choices":[{"delta":{"content":"重试成功"}}]}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final out = await Llm.chat(
      _settings(server.port),
      [
        {'role': 'user', 'content': 'hi'}
      ],
    );
    expect(count, 2);
    expect(out, '重试成功');
  });

  test('401 不重试并给出可读错误', () async {
    var count = 0;
    final server = await _serve((req) async {
      await req.drain<void>();
      count++;
      req.response.statusCode = 401;
      req.response.headers.set('content-type', 'application/json; charset=utf-8');
      req.response.write('{"error":{"message":"invalid api key"}}');
      await req.response.close();
    });
    addTearDown(server.close);

    try {
      await Llm.chat(
        _settings(server.port),
        [
          {'role': 'user', 'content': 'hi'}
        ],
      );
      fail('应当抛出 LlmException');
    } on LlmException catch (e) {
      expect(e.retryable, false);
      expect(e.cancelled, false);
      expect(e.message, contains('API Key 无效'));
      expect(e.message, contains('invalid api key'));
    }
    expect(count, 1);
  });

  test('取消令牌：关闭底层连接立即中断在途请求', () async {
    final server = await _serve((req) async {
      await req.drain<void>();
      // 模拟模型迟迟不返回
      await Future<void>.delayed(const Duration(seconds: 4));
      try {
        req.response.write('data: [DONE]\n\n');
        await req.response.close();
      } catch (_) {}
    });
    addTearDown(server.close);

    final token = LlmCancelToken();
    final started = DateTime.now();
    final fut = Llm.chat(
      _settings(server.port),
      [
        {'role': 'user', 'content': 'hi'}
      ],
      cancel: token,
    );
    Timer(const Duration(milliseconds: 150), token.cancel);
    try {
      await fut;
      fail('应当因取消而抛出 LlmException');
    } on LlmException catch (e) {
      expect(e.cancelled, true);
    }
    final cost = DateTime.now().difference(started).inMilliseconds;
    expect(cost, lessThan(2500));
    expect(token.isCancelled, true);
  });

  test('未填视觉模型时：图片默认随文本模型发送（image_url parts）；Dify 仍拒绝图片', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      final rep = jsonEncode({
        'score': 8,
        'fullScore': 10,
        'isEstimate': false,
        'comment': 'ok',
        'knowledge': ['函数'],
        'errors': [],
        'similar': [],
        'tips': [],
      });
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write('data: ${jsonEncode({'choices': [{'delta': {'content': rep}}]})}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final s = _settings(server.port);
    await Llm.ask(s, const [], '看下这张图', 'data:image/jpeg;base64,AAAA');
    await Llm.single(s, SingleForm(question: '1+1', qImg: 'data:image/jpeg;base64,AAAA'));
    expect(bodies.length, 2);
    for (final b in bodies) {
      expect(b['model'], 'deepseek-chat');
    }
    final askMsg = (bodies[0]['messages'] as List).last as Map;
    final askParts = askMsg['content'] as List;
    expect(askParts.any((p) => p is Map && p['type'] == 'image_url'), true);
    final singleMsg = (bodies[1]['messages'] as List).last as Map;
    final singleParts = singleMsg['content'] as List;
    expect(singleParts.any((p) => p is Map && p['type'] == 'image_url'), true);

    await expectLater(
      Llm.dify(
        s..mode = 'dify',
        SingleForm(question: '1+1', qImg: 'data:image/jpeg;base64,AAAA'),
      ),
      throwsA(predicate(
          (e) => e is LlmException && e.message.contains('Dify 工作流不支持图片'))),
    );
  });

  test('填写视觉模型时：带图请求改用视觉模型，纯文字仍用文本模型', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write('data: {"choices":[{"delta":{"content":"ok"}}]}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final s = _settings(server.port, vision: 'qwen-vl-plus');
    await Llm.ask(s, const [], '看下这张图', 'data:image/jpeg;base64,AAAA');
    await Llm.ask(s, const [], '纯文字问题', '');
    expect(bodies[0]['model'], 'qwen-vl-plus');
    expect(bodies[1]['model'], 'deepseek-chat');
  });

  test('联网搜索开关：开启时请求声明 DeepSeek 联网工具，关闭时不携带 tools', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.headers.set('content-type', 'application/json; charset=utf-8');
      req.response.write(jsonEncode({
        'choices': [
          {
            'message': {'content': 'ok'}
          }
        ]
      }));
      await req.response.close();
    });
    addTearDown(server.close);

    await Llm.chat(
      _settings(server.port),
      [
        {'role': 'user', 'content': 'hi'}
      ],
      stream: false,
    );
    expect(bodies.first.containsKey('tools'), false);

    final s = _settings(server.port)..llmWebSearch = true;
    await Llm.chat(
      s,
      [
        {'role': 'user', 'content': '今天有什么新闻'}
      ],
      stream: false,
    );
    final tools = bodies.last['tools'] as List;
    expect(
      tools,
      [
        {'type': 'deepseek_web_search'},
        {'type': 'deepseek_read_url'},
      ],
    );
  });

  test('Llm.similar：根据原题与错因按需生成 2~3 道相似题', () async {
    Map<String, dynamic>? body;
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      body = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      req.response.headers.set('content-type', 'application/json; charset=utf-8');
      req.response.write(jsonEncode({
        'choices': [
          {
            'message': {
              'content': jsonEncode([
                {'stem': '求 f(x) = x³ − 3x 的单调区间。', 'kp': '导数与单调性', 'level': '基础 · 同型'},
                {'stem': '讨论 f(x) = x³ − 3ax + 1 的单调性。', 'kp': '含参分类讨论', 'level': '提升 · 变式'},
              ])
            }
          }
        ]
      }));
      await req.response.close();
    });
    addTearDown(server.close);

    final rep = SingleReport(
      score: 6,
      fullScore: 12,
      errors: [
        ReportError(title: '符号对应反了', detail: 'f\'(x) > 0 对应递增')
      ],
      knowledge: ['导数与单调性'],
    );
    final list = await Llm.similar(
      _settings(server.port),
      rep,
      SingleForm(question: '已知 f(x) = x³ − 3x² + 1，求单调区间。', answer: '略'),
    );
    expect(list.length, 2);
    expect(list.first.kp, '导数与单调性');
    expect(list.first.level, '基础 · 同型');
    expect(list.last.level, '提升 · 变式');
    expect(body!['model'], 'deepseek-chat');
    expect(body!['stream'], false);
    final userContent = ((body!['messages'] as List).last as Map)['content'] as String;
    expect(userContent, contains('已知 f(x) = x³ − 3x² + 1'));
    expect(userContent, contains('符号对应反了'));
  });
  test('开发者日志：采集请求与响应并对密钥打码', () async {
    final server = await _serve((req) async {
      await req.drain<void>();
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write('data: {"choices":[{"delta":{"content":"OK"}}]}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final logs = <LlmLog>[];
    Llm.debugSink = logs.add;
    try {
      final out = await Llm.chat(
        _settings(server.port),
        [
          {
            'role': 'user',
            'content': 'hi',
            'api_key': 'sk-test'
          }
        ],
      );
      expect(out, 'OK');
    } finally {
      Llm.debugSink = null;
    }
    expect(logs, isNotEmpty);
    final log = logs.first;
    expect(log.ok, isTrue);
    expect(log.status, 200);
    expect(log.tag, '对话请求');
    expect(log.headers, contains('Bearer ***'));
    expect(log.headers, isNot(contains('sk-test')));
    expect(log.request, contains('"api_key":"***"'));
    expect(log.request, isNot(contains('sk-test')));
    expect(log.response, contains('data:'));
    expect(log.ms, greaterThanOrEqualTo(0));
  });

  test('chat 规范化：丢弃开头 assistant、合并连续 assistant', () async {
    Map? captured;
    final server = await _serve((req) async {
      captured = jsonDecode(await utf8.decoder.bind(req).join());
      req.response.headers.set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write('data: ${jsonEncode({'choices': [{'delta': {'content': 'OK'}}]})}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    await Llm.chat(
      _settings(server.port),
      [
        {'role': 'system', 'content': 'sys'},
        {'role': 'assistant', 'content': '欢迎语'}, // 应丢弃
        {'role': 'user', 'content': '第一问'},
        {'role': 'assistant', 'content': '答1'},
        {'role': 'assistant', 'content': '答2'}, // 应合并到答1
        {'role': 'user', 'content': '第二问'},
      ],
    );

    final msgs = (captured!['messages'] as List).cast<Map>();
    expect(msgs.first['role'], 'system');
    expect(msgs[1]['role'], 'user');
    expect(msgs[1]['content'], '第一问');
    expect(msgs[2]['role'], 'assistant');
    expect(msgs[2]['content'], contains('答1'));
    expect(msgs[2]['content'], contains('答2'));
    // 无连续 assistant、无开头 assistant
    for (var i = 1; i < msgs.length; i++) {
      if (msgs[i]['role'] == 'assistant') {
        expect(msgs[i - 1]['role'], 'user');
      }
    }
  });

}
