import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/html_height_script.dart';
import 'package:shixue_ai/html_runner.dart';
import 'package:shixue_ai/html_tool.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/tabs/ask.dart';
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

  test('CardToolArgs：完整与流式参数解析，不再解析宽高比', () {
    final full = CardToolArgs.parse(
      jsonEncode({'title': '单调性对比', 'ratio': '4:3', 'html': '<div>卡片</div>'}),
    );
    expect(full.title, '单调性对比');
    expect(full.html, '<div>卡片</div>');

    // 流式未闭合片段：字段已生成的可见部分可直接用
    final partial = CardToolArgs.parse(
      r'{"title":"受力","html":"<div>正在生成',
    );
    expect(partial.title, '受力');
    expect(partial.html, '<div>正在生成');

    // 模型仍传入 ratio / aspect 等字段时直接忽略，卡片尺寸完全由内容自适应
    final legacy = CardToolArgs.parse(
      r'{"aspect_ratio":"3:4","ratio":"竖版","html":"<b>x</b>"}',
    );
    expect(legacy.html, '<b>x</b>');
    expect(CardToolArgs.empty.html, isEmpty);
  });

  test('高度探针脚本：插在 </body> 前、带卡片 id 且重复注入幂等', () {
    const html = '<!DOCTYPE html><html><body><div>x</div></body></html>';
    final out = injectHeightProbeScript(html, 'card-1');
    expect(out, contains("var id = 'card-1';"));
    expect(out, contains('shixue-height-probe'));
    expect(out, contains('shixue-card-height:'));
    expect(out.indexOf('shixue-height-probe'), lessThan(out.lastIndexOf('</body>')));
    // 重复注入不会叠加脚本
    expect(injectHeightProbeScript(out, 'card-1'), out);
    // 没有 body 的片段追加到末尾
    final frag = injectHeightProbeScript('<div>x</div>', 'card-2');
    expect(frag.startsWith('<div>x</div>'), isTrue);
    expect(frag, contains('shixue-height-probe'));
  });

  test('高度探针脚本：卡片样式里的 100vh 改写为固定像素，正文文本不受影响', () {
    const html = '<!DOCTYPE html><html><head><style>'
        'body{margin:0;min-height:100vh;padding:24px}'
        '.wrap{min-height:100dvh}@media(min-height:100svh){.x{color:red}}'
        '</style></head><body>'
        '<div style="height:100vh">说明文字 100vh</div>'
        '</body></html>';
    final out = injectHeightProbeScript(html, 'card-1');
    // 视口单位改为固定像素：既切断「测量→撑高→再测量」循环，又保留容器高度
    expect(out, contains('min-height:$kViewportHeightFallbackPx;padding:24px'));
    expect(out, contains('.wrap{min-height:$kViewportHeightFallbackPx}'));
    expect(out, contains('style="height:$kViewportHeightFallbackPx"'));
    expect(out, isNot(contains('min-height:100vh')));
    expect(out, isNot(contains('height:100dvh')));
    // 正文里展示的代码文本保持原样
    expect(out, contains('>说明文字 100vh<'));
    // 测量兼顾 body 与真正超出视口的 documentElement.scrollHeight
    expect(out, contains('b.scrollHeight'));
    expect(out, contains('de.scrollHeight > vh + 2'));
    expect(out, contains('MutationObserver'));
    expect(out, contains('min-height:0!important'));
  });

  test('HtmlCard 与 ChatMsg：卡片字段持久化往返，兼容旧消息', () {
    final msg = ChatMsg(
      role: 'ai',
      text: '先看这张卡：\n\n然后继续讲解。',
      cards: [
        HtmlCard(title: '概念卡', html: '<div>ok</div>', aspect: 4 / 3, offset: 6),
      ],
    );
    final json = msg.toJson();
    expect(json['cards'], isA<List>());
    final back = ChatMsg.fromJson(json);
    expect(back.cards.length, 1);
    expect(back.cards.first.title, '概念卡');
    expect(back.cards.first.html, '<div>ok</div>');
    expect(back.cards.first.aspect, closeTo(4 / 3, 1e-6));
    expect(back.cards.first.offset, 6);
    // 没有卡片的旧消息不写入 cards 字段
    expect(
      ChatMsg(role: 'ai', text: 'hi').toJson().containsKey('cards'),
      isFalse,
    );
    // 卡片内容为空的消息在反序列化时丢弃
    final legacy = ChatMsg.fromJson({
      'role': 'ai',
      'text': 'x',
      'cards': [
        {'title': '空', 'html': '', 'aspect': 1, 'offset': 0},
      ],
    });
    expect(legacy.cards, isEmpty);
  });

  test('Llm.ask：注册 render_card 工具，回传卡片结果后继续输出后续正文', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final body = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      bodies.add(body);
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      if (bodies.length == 1) {
        req.response.write(
          _sse({
            'choices': [
              {
                'delta': {'content': '先看这张卡片：'},
              },
            ],
          }),
        );
        req.response.write(
          _sse(
            _toolChunk(
              'render_card',
              jsonEncode({
                'title': '公式卡',
                'html':
                    '<!DOCTYPE html><html><body><div>card</div></body></html>',
              }),
              id: 'call_card_1',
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
      } else {
        req.response.write(
          _sse({
            'choices': [
              {
                'delta': {'content': '卡片后面继续讲解结论。'},
              },
            ],
          }),
        );
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final onCardCards = <HtmlCard>[];
    final deltas = <String>[];
    final res = await Llm.ask(
      _settings(server.port),
      const [],
      '讲一下这个知识点',
      '',
      onDelta: deltas.add,
      onCard: onCardCards.add,
    );

    // 工具已注册
    final tools = (bodies.first['tools'] as List).cast<Map>();
    final names = tools
        .map((t) => ((t['function'] as Map)['name'] ?? '').toString())
        .toList();
    expect(
      names,
      containsAll(['render_plot', 'render_html', 'render_card', 'ask_user']),
    );

    // 两轮请求：第二轮带上了 assistant tool_calls 与 tool 结果
    expect(bodies.length, 2);
    final sent = (bodies[1]['messages'] as List).cast<Map>();
    final assistantTool = sent.lastWhere((m) => m['role'] == 'assistant');
    expect(assistantTool['content'], '先看这张卡片：');
    final calls = (assistantTool['tool_calls'] as List).cast<Map>();
    expect(calls.single['id'], 'call_card_1');
    expect((calls.single['function'] as Map)['name'], 'render_card');
    final toolMsg = sent.lastWhere((m) => m['role'] == 'tool');
    expect(toolMsg['tool_call_id'], 'call_card_1');
    expect(toolMsg['content'].toString(), contains('卡片已插入正文'));

    // 正文按轮拼接，卡片插入在调用处（第一段文字之后）
    expect(res.text, '先看这张卡片：\n\n卡片后面继续讲解结论。');
    expect(res.cards.length, 1);
    expect(res.cards.first.title, '公式卡');
    expect(res.cards.first.html, contains('<div>card</div>'));
    expect(res.cards.first.offset, '先看这张卡片：'.length);
    expect(res.cards.first.html, contains('<div>card</div>'));
    expect(onCardCards.length, 1);
    expect(deltas.last, contains('卡片后面继续讲解结论。'));
    // 第二轮开始前的流式回调已经带了第一段文字
    expect(deltas.any((d) => d.contains('先看这张卡片：')), isTrue);
  });

  test('Llm.ask：一条回复可插入任意多张卡片，不再受 4 张上限限制', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      final round = bodies.length;
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      if (round <= 6) {
        req.response.write(
          _sse({
            'choices': [
              {
                'delta': {'content': '第 $round 段：'},
              },
            ],
          }),
        );
        req.response.write(
          _sse(
            _toolChunk(
              'render_card',
              jsonEncode({
                'title': '卡片$round',
                'html': '<div>card $round</div>',
              }),
              id: 'call_multi_$round',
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
      } else {
        req.response.write(
          _sse({
            'choices': [
              {
                'delta': {'content': '全部讲完了。'},
              },
            ],
          }),
        );
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final res = await Llm.ask(_settings(server.port), const [], '讲一个长知识点', '');
    expect(bodies.length, 7);
    expect(res.cards.length, 6);
    expect(res.cards.map((c) => c.title).toList(), [
      '卡片1',
      '卡片2',
      '卡片3',
      '卡片4',
      '卡片5',
      '卡片6',
    ]);
    // 卡片按正文顺序插入，offset 递增
    for (var i = 1; i < res.cards.length; i++) {
      expect(res.cards[i].offset, greaterThan(res.cards[i - 1].offset));
    }
    expect(res.text, contains('第 1 段：'));
    expect(res.text, contains('第 6 段：'));
    expect(res.text, contains('全部讲完了。'));
  });

  test('答疑端到端：卡片进入消息并随会话持久化', () async {
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      final isSecond = (jsonDecode(raw)['messages'] as List).any(
        (m) => m is Map && m['role'] == 'tool',
      );
      if (!isSecond) {
        req.response.write(
          _sse({
            'choices': [
              {
                'delta': {'content': '这是第一段说明。'},
              },
            ],
          }),
        );
        req.response.write(
          _sse(
            _toolChunk(
              'render_card',
              jsonEncode({
                'title': '对比卡',
                'html': '<div>inline card</div>',
              }),
              id: 'call_card_e2e',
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
      } else {
        req.response.write(
          _sse({
            'choices': [
              {
                'delta': {'content': '这是第二段结论。'},
              },
            ],
          }),
        );
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.settings
      ..llmBaseUrl = 'http://127.0.0.1:${server.port}/v1'
      ..llmKey = 'sk-test'
      ..llmModel = 'deepseek-chat'
      ..llmThinking = false;

    await app.sendAsk('帮我对比一下');
    final last = app.ask.messages.last;
    expect(last.role, 'ai');
    expect(last.error, isFalse);
    expect(last.text, '这是第一段说明。\n\n这是第二段结论。');
    expect(last.cards.length, 1);
    expect(last.cards.first.title, '对比卡');
    expect(last.cards.first.offset, '这是第一段说明。'.length);
    expect(last.typing, isFalse);
    expect(last.pending, isFalse);
    expect(app.askSessionList.first.preview, contains('这是第一段说明'));

    // 复制文本包含卡片内容
    expect(app.msgPlainText(last), contains('【卡片：对比卡】'));

    app.dispose();
  });

  testWidgets('正文渲染：卡片按 offset 插在两段文字之间，内容上报前按 16:9 占位', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    final oldBuilder = debugHtmlViewBuilder;
    debugHtmlViewBuilder = (html, {Key? key}) =>
        ColoredBox(key: key, color: Colors.white);
    addTearDown(() => debugHtmlViewBuilder = oldBuilder);

    const firstText = '这是第一段说明。';
    final msg = ChatMsg(
      role: 'ai',
      text: '$firstText\n\n这是第二段结论。',
      cards: [
        HtmlCard(
          title: '对比卡',
          html: '<div>inline card</div>',
          aspect: 16 / 9,
          offset: firstText.length,
        ),
      ],
    );
    await tester.pumpWidget(_host(app, AiTextBlock(msg)));
    await tester.pump();
    expect(find.byType(InlineHtmlCard), findsOneWidget);
    final cardRect = tester.getRect(
      find.byKey(const ValueKey('html-inline-card')),
    );
    final first = tester.getRect(find.textContaining('这是第一段说明'));
    final second = tester.getRect(find.textContaining('这是第二段结论'));
    expect(cardRect.top, greaterThan(first.bottom - 1));
    expect(second.top, greaterThan(cardRect.bottom - 1));
    // 首张卡片挂载即加载，不出现转圈等待；内容尚未上报高度前按 16:9 占位
    expect(find.byKey(const ValueKey('html-card-loading')), findsNothing);
    expect(find.byKey(const ValueKey('html-card-view')), findsOneWidget);
    final viewSize = tester.getSize(
      find.byKey(const ValueKey('html-card-view')),
    );
    expect(viewSize.width / viewSize.height, closeTo(16 / 9, 0.02));
  });

  testWidgets('正文渲染：卡片高度随内容上报自适应，并有上下限', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    final oldAdaptive = debugAdaptiveHtmlViewBuilder;
    ValueChanged<double>? report;
    debugAdaptiveHtmlViewBuilder =
        (html, {Key? key, ValueChanged<double>? onHeight}) {
      report = onHeight;
      return ColoredBox(key: key, color: Colors.white);
    };
    addTearDown(() => debugAdaptiveHtmlViewBuilder = oldAdaptive);

    final msg = ChatMsg(
      role: 'ai',
      text: '正文',
      cards: [
        // 旧数据里即使带 aspect 也会被忽略，尺寸完全由内容高度决定
        HtmlCard(
          title: '自适应卡',
          html: '<div>card</div>',
          aspect: 0.5,
          offset: 2,
        ),
      ],
    );
    await tester.pumpWidget(_host(app, AiTextBlock(msg)));
    await tester.pump();
    // 挂载即构建网页视图，没有额外加载等待
    expect(report, isNotNull);
    expect(find.byKey(const ValueKey('html-card-loading')), findsNothing);

    double viewHeight() =>
        tester.getSize(find.byKey(const ValueKey('html-card-view'))).height;
    double viewWidth() =>
        tester.getSize(find.byKey(const ValueKey('html-card-view'))).width;

    final w = viewWidth();
    // 上报内容真实高度：卡片高度跟随变化，宽度保持不变
    report!(320);
    await tester.pump();
    expect(viewHeight(), closeTo(320, 0.5));
    expect(viewWidth(), closeTo(w, 0.5));

    // 高度差小于 2px 的抖动被忽略，避免反复布局
    report!(321);
    await tester.pump();
    expect(viewHeight(), closeTo(320, 0.5));

    // 内容高于一屏时折叠到约一屏（844），并提供「展开完整页面」入口
    report!(2000);
    await tester.pump();
    expect(viewHeight(), closeTo(844, 0.5));
    expect(find.byKey(const ValueKey('html-card-expand')), findsOneWidget);
    expect(find.text('展开完整页面'), findsOneWidget);

    // 展开后按真实内容高度显示，不再截断网页
    await tester.ensureVisible(find.byKey(const ValueKey('html-card-expand')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('html-card-expand')));
    await tester.pump();
    expect(viewHeight(), closeTo(2000, 0.5));
    expect(find.text('收起'), findsOneWidget);

    // 收起后恢复一屏高度
    await tester.ensureVisible(find.byKey(const ValueKey('html-card-expand')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('html-card-expand')));
    await tester.pump();
    expect(viewHeight(), closeTo(844, 0.5));

    // 内容过少时只做很低的保底（56），避免单行卡片底部留大块空白
    report!(20);
    await tester.pump();
    expect(viewHeight(), closeTo(56, 0.5));
    expect(find.byKey(const ValueKey('html-card-expand')), findsNothing);
  });


  testWidgets('网页卡片：进入页面后在屏幕外也逐个排队加载', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    final oldAdaptive = debugAdaptiveHtmlViewBuilder;
    var built = 0;
    debugAdaptiveHtmlViewBuilder =
        (html, {Key? key, ValueChanged<double>? onHeight}) {
      built++;
      return ColoredBox(key: key, color: Colors.white);
    };
    addTearDown(() => debugAdaptiveHtmlViewBuilder = oldAdaptive);

    final msg = ChatMsg(
      role: 'ai',
      text: '正文',
      cards: [
        HtmlCard(title: '卡片一', html: '<div>lazy-1</div>', offset: 0),
        HtmlCard(title: '卡片二', html: '<div>lazy-2</div>', offset: 2),
      ],
    );
    await tester.pumpWidget(
      _host(
        app,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 1400),
            AiTextBlock(msg),
          ],
        ),
      ),
    );
    await tester.pump();
    // 进入页面第一张立即加载，不等待；第二张下一帧（约 16ms）加载
    expect(built, 1);
    expect(find.byKey(const ValueKey('html-card-loading')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 20));
    expect(built, 2);
    expect(find.byKey(const ValueKey('html-card-loading')), findsNothing);
  });

  testWidgets('网页卡片：加载后滚出屏幕不销毁，滚回来直接复用原实例', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    final oldAdaptive = debugAdaptiveHtmlViewBuilder;
    var built = 0;
    debugAdaptiveHtmlViewBuilder =
        (html, {Key? key, ValueChanged<double>? onHeight}) {
      built++;
      return ColoredBox(key: key, color: Colors.white);
    };
    addTearDown(() => debugAdaptiveHtmlViewBuilder = oldAdaptive);

    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    final card = HtmlCard(title: '保活卡', html: '<div>keep</div>', offset: 0);
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Scaffold(
            body: ListView(
              controller: ctrl,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: InlineHtmlCard(card, key: const ValueKey('keep-card')),
                ),
                const SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // 挂载当帧即加载，无转圈等待
    expect(find.byKey(const ValueKey('html-card-loading')), findsNothing);
    expect(built, 1);
    expect(find.byKey(const ValueKey('html-card-view')), findsOneWidget);

    // 滚到很远处：卡片离开可视区与缓存区
    ctrl.jumpTo(1800);
    await tester.pump();
    // 滚回来：不重新构建网页视图，也不回到转圈占位
    ctrl.jumpTo(0);
    await tester.pump();
    expect(built, 1);
    expect(find.byKey(const ValueKey('html-card-loading')), findsNothing);
    expect(find.byKey(const ValueKey('html-card-view')), findsOneWidget);
  });

  testWidgets('答疑页：进入会话后屏幕外历史卡片也会逐个加载', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    final oldAdaptive = debugAdaptiveHtmlViewBuilder;
    var built = 0;
    debugAdaptiveHtmlViewBuilder =
        (html, {Key? key, ValueChanged<double>? onHeight}) {
      built++;
      return ColoredBox(key: key, color: Colors.white);
    };
    addTearDown(() => debugAdaptiveHtmlViewBuilder = oldAdaptive);

    final longText = List.generate(
      18,
      (i) => '第$i行说明文字，用来把卡片顶到屏幕外。',
    ).join('\n\n');
    app.ask.messages.add(
      ChatMsg(
        role: 'ai',
        text: longText,
        cards: [
          HtmlCard(title: '历史卡片一', html: '<div>old-1</div>', offset: 0),
          HtmlCard(title: '历史卡片二', html: '<div>old-2</div>', offset: 0),
        ],
      ),
    );
    for (var i = 0; i < 3; i++) {
      app.ask.messages.add(ChatMsg(role: 'ai', text: longText));
    }
    app.tab = 'ask';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    // 已滚动到会话底部，历史卡片在屏幕外（Finder 默认跳过 sliver 视口外子节点），
    // 仍会挂载并在首帧/下一帧立即加载，没有人为等待
    final loading = find.byKey(
      const ValueKey('html-card-loading'),
      skipOffstage: false,
    );
    expect(built, 2);
    expect(loading, findsNothing);

    // 卡片全部开始加载后，列表预挂载范围收回默认值，避免长会话整段参与布局；
    // 已加载卡片由 AutomaticKeepAlive 保活，数量不变
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final lv = tester.widget<ListView>(
      find.descendant(
        of: find.byType(AskTab),
        matching: find.byType(ListView),
      ),
    );
    expect(lv.cacheExtent, isNull);
    expect(built, 2);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('正文末尾渲染工具占位提示，状态清空后消失', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final msg = ChatMsg(
      role: 'ai',
      text: '',
      toolStatus: '正在生成卡片…',
      typing: true,
    );
    await tester.pumpWidget(_host(app, AiTextBlock(msg)));
    await tester.pump();
    expect(find.byKey(const ValueKey('ai-tool-status')), findsOneWidget);
    expect(find.text('正在生成卡片…'), findsOneWidget);

    // 已有正文时，占位提示跟在正文后面
    msg.text = '先看结论：';
    await tester.pumpWidget(_host(app, AiTextBlock(msg)));
    await tester.pump();
    expect(find.textContaining('先看结论'), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-tool-status')), findsOneWidget);

    // 工具结果出现后清空占位
    msg.toolStatus = '';
    await tester.pumpWidget(_host(app, AiTextBlock(msg)));
    await tester.pump();
    expect(find.byKey(const ValueKey('ai-tool-status')), findsNothing);

    // 占位状态是运行时字段，不写入持久化数据
    expect(
      ChatMsg(role: 'ai', text: 'x', toolStatus: '正在生成卡片…')
          .toJson()
          .containsKey('toolStatus'),
      isFalse,
    );
  });

  test('Llm.ask：工具调用、自检、续写各阶段都会回调占位状态', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      if (bodies.length == 1) {
        req.response.write(
          _sse(
            _toolChunk(
              'render_card',
              jsonEncode({'title': '卡', 'html': '<div>x</div>'}),
              id: 'c1',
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
        await req.response.flush();
        await Future.delayed(const Duration(milliseconds: 120));
        req.response.write('data: [DONE]\n\n');
      } else {
        req.response.write(
          _sse({
            'choices': [
              {
                'delta': {'content': '卡片后继续讲解'},
              },
            ],
          }),
        );
        req.response.write('data: [DONE]\n\n');
      }
      await req.response.close();
    });
    addTearDown(server.close);

    final acts = <String?>[];
    final res = await Llm.ask(
      _settings(server.port),
      const [],
      '讲一下',
      '',
      onActivity: acts.add,
    );
    expect(res.cards.length, 1);
    expect(acts.first, 'render_card');
    expect(
      acts,
      containsAllInOrder(['render_card', 'probe', 'continue', null]),
    );
    expect(acts.last, isNull);
  });

  test('答疑端到端：工具调用期间消息带占位状态，完成后清理', () async {
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final body = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final hasToolMsg = (body['messages'] as List).any(
        (m) => (m as Map)['role'] == 'tool',
      );
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      if (!hasToolMsg) {
        req.response.write(
          _sse(
            _toolChunk(
              'render_card',
              jsonEncode({'title': '卡', 'html': '<div>x</div>'}),
              id: 'c1',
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
        await req.response.flush();
        await Future.delayed(const Duration(milliseconds: 150));
        req.response.write('data: [DONE]\n\n');
      } else {
        req.response.write(
          _sse({
            'choices': [
              {
                'delta': {'content': '卡片后继续讲解'},
              },
            ],
          }),
        );
        req.response.write('data: [DONE]\n\n');
      }
      await req.response.close();
    });
    addTearDown(server.close);

    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.settings
      ..llmBaseUrl = 'http://127.0.0.1:${server.port}/v1'
      ..llmKey = 'sk-test'
      ..llmModel = 'deepseek-chat';
    final seen = <String>[];
    app.addListener(() {
      if (app.ask.messages.isEmpty) return;
      final st = app.ask.messages.last.toolStatus;
      if (st.isNotEmpty && (seen.isEmpty || seen.last != st)) seen.add(st);
    });
    await app.sendAsk('讲一下');
    expect(seen, contains('正在生成卡片…'));
    final last = app.ask.messages.last;
    expect(last.error, isFalse);
    expect(last.cards.length, 1);
    expect(last.toolStatus, isEmpty);
    expect(last.text, contains('卡片后继续讲解'));
    app.dispose();
  });

}
