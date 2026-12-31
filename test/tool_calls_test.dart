import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/ask_tool.dart';
import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/plot.dart';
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

Map<String, dynamic> _toolChunk(
  String name,
  String arguments, {
  int index = 0,
  String? id,
}) => {
  'choices': [
    {
      'delta': {
        'tool_calls': [
          {
            'index': index,
            'id': id ?? 'call_$index',
            'type': 'function',
            'function': {'name': name, 'arguments': arguments},
          },
        ],
      },
    },
  ],
};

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

  test('AskUserArgs.parse：完整与流式截断的 JSON 都能解析，最多 4 个选项', () {
    final full = AskUserArgs.parse(
      jsonEncode({
        'question': '你想先看哪一步？',
        'options': ['求导过程', '判断符号', '单调区间', '最值', '多余选项'],
      }),
    );
    expect(full.question, '你想先看哪一步？');
    expect(full.options, ['求导过程', '判断符号', '单调区间', '最值']);
    // 只提供问题、没有选项（让用户自由输入）
    final free = AskUserArgs.parse(r'{"question":"你的年级是？"}');
    expect(free.question, '你的年级是？');
    expect(free.options, isEmpty);
    // 流式未闭合片段
    final partial = AskUserArgs.parse(
      r'{"question":"你主要卡在","options":["求导","符',
    );
    expect(partial.question, '你主要卡在');
    expect(partial.options, ['求导', '符']);
    // 无选项字段
    final onlyQ = AskUserArgs.parse(r'{"question":"题目里的角度是');
    expect(onlyQ.question, '题目里的角度是');
    expect(onlyQ.options, isEmpty);
    expect(AskUserArgs.parse('').question, '');
  });

  test(
    'Llm.ask：注册 render_plot / render_html / render_card / ask_user 工具',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final server = await _serve((req) async {
        final raw = await utf8.decoder.bind(req).join();
        bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
        req.response.write(
          'data: {"choices":[{"delta":{"content":"好的"}}]}\n\n',
        );
        req.response.write('data: [DONE]\n\n');
        await req.response.close();
      });
      addTearDown(server.close);

      await Llm.ask(_settings(server.port), const [], '你好', '');
      final tools = (bodies.single['tools'] as List).cast<Map>();
      final names = tools
          .map((t) => (t['function'] as Map)['name'].toString())
          .toList();
      expect(
        names,
        containsAll(['render_plot', 'render_html', 'render_card', 'ask_user']),
      );
      final plotFn = tools
          .map((t) => t['function'] as Map)
          .firstWhere((f) => f['name'] == 'render_plot');
      final schema = plotFn['parameters'] as Map;
      expect(schema['required'], containsAll(['curves', 'xmin', 'xmax']));
      final askFn = tools
          .map((t) => t['function'] as Map)
          .firstWhere((f) => f['name'] == 'ask_user');
      expect((askFn['parameters'] as Map)['properties'], contains('questions'));
      expect(
        ((askFn['parameters'] as Map)['properties'] as Map),
        contains('question'),
      );
      final memFn = tools
          .map((t) => t['function'] as Map)
          .firstWhere((f) => f['name'] == 'Memory');
      expect((memFn['parameters'] as Map)['required'], ['action']);
    },
  );

  test('Llm.ask：render_plot 工具调用流式解析函数图像并回调', () async {
    final plotArgs = jsonEncode({
      'title': 'y = x² − 2x − 3',
      'latex': r'y=x^{2}-2x-3',
      'curves': [
        {'expr': 'x^2-2*x-3', 'label': 'y'},
      ],
      'xmin': -2,
      'xmax': 4,
      'marks': [
        {'x': -1, 'y': 0, 'label': '-1'},
        {'x': 3, 'y': 0, 'label': '3'},
        {'x': 1, 'y': -4, 'label': ''},
      ],
    });
    final cut = plotArgs.length ~/ 2;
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
              'delta': {'reasoning_content': '先把函数配方再画图'},
            },
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {'content': '先看函数图像：'},
            },
          ],
        }),
      );
      // 工具名与参数分片到达
      req.response.write(
        _sse(_toolChunk('render_plot', plotArgs.substring(0, cut))),
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': plotArgs.substring(cut)},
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

    final plots = <PlotSpec>[];
    final reasonings = <String>[];
    final res = await Llm.ask(
      _settings(server.port),
      const [],
      '画出 y=x^2-2x-3',
      '',
      onReasoning: reasonings.add,
      onPlot: plots.add,
    );
    expect(reasonings.last, '先把函数配方再画图');
    expect(plots, isNotEmpty);
    expect(plots.last.xmin, -2);
    expect(plots.last.xmax, 4);
    expect(plots.last.curves.length, 1);
    expect(plots.last.curves.first.eval(-1), closeTo(0, 1e-9));
    expect(plots.last.curves.first.eval(1), closeTo(-4, 1e-9));

    expect(res.plot, isNotNull);
    final spec = PlotSpec.tryParse(res.plot)!;
    expect(spec.latex, r'y=x^{2}-2x-3');
    expect(spec.marks.length, 3);
    expect(spec.marks.first.x, -1);
    expect(spec.curves.first.eval(3), closeTo(0, 1e-9));
    expect(res.text, '先看函数图像：');
  });

  test('Llm.ask：只有 render_plot 没有正文时补充可读说明而不报错', () async {
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      req.response.write(
        _sse(
          _toolChunk(
            'render_plot',
            jsonEncode({
              'curves': [
                {'expr': 'x^2'},
              ],
              'xmin': -2,
              'xmax': 2,
            }),
          ),
        ),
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

    final res = await Llm.ask(_settings(server.port), const [], '画 y=x^2', '');
    expect(res.plot, isNotNull);
    expect(PlotSpec.tryParse(res.plot)!.curves.first.eval(2), closeTo(4, 1e-9));
    expect(res.text, contains('函数图像'));
  });

  test('Llm.ask：ask_user 工具调用解析问题与选项，流式回调实时更新', () async {
    final args = jsonEncode({
      'question': '你想先看哪一步？',
      'options': ['求导过程', '单调区间'],
    });
    final cut = args.length ~/ 2;
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      req.response.write(_sse(_toolChunk('ask_user', args.substring(0, cut))));
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': args.substring(cut)},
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

    final updates = <String>[];
    final res = await Llm.ask(
      _settings(server.port),
      const [],
      '这题怎么讲',
      '',
      onAskUser: (q, opts) => updates.add('$q|${opts.join(',')}'),
    );
    expect(updates, isNotEmpty);
    expect(res.askQuestion, '你想先看哪一步？');
    expect(res.askOptions, ['求导过程', '单调区间']);
    expect(res.text, isEmpty);
    expect(res.html, isEmpty);
    expect(res.plot, isNull);
  });

  test('ChatMsg 持久化保留提问卡片字段，纯文本包含问题、选项与回答', () async {
    final m = ChatMsg(
      role: 'ai',
      text: '为了更准确地讲解：',
      askQuestion: '你想先看哪一步？',
      askOptions: ['求导过程', '单调区间'],
      askAnswer: '求导过程',
    );
    final back = ChatMsg.fromJson(m.toJson());
    expect(back.askQuestion, '你想先看哪一步？');
    expect(back.askOptions, ['求导过程', '单调区间']);
    expect(back.askAnswer, '求导过程');
    // 普通消息不写入提问字段，保持旧数据体积
    final plain = ChatMsg(role: 'ai', text: 'hi').toJson();
    expect(plain.containsKey('askQuestion'), isFalse);
    expect(plain.containsKey('askOptions'), isFalse);
    expect(plain.containsKey('askAnswer'), isFalse);

    await AppStore.clearData();
    final app = AppState();
    await app.init();
    final text = app.msgPlainText(m);
    expect(text, contains('为了更准确地讲解：'));
    expect(text, contains('【向用户提问】你想先看哪一步？'));
    expect(text, contains('· 求导过程'));
    expect(text, contains('【用户回答】求导过程'));
    app.dispose();
  });

  testWidgets('答疑提问卡片：展示问题与选项，点击选项作为用户回答发送', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final msg = ChatMsg(
      role: 'ai',
      text: '为了更准确地讲解：',
      askQuestion: '你想先看哪一步？',
      askOptions: ['求导过程', '单调区间'],
    );
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '欢迎'),
      ChatMsg(role: 'user', text: '这题怎么做'),
      msg,
    ];
    await tester.pumpWidget(_host(app, AiTextBlock(msg)));
    await tester.pump();

    expect(find.byKey(const ValueKey('ask-user-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('ask-user-question')), findsOneWidget);
    expect(find.text('你想先看哪一步？'), findsOneWidget);
    expect(find.text('求导过程'), findsOneWidget);
    expect(find.byKey(const ValueKey('ask-user-option-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('ask-user-option-1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ask-user-option-0')));
    await tester.pump();

    // 选项写回提问卡片，并作为下一条用户消息发送
    expect(msg.askAnswer, '求导过程');
    expect(
      app.ask.messages.any((m) => m.role == 'user' && m.text == '求导过程'),
      isTrue,
    );
    expect(find.byKey(const ValueKey('ask-user-answer')), findsOneWidget);
    expect(find.textContaining('已回复：求导过程'), findsOneWidget);

    // 走完提示条定时器，避免测试结束时仍有挂起 Timer
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('提问卡片：流式生成中与过期卡片不可点击', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final generating = ChatMsg(
      role: 'ai',
      askQuestion: '你主要卡在哪？',
      askOptions: ['求导'],
      typing: true,
    );
    app.ask.messages = [generating];
    await tester.pumpWidget(_host(app, AiTextBlock(generating)));
    await tester.pump();
    expect(find.byKey(const ValueKey('ask-user-card')), findsOneWidget);
    expect(find.text('正在整理选项…'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ask-user-option-0')));
    await tester.pump();
    expect(generating.askAnswer, isEmpty);

    // 过期问题（后面已有新的用户消息）不可再点
    final stale = ChatMsg(
      role: 'ai',
      askQuestion: '你选了哪个？',
      askOptions: ['A', 'B'],
    );
    app.ask.messages = [
      stale,
      ChatMsg(role: 'user', text: '我选 A 了'),
      ChatMsg(role: 'ai', text: '好的'),
    ];
    await tester.pumpWidget(_host(app, AiTextBlock(stale)));
    await tester.pump();
    expect(find.text('该问题已过期，可在下方继续提问'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ask-user-option-0')));
    await tester.pump();
    expect(stale.askAnswer, isEmpty);
  });

  test('手动输入回答：最新的提问卡片自动标记为已回复', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '欢迎'),
      ChatMsg(role: 'user', text: '这题怎么做'),
      ChatMsg(
        role: 'ai',
        text: '',
        askQuestion: '你卡在哪一步？',
        askOptions: ['求导', '单调性'],
      ),
    ];
    final card = app.ask.messages.last;
    await app.sendAsk('我卡在求导这一步');
    expect(card.askAnswer, '我卡在求导这一步');
    expect(
      app.ask.messages.any((m) => m.role == 'user' && m.text == '我卡在求导这一步'),
      isTrue,
    );
    app.dispose();
  });

  test('AskUserArgs.extractFromText：把正文中写出的【向用户提问】转成真正的提问', () {
    const body =
        '这里再纠正一下：CD=√3，所以\n\n'
        '【向用户提问】C(√3,3,0)，B(2√3,0,0)，BC中点G坐标是？'
        '（选项：(3√3/2,3/2,0)、(√3,3/2,0)、(3√3/2,3,0)、(√3/2,3/2,0)）';
    final r = AskUserArgs.extractFromText(body);
    expect(r.text, '这里再纠正一下：CD=√3，所以');
    expect(r.ask.question, 'C(√3,3,0)，B(2√3,0,0)，BC中点G坐标是？');
    expect(r.ask.options, [
      '(3√3/2,3/2,0)',
      '(√3,3/2,0)',
      '(3√3/2,3,0)',
      '(√3/2,3/2,0)',
    ]);

    // 只有问题、没有选项
    final onlyQ = AskUserArgs.extractFromText('先确认一下\n【向用户提问】你卡在哪一步？');
    expect(onlyQ.text, '先确认一下');
    expect(onlyQ.ask.question, '你卡在哪一步？');
    expect(onlyQ.ask.options, isEmpty);

    // 普通文本不误伤
    const plain = '这是一个普通回答，含【重点】标记。';
    final none = AskUserArgs.extractFromText(plain);
    expect(none.text, plain);
    expect(none.ask.question, isEmpty);
  });

  test('Llm.ask：系统提示词强调工具调用契约，历史提问回传为中性的工具记录', () async {
    Map<String, dynamic>? sent;
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      sent = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {'content': '好的'},
            },
          ],
        }),
      );
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final prior = [
      ChatMsg(role: 'user', text: '这题怎么做'),
      ChatMsg(
        role: 'ai',
        text: '先看中点。',
        askQuestion: '你卡在哪一步？',
        askOptions: ['求导', '判断符号'],
      ),
      ChatMsg(role: 'user', text: '求导'),
    ];
    final res = await Llm.ask(_settings(server.port), prior, '继续', '');
    expect(res.text, '好的');

    final msgs = (sent!['messages'] as List).cast<Map>();
    final sys = msgs.first['content'] as String;
    // 明确禁止在正文手写工具格式，并指明 ask_user 是唯一提问渠道
    expect(sys, contains('禁止在正文里手写'));
    expect(sys, contains('【向用户提问】'));
    expect(sys, contains('ask_user 是唯一的提问渠道'));
    expect(sys, contains('render_card'));
    expect(sys, contains('render_plot'));
    expect(sys, contains('render_html'));
    // 鼓励对文字难以讲清的抽象内容主动用工具呈现，同时避免滥用
    expect(sys, contains('【何时使用工具】'));
    expect(sys, contains('纯文字解释起来比较困难'));
    expect(sys, contains('不为炫技而用工具'));
    // 历史提问用中性记录回传，避免模型模仿成正文格式
    final historyTexts = msgs
        .skip(1)
        .map((m) => m['content'].toString())
        .join('\n');
    expect(historyTexts, isNot(contains('【向用户提问】')));
    expect(historyTexts, contains('已调用 ask_user 工具向用户提问：你卡在哪一步？'));
    expect(historyTexts, contains('求导 / 判断符号'));
  });

  test('Llm.ask：模型未调用 ask_user 而在正文写出提问时兜底转成提问卡片', () async {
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
                'content':
                    '先算中点。\n【向用户提问】BC中点G坐标是？（选项：(√3,3/2,0)、(√3/2,3/2,0)）',
              },
            },
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {'delta': {}, 'finish_reason': 'stop'},
          ],
        }),
      );
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final res = await Llm.ask(_settings(server.port), const [], '继续', '');
    expect(res.text, '先算中点。');
    expect(res.text, isNot(contains('向用户提问')));
    expect(res.askQuestion, 'BC中点G坐标是？');
    expect(res.askOptions, ['(√3,3/2,0)', '(√3/2,3/2,0)']);
  });

  test('ask_user 纯提问回复成为会话摘要，问题可作为文本复制', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '欢迎'),
      ChatMsg(role: 'user', text: '帮我看看这题'),
      ChatMsg(
        role: 'ai',
        text: '',
        askQuestion: '你是哪一步开始不确定的？',
        askOptions: ['求导', '判断符号'],
      ),
    ];
    final sessions = app.askSessionList;
    expect(sessions, isNotEmpty);
    expect(sessions.first.title, '帮我看看这题');
    expect(sessions.first.preview, contains('向用户提问'));
    expect(app.askTranscript(), contains('【向用户提问】你是哪一步开始不确定的？'));
    app.dispose();
  });

  test('流式工具参数未完整时不触发展示回调，完成后只回调一次', () async {
    final args = jsonEncode({
      'question': '你想先看哪一步？',
      'options': ['求导过程', '单调区间'],
    });
    final cut = args.length ~/ 2;
    final server = await _serve((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      // 第一片只有半截 JSON，不应提前触发展示回调
      req.response.write(_sse(_toolChunk('ask_user', args.substring(0, cut))));
      req.response.write(
        _sse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': args.substring(cut)},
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

    var calls = 0;
    final res = await Llm.ask(
      _settings(server.port),
      const [],
      '这题怎么讲',
      '',
      onAskUser: (q, opts) => calls++,
    );
    expect(calls, 1);
    expect(res.askQuestion, '你想先看哪一步？');
    expect(res.askOptions, ['求导过程', '单调区间']);
  });

  test('render_card 续轮达到上限后停止，不会无限请求模型', () async {
    var requests = 0;
    final server = await _serve((req) async {
      requests++;
      await utf8.decoder.bind(req).join();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      final args = jsonEncode({
        'title': '卡$requests',
        'url': 'https://example.com/$requests',
      });
      req.response.write(_sse(_toolChunk('render_card', args)));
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

    final res = await Llm.ask(_settings(server.port), const [], '做卡片', '');
    expect(requests, 12);
    expect(res.cards, hasLength(12));
  });

  test('讲题入口把调用方 temperature 透传给模型请求', () async {
    double? gotTemp;
    final server = await _serve((req) async {
      final body = await utf8.decoder.bind(req).join();
      final payload = jsonDecode(body) as Map;
      gotTemp = (payload['temperature'] as num?)?.toDouble();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      req.response.write(
        _sse({
          'choices': [
            {'delta': {'content': '好的'}},
          ],
        }),
      );
      req.response.write(
        _sse({
          'choices': [
            {'delta': {}, 'finish_reason': 'stop'},
          ],
        }),
      );
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    await Llm.tutor(_settings(server.port), const [], const [], '这题怎么做');
    expect(gotTemp, 0.4);
  });

  test('render_plot 与 render_card 同轮出现时，工具结果回填并继续生成后续讲解', () async {
    var requests = 0;
    String? secondBody;
    final server = await _serve((req) async {
      requests++;
      final body = await utf8.decoder.bind(req).join();
      if (requests == 2) secondBody = body;
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      if (requests == 1) {
        final plotArgs = jsonEncode({
          'title': 'y=x^2',
          'curves': [
            {'expr': 'x^2', 'label': 'y'},
          ],
          'xmin': -2,
          'xmax': 2,
        });
        final cardArgs = jsonEncode({
          'title': '提示卡',
          'url': 'https://example.com',
        });
        req.response.write(_sse(_toolChunk('render_plot', plotArgs, index: 0)));
        req.response.write(
          _sse(_toolChunk('render_card', cardArgs, index: 1)),
        );
        req.response.write(
          _sse({
            'choices': [
              {'delta': {}, 'finish_reason': 'tool_calls'},
            ],
          }),
        );
      } else {
        req.response.write(
          _sse({
            'choices': [
              {'delta': {'content': '图像是开口向上的抛物线。'}},
            ],
          }),
        );
        req.response.write(
          _sse({
            'choices': [
              {'delta': {}, 'finish_reason': 'stop'},
            ],
          }),
        );
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final res = await Llm.ask(_settings(server.port), const [], '画 y=x^2', '');
    expect(requests, 2);
    expect(res.plot, isNotNull);
    expect(res.cards, hasLength(1));
    expect(res.text, contains('抛物线'));
    // 第二轮请求应带回本轮两个工具的 tool 结果
    final payload = jsonDecode(secondBody!) as Map;
    final msgs = (payload['messages'] as List).cast<Map>();
    final toolMsgs = msgs.where((m) => m['role'] == 'tool').toList();
    expect(toolMsgs, hasLength(2));
    expect(
      toolMsgs.map((m) => m['tool_call_id']).toSet(),
      {'call_0', 'call_1'},
    );
  });
}
