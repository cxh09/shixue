import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/new_tools.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

Future<HttpServer> _serve(
  Future<void> Function(HttpRequest req, int n) handler,
) async {
  var n = 0;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    try {
      await handler(req, n++);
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

void _sseText(HttpResponse res, String content, {Map<String, dynamic>? usage}) {
  res.write(
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': content},
        },
      ],
      if (usage != null) 'usage': usage,
    })}\n\n',
  );
  res.write('data: [DONE]\n\n');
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
  });

  test('Llm.ask 注册 Show / Modify / AskForUpload / ShowReport 工具并附带上一轮快照', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req, n) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      _sseText(req.response, '好的');
      await req.response.close();
    });
    addTearDown(server.close);
    final prevAi = ChatMsg(role: 'ai', text: '第一段\n\n第二段讲解', htmlTitle: '演示', html: '<div>x</div>');
    ChatMsg? prevMsg = prevAi;
    Llm.prevReplyContextProvider = () {
      final m = prevMsg;
      if (m == null) return '';
      prevMsg = null;
      return Llm.buildPrevReplySnapshot(m);
    };
    addTearDown(() => Llm.prevReplyContextProvider = null);

    await Llm.ask(_settings(server.port), const [], '把刚才的内容再展示一遍', '');
    final tools = (bodies.single['tools'] as List).cast<Map>();
    final names = tools.map((t) => (t['function'] as Map)['name'].toString()).toList();
    expect(
      names,
      containsAll(['render_plot', 'render_html', 'render_card', 'ask_user', 'Memory', 'Show', 'Modify', 'AskForUpload', 'ShowReport']),
    );
    final sys = bodies.single['messages'][0]['content'].toString();
    expect(sys, contains('上一轮 AI 回复快照'));
    expect(sys, contains('[段 1] 第一段'));
    expect(sys, contains('第二段讲解'));
  });

  test('Llm.ask：Show 与 Modify 都回填工具结果且不会再次请求模型续写', () async {
    var calls = 0;
    final server = await _serve((req, n) async {
      calls++;
      await utf8.decoder.bind(req).join();
      // 第一轮：只调用 Show 与 Modify（无正文）；若模型被再次请求则返回正文
      req.response.write('data: ${jsonEncode(_toolChunk('Show', '{}'))}\n\n');
      req.response.write('data: ${jsonEncode(_toolChunk('Modify', jsonEncode({'fields': {'text': '新的', 'replace': 'whole'}}), index: 1, id: 'call_1'))}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);
    final events = <ToolEvent>[];
    final res = await Llm.ask(
      _settings(server.port),
      const [],
      '改一下',
      '',
      onToolEvent: events.add,
    );
    expect(calls, 1);
    expect(events.map((e) => e.name).toList(), ['Show', 'Modify']);
    expect(res.text, '');
  });

  test('Llm.ask：多次 ShowReport 合并为一张多题报告卡；AskForUpload 结束本轮', () async {
    final server = await _serve((req, n) async {
      await utf8.decoder.bind(req).join();
      final item1 = {
        'no': '3',
        'stem': '已知 f(x)=x^2-2x，求最小值',
        'score': 4,
        'fullScore': 12,
        'comment': '思路正确，计算错误',
        'knowledge': ['二次函数'],
        'annotations': [
          {'quote': 'x = b/2a = 1/2', 'note': '对称轴应为 -b/2a = 1'},
        ],
        'errors': [
          {'title': '对称轴公式记错', 'detail': '漏写负号'},
        ],
        'tips': ['先写 −b/2a 再代入'],
      };
      final item2 = {
        'no': '4',
        'stem': '解不等式 x^2>4',
        'score': 5,
        'fullScore': 5,
        'comment': '全对',
        'knowledge': ['一元二次不等式'],
        'errors': [],
        'tips': ['注意区间写法'],
      };
      final arg1 = jsonEncode({'items': [item1]});
      final arg2 = jsonEncode({'items': [item2]});
      req.response.write('data: ${jsonEncode(_toolChunk('ShowReport', arg1, id: 'c1'))}\n\n');
      req.response.write('data: ${jsonEncode(_toolChunk('ShowReport', arg2, index: 1, id: 'c2'))}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);
    final reports = <ReportToolArgs>[];
    final res = await Llm.ask(
      _settings(server.port),
      const [],
      '批改这两题',
      '',
      onReport: reports.add,
    );
    expect(reports.length, 2);
    expect(res.report, isNotNull);
    expect(res.report!.count, 2);
    expect(res.report!.resolvedItems.first.errors.any((e) => e.quote == 'x = b/2a = 1/2'), isTrue);
  });

  test('AskForUpload 参数解析', () {
    final r = UploadRequest.parse(jsonEncode({
      'accept': ['image', 'document'],
      'reason': '题目照片太模糊',
      'hint': '请重拍题目',
    }));
    expect(r.needsImage, isTrue);
    expect(r.needsDoc, isTrue);
    expect(r.needsText, isFalse);
    expect(r.title, '题目照片太模糊');
    final d = UploadRequest.parse('not json');
    expect(d.accept, isEmpty);
    final e = UploadRequest.parse(jsonEncode({'reason': '缺条件'}));
    expect(e.accept, ['text', 'image', 'doc']);
  });

  test('usage 提取与费用估算', () {
    final raw = 'data: {"choices":[{"delta":{"content":"a"}}]}\n\n'
        'data: {"choices":[],"usage":{"prompt_tokens":1200,"completion_tokens":800,"completion_tokens_details":{"reasoning_tokens":300}}}\n\n'
        'data: [DONE]\n\n';
    final u = Llm.extractUsageFromRaw(raw);
    expect(u, [1200, 800, 300, 0]);
    final s = Settings(priceIn: 2, priceOut: 8);
    expect(s.estimateCost(1000000, 1000000, 0), closeTo(10, 1e-9));
    expect(s.estimateCost(1200, 800, 300), closeTo((1200 * 2 + 1100 * 8) / 1e6, 1e-9));
  });

  test('ChatMsg 新字段持久化（报告卡 / 上传请求 / 工具事件 / token）', () {
    final m = ChatMsg(
      role: 'ai',
      text: '',
      reportTool: ReportToolArgs(
        items: [
          ReportItem(no: '2', stem: 'x+1=2', score: 4, fullScore: 5, errors: [ReportError(title: '错', detail: 'd', quote: 'x=2', note: '应 x=1')]),
        ],
      ),
      uploadRequest: const UploadRequest(reason: '缺题', accept: ['image']),
      toolEvents: const [ToolEvent('ShowReport', '{}', '已展示')],
      tokPrompt: 100,
      tokCompletion: 20,
      tokReasoning: 5,
      tokCacheHit: 40,
    );
    final back = ChatMsg.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>);
    expect(back.reportTool!.resolvedItems.first.errors.first.quote, 'x=2');
    expect(back.uploadRequest!.title, '缺题');
    expect(back.toolEvents.single.name, 'ShowReport');
    expect(back.tokPrompt, 100);
    expect(back.tokCacheHit, 40);
    expect(back.hasTokens, isTrue);
  });

  testWidgets('报告卡 UI：分数环、错误标注、错题本按钮', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final m = ChatMsg(
      role: 'ai',
      reportTool: ReportToolArgs(
        items: [
          ReportItem(
            no: '12',
            stem: '求函数最小值',
            score: 4,
            fullScore: 12,
            comment: '思路正确，计算失误',
            knowledge: const ['二次函数'],
            errors: [
              ReportError(title: '计算错误', detail: '对称轴算错', quote: 'x=1/2', note: '应为 x=1'),
            ],
            tips: const ['检查对称轴公式'],
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: const Scaffold(body: SingleChildScrollView(child: SizedBox(width: 360, child: SizedBox()))),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(width: 360, child: AiTextBlock(m)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('批改报告'), findsOneWidget);
    expect(find.text('查看完整报告'), findsOneWidget);
    // 摘要卡片不直接展示明细，点击整张卡片进入报告详情新页面
    expect(find.text('错误标注'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('report-tool-card')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-detail-page')), findsOneWidget);
    expect(find.text('原文：x=1/2'), findsOneWidget);
    expect(find.text('错误标注'), findsOneWidget);
    expect(find.text('存入错题本'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('report-save-mistake')));
    await tester.pump();
    expect(app.mistakes.length, 1);
    expect(find.text('已存入错题本'), findsOneWidget);
    // 等 toast 定时器结束，避免测试结束时报 Pending timers
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('上传卡 UI：可输入文字并提交', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final m = ChatMsg(
      role: 'ai',
      text: '正在思考…',
      uploadRequest: const UploadRequest(reason: '请补充题目照片', accept: ['text', 'image']),
    );
    app.ask.messages.add(ChatMsg(role: 'user', text: '帮我批改'));
    app.ask.messages.add(m);
    app.askUploadTarget = m;
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(width: 360, child: UploadRequestCard(m)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('请补充题目照片'), findsOneWidget);
    expect(find.byKey(const ValueKey('upload-card-gallery')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('upload-card-input')), '条件补充：a>0');
    await tester.pump();
    expect(app.askUploadText.text, '条件补充：a>0');
  });

  test('错题本：存入去重、重做带入表单、删除', () async {
    final app = AppState();
    addTearDown(app.dispose);
    final item = ReportItem(no: '1', stem: '题目A', score: 3, fullScore: 5, weakPoints: ['导数']);
    expect(app.saveMistake(item), isTrue);
    expect(app.saveMistake(item), isFalse);
    expect(app.mistakes.length, 1);
    expect(app.inMistakes(item), isTrue);
    app.practiceMistake(app.mistakes.first);
    expect(app.single.form.question, '题目A');
    expect(app.single.form.originKind, 'mistake');
    app.removeMistake(app.mistakes.first);
    expect(app.mistakes, isEmpty);
  });
}
