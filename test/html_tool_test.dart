import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/html_runner.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/html_tool.dart';
import 'package:shixue_ai/llm.dart';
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

String _sse(Map<String, dynamic> chunk) => 'data: ${jsonEncode(chunk)}\n\n';

Widget _host(AppState app, Widget child) => MaterialApp(
  home: AppScope(
    app: app,
    child: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    ),
  ),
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

  test('HtmlToolArgs.parse：完整与流式截断的 JSON 都能解析', () {
    final full = HtmlToolArgs.parse(
      jsonEncode({
        'title': '受力分析',
        'html': '<!DOCTYPE html>\n<div class="box">"你好"\\ok 😀</div>',
      }),
    );
    expect(full.title, '受力分析');
    expect(full.html, '<!DOCTYPE html>\n<div class="box">"你好"\\ok 😀</div>');

    // 流式生成中：html 字符串尚未闭合、转义被切断
    final partial = HtmlToolArgs.parse(
      r'{"title":"受力","html":"<!DOCTYPE html>\n<div class=\"box\">拖动',
    );
    expect(partial.title, '受力');
    expect(partial.html, '<!DOCTYPE html>\n<div class="box">拖动');

    // title 未生成完时，只返回已有部分；html 为空
    final onlyTitle = HtmlToolArgs.parse(r'{"title":"受');
    expect(onlyTitle.title, '受');
    expect(onlyTitle.html, '');
    expect(HtmlToolArgs.parse('').html, '');
    expect(HtmlToolArgs.parse('not json').html, '');
  });

  test('Llm.ask：通过 render_html 工具调用流式生成 HTML，输出上限提升', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {'reasoning_content': '先设计一个可拖动的小球演示'},
            },
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {'content': '下面用一个小演示来看受力。'},
            },
          ],
        }),
      );
      // 工具调用分片：第一片含函数名与部分参数，后续片只追加 arguments
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'call_1',
                    'type': 'function',
                    'function': {
                      'name': 'render_html',
                      'arguments':
                          '{"title":"受力演示","html":"<!DOCTYPE html>\\n<div id=\\"',
                    },
                  },
                ],
              },
            },
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {
                      'arguments': 'app\\">hi</div>\\n<script>1+1</script>"}',
                    },
                  },
                ],
              },
            },
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {'delta': {}, 'finish_reason': 'tool_calls'},
          ],
        }),
      );
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final reasonings = <String>[];
    final deltas = <String>[];
    final htmlUpdates = <String>[];
    final res = await Llm.ask(
      _settings(server.port),
      const [],
      '做个受力演示',
      '',
      onReasoning: reasonings.add,
      onDelta: deltas.add,
      onHtml: (title, html) => htmlUpdates.add(html),
    );

    expect(reasonings.last, '先设计一个可拖动的小球演示');
    expect(deltas, ['下面用一个小演示来看受力。']);
    expect(res.text, '下面用一个小演示来看受力。');
    expect(res.htmlTitle, '受力演示');
    expect(res.html, contains('<div id="app">hi</div>'));
    expect(res.html, isNot(contains('\\n')));
    // 流式过程中已实时回调部分 HTML
    expect(
      htmlUpdates.any(
        (h) => h.contains('<div id="') && !h.contains('</script>'),
      ),
      isTrue,
    );

    final body = bodies.single;
    final tools = body['tools'] as List;
    final fn = tools
        .map((t) => (t as Map)['function'])
        .whereType<Map>()
        .firstWhere((f) => f['name'] == 'render_html');
    expect((fn['parameters'] as Map)['required'], ['title', 'html']);
    // 不设输出上限：不向接口传 max_tokens
    expect(body.containsKey('max_tokens'), isFalse);
    expect(body['thinking'], {'type': 'enabled'});
  });

  test('Llm.ask：只调用工具、没有正文时不再报「模型返回为空」', () async {
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'call_1',
                    'type': 'function',
                    'function': {
                      'name': 'render_html',
                      'arguments': jsonEncode({
                        'title': '抛物线演示',
                        'html': '<div>demo</div>',
                      }),
                    },
                  },
                ],
              },
            },
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {'delta': {}, 'finish_reason': 'tool_calls'},
          ],
        }),
      );
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final res = await Llm.ask(_settings(server.port), const [], '演示', '');
    expect(res.html, '<div>demo</div>');
    expect(res.htmlTitle, '抛物线演示');
    // 正文为空时给出可读的默认说明，避免消息空白
    expect(res.text, isNotEmpty);
    expect(res.text, contains('HTML'));
  });

  test('流式输出：思考耗尽长度上限时给出明确错误，而非「模型返回为空」', () async {
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {'reasoning_content': '很长时间的思考'},
            },
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {'delta': {}, 'finish_reason': 'length'},
          ],
        }),
      );
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    await expectLater(
      Llm.ask(_settings(server.port), const [], '问题', ''),
      throwsA(
        isA<LlmException>().having((e) => e.message, 'message', contains('截断')),
      ),
    );
  });

  testWidgets('答疑消息用 HtmlCodeBlock 展示工具生成的演示并可运行', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final seen = <String>[];
    debugHtmlViewBuilder = (html, {key}) {
      seen.add(html);
      return Center(child: Text('RUNNER_VIEW', key: key));
    };
    addTearDown(() => debugHtmlViewBuilder = null);

    final msg = ChatMsg(
      role: 'ai',
      text: '拖动小球观察受力变化。',
      html: '<div id="ball">ball</div><script>window.x=1;</script>',
      htmlTitle: '受力演示',
    );
    await tester.pumpWidget(_host(app, AiTextBlock(msg)));
    await tester.pump();

    expect(find.byType(HtmlCodeBlock), findsOneWidget);
    expect(find.text('受力演示'), findsOneWidget);
    expect(find.byKey(const ValueKey('html-run')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('html-run')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('html-runner')), findsOneWidget);
    expect(seen.single, contains('<div id="ball">ball</div>'));
    expect(seen.single, contains('name="viewport"'));
  });

  testWidgets('生成中的 HTML 卡片显示「生成中…」且不提供运行按钮', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final msg = ChatMsg(
      role: 'ai',
      text: '',
      html: '<div>partial',
      typing: true,
    );
    await tester.pumpWidget(_host(app, AiTextBlock(msg)));
    await tester.pump();
    expect(find.byType(HtmlCodeBlock), findsOneWidget);
    expect(find.text('生成中…'), findsOneWidget);
    expect(find.byKey(const ValueKey('html-run')), findsNothing);
  });

  testWidgets('请求失败但已有思考过程时保留可展开的思考面板', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final msg = ChatMsg(
      role: 'ai',
      error: true,
      text: '大模型调用失败：模型思考过长',
      reasoning: '先分析题目条件，再列式计算',
      reasoningMs: 1500,
    );
    await tester.pumpWidget(_host(app, AiTextBlock(msg)));
    await tester.pump();
    expect(find.byKey(const ValueKey('ai-error')), findsOneWidget);
    expect(find.text('已深度思考（1 秒）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('thinking-toggle')));
    await tester.pump();
    expect(find.text('先分析题目条件，再列式计算'), findsOneWidget);
  });

  test('ChatMsg 持久化保留 HTML 演示与标题', () {
    final m = ChatMsg(
      role: 'ai',
      text: '说明',
      html: '<div>demo</div>',
      htmlTitle: '演示',
    );
    final back = ChatMsg.fromJson(m.toJson());
    expect(back.html, '<div>demo</div>');
    expect(back.htmlTitle, '演示');
    // 无 HTML 的普通消息不写入字段，保持旧数据体积
    expect(ChatMsg(role: 'ai', text: 'hi').toJson().containsKey('html'), false);
  });

  test('答疑端到端：模型通过工具调用返回 HTML，消息保存演示且不报错', () async {
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {'reasoning_content': '需要做一个可交互演示'},
            },
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'call_1',
                    'type': 'function',
                    'function': {
                      'name': 'render_html',
                      'arguments': jsonEncode({
                        'title': '受力演示',
                        'html':
                            '<!DOCTYPE html><html><body><div id="app">ok</div></body></html>',
                      }),
                    },
                  },
                ],
              },
            },
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {'delta': {}, 'finish_reason': 'tool_calls'},
          ],
        }),
      );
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

    await app.sendAsk('做个受力演示');
    final last = app.ask.messages.last;
    expect(last.role, 'ai');
    expect(last.error, isFalse);
    expect(last.html, contains('<div id="app">ok</div>'));
    expect(last.htmlTitle, '受力演示');
    expect(last.text, isNotEmpty);
    expect(last.typing, isFalse);
    expect(last.reasoning, '需要做一个可交互演示');
    expect(last.reasoningActive, isFalse);
    // 加载中的占位文案已被最终文本替换
    expect(last.text, isNot('正在生成交互演示…'));
    expect(app.ask.asking, isFalse);
    // 复制内容带 HTML 代码块，方便分享
    expect(app.msgPlainText(last), contains('```html'));
    expect(app.msgPlainText(last), contains('<div id="app">ok</div>'));
    app.dispose();
  });
}
