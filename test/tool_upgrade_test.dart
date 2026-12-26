import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/ask_tool.dart';
import 'package:shixue_ai/chat.dart';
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

void _sseChunk(HttpResponse res, String text) {
  res.write(
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': text},
        },
      ],
    })}\n\n',
  );
}

void _sseTool(HttpResponse res, String id, String name, String args) {
  res.write(
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {
            'tool_calls': [
              {
                'index': 0,
                'id': id,
                'type': 'function',
                'function': {'name': name, 'arguments': args},
              },
            ],
          },
        },
      ],
    })}\n\n',
  );
  res.write(
    'data: ${jsonEncode({
      'choices': [
        {'delta': {}, 'finish_reason': 'tool_calls'},
      ],
    })}\n\n',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    HttpOverrides.global = null;
  });

  test('工具别名归一化与 Card 三种内容解析', () {
    expect(Llm.canonToolName('web_Application'), 'render_html');
    expect(Llm.canonToolName('Card'), 'render_card');
    expect(Llm.canonToolName('Ask_user'), 'ask_user');
    expect(Llm.canonToolName('Memory'), 'Memory');

    final pureImg = CardToolArgs.parse(
      jsonEncode({'title': '结构预览', 'image': 'https://example.com/a.png'}),
    );
    expect(pureImg.hasContent, isTrue);
    expect(pureImg.html, isEmpty);
    expect(pureImg.image, 'https://example.com/a.png');

    final linkCard = CardToolArgs.parse(
      jsonEncode({'title': '参考资料', 'url': 'https://example.com/doc'}),
    );
    expect(linkCard.hasContent, isTrue);
    expect(linkCard.url, 'https://example.com/doc');

    expect(CardToolArgs.empty.hasContent, isFalse);
  });

  test('AskUserArgs 支持多问题、单选与多选解析', () {
    final parsed = AskUserArgs.parse(
      jsonEncode({
        'questions': [
          {
            'question': '薄弱科目有哪些？',
            'type': 'multi',
            'options': ['数学', '物理', '英语'],
          },
          {
            'question': '目前年级？',
            'type': 'single',
            'options': ['高一', '高二'],
          },
        ],
      }),
    );
    final items = parsed.resolvedItems;
    expect(items, hasLength(2));
    expect(items[0].multi, isTrue);
    expect(items[0].options, hasLength(3));
    expect(items[1].multi, isFalse);

    // 兼容旧单问题 + multi
    final legacy = AskUserArgs.parse(
      jsonEncode({
        'question': '你会哪些方法？',
        'multi': true,
        'options': ['配方法', '判别式'],
      }),
    );
    expect(legacy.resolvedItems.first.multi, isTrue);
  });

  testWidgets('Ask_user 多问题多选卡片：勾选后提交统一发送', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final msg = ChatMsg(
      role: 'ai',
      askQuestion: '薄弱科目有哪些？',
      askOptions: ['数学', '物理', '英语'],
      askItems: const [
        AskItem('薄弱科目有哪些？', multi: true, options: ['数学', '物理', '英语']),
        AskItem('目前年级？', options: ['高一', '高二']),
      ],
    );
    app.ask.messages.add(msg);

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Scaffold(body: SingleChildScrollView(child: AskUserCard(msg))),
        ),
      ),
    );
    await tester.pump();

    // 未答完前不能提交
    final submitFinder = find.byKey(const ValueKey('ask-user-submit'));
    expect(tester.widget<FilledButton>(submitFinder).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('ask-user-option-0_0')));
    await tester.tap(find.byKey(const ValueKey('ask-user-option-0_2')));
    await tester.tap(find.byKey(const ValueKey('ask-user-option-1_1')));
    await tester.pump();
    expect(tester.widget<FilledButton>(submitFinder).onPressed, isNotNull);

    await tester.tap(submitFinder);
    await tester.pump();
    expect(msg.askAnswer, contains('薄弱科目有哪些？：数学、英语'));
    expect(msg.askAnswer, contains('目前年级？：高二'));
    expect(find.textContaining('已回复：'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  test('Memory 工具执行与持久化：增删改查并可重启恢复', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();

    final addRes =
        jsonDecode(
              app.runMemoryTool(
                jsonEncode({
                  'action': 'add',
                  'kind': 'weakness',
                  'content': '导数含参讨论',
                }),
              ),
            )
            as Map<String, dynamic>;
    expect(addRes['ok'], isTrue);
    final id = ((addRes['item'] as Map)['id']).toString();

    app.runMemoryTool(
      jsonEncode({'action': 'add', 'kind': 'preference', 'content': '喜欢先看结论'}),
    );
    expect(app.agentMemoryNotes, hasLength(2));

    app.runMemoryTool(
      jsonEncode({'action': 'update', 'id': id, 'content': '导数零点分类讨论'}),
    );
    expect(
      app.agentMemoryNotes.where((e) => e.id == id).first.content,
      '导数零点分类讨论',
    );

    final readWeak =
        jsonDecode(
              app.runMemoryTool(
                jsonEncode({'action': 'read', 'kind': 'weakness'}),
              ),
            )
            as Map<String, dynamic>;
    expect(readWeak['items'], hasLength(1));

    // 等待落盘后重启恢复
    String? raw;
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final r = await AppStore.readData();
      if (r != null && r.contains('导数零点分类讨论') && r.contains('喜欢先看结论')) {
        raw = r;
        break;
      }
    }
    expect(raw, isNotNull);
    final restored = AppState();
    await restored.init();
    expect(restored.agentMemoryNotes, hasLength(2));
    restored.dispose();

    app.runMemoryTool(jsonEncode({'action': 'remove', 'id': id}));
    expect(app.agentMemoryNotes.any((e) => e.id == id), isFalse);
    app.dispose();
  });

  test('Memory 工具循环：调用结果回传给模型后继续生成最终回答', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final body = await utf8.decoder.bind(req).join();
      bodies.add(jsonDecode(body) as Map<String, dynamic>);
      final res = req.response..statusCode = 200;
      res.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      if (bodies.length == 1) {
        _sseTool(
          res,
          'm1',
          'Memory',
          jsonEncode({
            'action': 'add',
            'kind': 'preference',
            'content': '偏好先给结论',
          }),
        );
      } else {
        _sseChunk(res, '已记住你的学习偏好，以后会先给结论。');
      }
      res.write('data: [DONE]\n\n');
      await res.close();
    });
    addTearDown(server.close);

    final app = AppState();
    await app.init();
    addTearDown(app.dispose);

    final reply = await Llm.ask(
      _settings(server.port),
      const [],
      '请按我喜欢的方式讲题',
      '',
      onMemory: app.runMemoryTool,
    );
    expect(bodies, hasLength(2));
    final msgs2 = bodies[1]['messages'] as List;
    expect(
      msgs2.any(
        (m) =>
            m is Map &&
            m['role'] == 'tool' &&
            m['content'].toString().contains('偏好先给结论'),
      ),
      isTrue,
    );
    expect(reply.text, contains('已记住你的学习偏好'));
    expect(app.agentMemoryNotes.first.content, '偏好先给结论');
  });

  test('Card 工具：纯预览图卡片无需 HTML 自检也可插入正文', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final body = await utf8.decoder.bind(req).join();
      bodies.add(jsonDecode(body) as Map<String, dynamic>);
      final res = req.response..statusCode = 200;
      res.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      if (bodies.length == 1) {
        _sseTool(
          res,
          'c1',
          'Card',
          jsonEncode({'title': '参考图', 'image': 'https://example.com/pic.png'}),
        );
      } else {
        _sseChunk(res, '这是参考图，可对照看。');
      }
      res.write('data: [DONE]\n\n');
      await res.close();
    });
    addTearDown(server.close);

    final cards = <HtmlCard>[];
    final reply = await Llm.ask(
      _settings(server.port),
      const [],
      '给我看图',
      '',
      onCard: cards.add,
    );
    // Card 别名被识别为 render_card；若纯图卡片走了分支则应插入
    expect(reply.text, isNotEmpty);
    expect(cards, isNotEmpty);
    expect(cards.first.image, 'https://example.com/pic.png');
  });
}
