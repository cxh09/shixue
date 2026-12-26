import 'dart:convert';
import 'dart:io';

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

  test('回归：Llm.ask 不应重复裁掉最近一轮历史', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.headers
          .set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': 'ok'}
          }
        ]
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final prior = [
      ChatMsg(role: 'user', text: '第一问'),
      ChatMsg(role: 'ai', text: '第一答'),
      ChatMsg(role: 'user', text: '第二问'),
      ChatMsg(role: 'ai', text: '第二答'),
    ];
    await Llm.ask(_settings(server.port), prior, '第三问', '');
    final msgs = (bodies.single['messages'] as List).cast<Map>();
    final joined = msgs.map((m) => '${m['role']}:${m['content']}').join('\n');
    expect(joined, contains('第二问'));
    expect(joined, contains('第二答'));
  });

  test('回归：仅函数图像的 AI 历史不应被丢弃', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.headers
          .set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': 'ok'}
          }
        ]
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final prior = [
      ChatMsg(role: 'user', text: '画个二次函数'),
      ChatMsg(role: 'ai', text: '', plot: 'quad'),
    ];
    await Llm.ask(_settings(server.port), prior, '顶点在哪', '');
    final msgs = (bodies.single['messages'] as List).cast<Map>();
    expect(msgs.where((m) => m['role'] == 'assistant').length, 1);
  });

  test('回归：有正文但被 length 截断时应报错而不是静默成功', () async {
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers
          .set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': '这是一段还没写完的回答'}
          }
        ]
      }));
      req.response.write(_sse({
        'choices': [
          {'delta': {}, 'finish_reason': 'length'}
        ]
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    await expectLater(
      Llm.ask(_settings(server.port), const [], '问题', ''),
      throwsA(isA<LlmException>()),
    );
  });

  test('回归：工具参数被 length 截断时不应把半截 HTML 当成功结果', () async {
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers
          .set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'call_0',
                  'type': 'function',
                  'function': {
                    'name': 'render_html',
                    'arguments': '{"title":"演示","html":"<div id=\\"a\\">半截',
                  }
                }
              ]
            }
          }
        ]
      }));
      req.response.write(_sse({
        'choices': [
          {'delta': {}, 'finish_reason': 'length'}
        ]
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    await expectLater(
      Llm.ask(_settings(server.port), const [], '做个演示', ''),
      throwsA(isA<LlmException>()),
    );
  });

  test('回归：连续收藏不同演示时 id 不应冲突', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.toggleHtmlFav('演示一', '<div>one</div>');
    app.toggleHtmlFav('演示二', '<div>two</div>');
    expect(app.htmlFavs, hasLength(2));
    expect(app.htmlFavs[0].id, isNot(app.htmlFavs[1].id));
    // 提示文案应指向「应用」页
    expect(app.toast.text, '已收藏');
    // 删除第一条不应影响第二条
    final firstId = app.htmlFavs[0].id;
    app.removeHtmlFav(firstId);
    expect(app.htmlFavs, hasLength(1));
    expect(app.htmlFavs.single.title, '演示一');
    app.dispose();
  });

  test('回归：答疑多轮请求保留上一轮上下文', () async {
    await AppStore.clearData();
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.headers
          .set('content-type', 'text/event-stream; charset=utf-8');
      final n = bodies.length;
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': '第$n轮回答'}
          }
        ]
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final app = AppState();
    await app.init();
    app.settings = _settings(server.port);
    await app.sendAsk('第一问');
    await app.sendAsk('第二问');
    final second = (bodies[1]['messages'] as List).cast<Map>();
    final joined = second.map((m) => '${m['role']}:${m['content']}').join('\n');
    expect(joined, contains('第一问'));
    expect(joined, contains('第1轮回答'));
    expect(joined, contains('第二问'));
    app.dispose();
  });

  test('请求失败后保留用户问题与错误消息，且序列化不丢信息', () async {
    await AppStore.clearData();
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.statusCode = 401;
      req.response.write('{"error":{"message":"bad key"}}');
      await req.response.close();
    });
    addTearDown(server.close);

    final app = AppState();
    await app.init();
    app.settings = _settings(server.port);
    await app.sendAsk('这道题怎么做');
    final userMsg = app.ask.messages
        .firstWhere((m) => m.role == 'user' && m.text == '这道题怎么做');
    expect(userMsg.text, '这道题怎么做');
    final err = app.ask.messages.last;
    expect(err.error, isTrue);
    expect(err.text, '请求失败');
    // 错误卡片不应带不完整的工具结果
    expect(err.html, isEmpty);
    expect(err.plot, isNull);
    expect(err.askQuestion, isEmpty);
    // 序列化往返保留错误标记与用户问题
    expect(ChatMsg.fromJson(err.toJson()).error, isTrue);
    expect(ChatMsg.fromJson(userMsg.toJson()).text, '这道题怎么做');
    app.dispose();
  });

  test('回归：工具被截断报错时不留半截演示数据', () async {
    await AppStore.clearData();
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers
          .set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'call_0',
                  'type': 'function',
                  'function': {
                    'name': 'render_html',
                    'arguments': '{"title":"演示","html":"<div>半截',
                  }
                }
              ]
            }
          }
        ]
      }));
      req.response.write(_sse({
        'choices': [
          {'delta': {}, 'finish_reason': 'length'}
        ]
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final app = AppState();
    await app.init();
    app.settings = _settings(server.port);
    await app.sendAsk('做个演示');
    final m = app.ask.messages.last;
    expect(m.error, isTrue);
    expect(m.html, isEmpty);
    app.dispose();
  });

  test('回归：失败的错误消息不进入多轮上下文，连续提问可正常发送', () async {
    await AppStore.clearData();
    final bodies = <Map<String, dynamic>>[];
    var n = 0;
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      n++;
      if (n == 1) {
        req.response.statusCode = 401;
        req.response.write('{"error":{"message":"bad key"}}');
        await req.response.close();
        return;
      }
      req.response.headers
          .set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': '好的'}
          }
        ]
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final app = AppState();
    await app.init();
    app.settings = _settings(server.port);
    await app.sendAsk('第一问');
    expect(app.ask.messages.last.error, isTrue);
    await app.sendAsk('第二问');
    final msgs = (bodies[1]['messages'] as List).cast<Map>();
    final joined = msgs.map((m) => '${m['role']}:${m['content']}').join('\n');
    expect(joined, isNot(contains('调用失败')));
    expect(msgs.where((m) => m['role'] == 'assistant').length, 0);
    // 跳过错误消息后相邻的两条 user 应合并，兼容要求角色交替的接口
    final users = msgs.where((m) => m['role'] == 'user').toList();
    expect(users.length, 1);
    expect('${users.single['content']}', contains('第一问'));
    expect('${users.single['content']}', contains('第二问'));
    app.dispose();
  });

  test('回归：讲题历史不把失败提示发给模型', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.headers
          .set('content-type', 'text/event-stream; charset=utf-8');
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': '讲解'}
          }
        ]
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    await Llm.tutor(
      _settings(server.port),
      [
        {'type': 'text', 'text': '题目'}
      ],
      [
        ChatMsg(role: 'user', text: '第一问'),
        ChatMsg(role: 'ai', text: '大模型调用失败：额度不足', error: true),
        ChatMsg(role: 'ai', text: '上次回答'),
      ],
      '第二问',
    );
    final msgs = (bodies.single['messages'] as List).cast<Map>();
    final joined = msgs.map((m) => '${m['role']}:${m['content']}').join('\n');
    expect(joined, isNot(contains('调用失败')));
    expect(joined, contains('上次回答'));
  });

  test('回归：停止答疑保留正文并标注，丢弃半截工具与占位', () async {
    final app = AppState();
    app.ask.messages = [
      ChatMsg(role: 'user', text: '第一问'),
      ChatMsg(role: 'ai', text: '部分回答', pending: true),
    ];
    app.ask.asking = true;
    app.stopAsk();
    expect(app.ask.asking, isFalse);
    expect(app.ask.messages.last.text, '部分回答');
    expect(app.ask.messages.last.note, contains('已停止生成'));

    // 半截 HTML 工具结果不可保留
    app.ask.messages = [
      ChatMsg(role: 'user', text: '做个演示'),
      ChatMsg(
        role: 'ai',
        text: '正在思考…',
        html: '<div>半截',
        htmlTitle: '演示',
        typing: true,
        pending: true,
      ),
    ];
    app.ask.asking = true;
    app.stopAsk();
    expect(app.ask.messages.length, 1);
    expect(app.ask.messages.last.role, 'user');
    app.dispose();
  });

  test('回归：停止讲题与历史保存不残留生成中的占位消息', () async {
    final app = AppState();
    app.history.add(HistoryEntry(id: 'h1', kind: 'single'));
    app.currentId = 'h1';
    app.single.chat = [
      ChatMsg(role: 'user', text: '第一问'),
      ChatMsg(
        role: 'ai',
        text: '正在思考…',
        pending: true,
        typing: true,
        thinking: true,
      ),
    ];
    app.syncCurrentHistory();
    expect(app.history.single.chat.map((m) => m.text), ['第一问']);

    app.single.thinking = true;
    app.stopTutor();
    expect(app.single.thinking, isFalse);
    expect(app.single.chat.length, 1);
    expect(app.single.chat.single.role, 'user');
    app.dispose();
  });
}
