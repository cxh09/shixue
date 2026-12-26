import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_probe.dart';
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

/// 构造一个假的自检器：html 含 `id="bad"` 时返回脚本报错，否则通过。
HtmlProbeRunner _fakeProbe() => (html) async {
  if (html.contains('id="bad"')) {
    return const HtmlProbeResult(
      ok: true,
      logs: ['error: Uncaught ReferenceError: x is not defined（行 3）'],
      textLength: 6,
      textSample: 'broken',
    );
  }
  return const HtmlProbeResult(ok: true, textLength: 12, textSample: 'fine');
};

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
  tearDown(() {
    debugHtmlProbeRunner = null;
  });

  test('parseHtmlProbePayload 与 HtmlProbeResult：解析日志、字面换行并判定是否通过', () {
    // 双层编码模拟 Android WebView 返回的被引号包裹的字符串
    final raw = jsonEncode(
      jsonEncode({
        'logs': [
          'log: hello',
          'error: Uncaught ReferenceError: x is not defined',
        ],
        'textLength': 20,
        'sample': r'A\nB\nC\n',
        'literalEscapes': 3,
      }),
    );
    final r = parseHtmlProbePayload(raw);
    expect(r.ok, isTrue);
    expect(r.hasErrorLogs, isTrue);
    expect(r.hasLiteralNewlines, isTrue);
    expect(r.passed, isFalse);
    final report = r.describe();
    expect(report, contains('error: Uncaught ReferenceError'));
    expect(report, contains('字面 "\\n"'));
    expect(report, contains('结论：存在问题'));

    final ok = parseHtmlProbePayload(
      jsonEncode({
        'logs': [],
        'textLength': 5,
        'sample': 'hello',
        'literalEscapes': 0,
      }),
    );
    expect(ok.passed, isTrue);
    expect(ok.describe(), contains('无输出、无报错'));
    expect(ok.describe(), contains('结论：通过'));

    expect(parseHtmlProbePayload('').ok, isFalse);
    expect(parseHtmlProbePayload('not-json').ok, isFalse);
  });

  test('injectHtmlProbeScript：脚本插到 head 内，片段放最前，Web 端附带回传脚本', () {
    final full = injectHtmlProbeScript(
      '<!DOCTYPE html><html><head><meta charset="utf-8"></head>'
      '<body><div>hi</div></body></html>',
    );
    expect(
      full.indexOf('__shixueProbeRead'),
      greaterThan(full.indexOf('<head>')),
    );
    expect(
      full.indexOf('__shixueProbeRead'),
      lessThan(full.indexOf('</head>')),
    );

    final frag = injectHtmlProbeScript('<div>x</div>');
    expect(frag.startsWith('<script>'), isTrue);
    expect(frag.endsWith('<div>x</div>'), isTrue);

    final web = injectHtmlProbeScript(
      '<!DOCTYPE html><html><head></head><body></body></html>',
      postMessageId: 'probe-1',
    );
    expect(web, contains('parent.postMessage'));
    expect(web, contains('probe-1'));
  });

  test('Llm.ask：render_card 自检失败不插入，回传报告后模型修正再插入', () async {
    debugHtmlProbeRunner = _fakeProbe();
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      final round = bodies.length;
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      if (round == 1) {
        req.response.write(
          _sse(
            _toolChunk(
              'render_card',
              jsonEncode({
                'title': '坏卡',
                'ratio': '16:9',
                'html': '<div id="bad">bad</div>',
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
      } else if (round == 2) {
        req.response.write(
          _sse(
            _toolChunk(
              'render_card',
              jsonEncode({
                'title': '好卡',
                'ratio': '16:9',
                'html': '<div id="good">good</div>',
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
      } else {
        req.response.write(
          _sse({
            'choices': [
              {
                'delta': {'content': '讲解完成'},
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
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final res = await Llm.ask(_settings(server.port), const [], '讲一下', '');
    expect(bodies.length, 3);
    // 第一次自检发现报错：卡片不插入，报告回传给模型
    final round2Msgs = (bodies[1]['messages'] as List).cast<Map>();
    final firstTool = round2Msgs.lastWhere((m) => m['role'] == 'tool');
    expect(firstTool['content'], contains('卡片未插入正文'));
    expect(firstTool['content'], isNot(contains('卡片已插入')));
    expect(firstTool['content'], contains('ReferenceError'));
    // 模型修正后插入成功
    expect(res.cards.length, 1);
    expect(res.cards.first.title, '好卡');
    expect(res.cards.first.html, contains('id="good"'));
    expect(res.text, contains('讲解完成'));
  });

  test('Llm.ask：render_html 自检通过后让模型确认一轮再结束', () async {
    debugHtmlProbeRunner = _fakeProbe();
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      final round = bodies.length;
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      if (round == 1) {
        req.response.write(
          _sse(
            _toolChunk(
              'render_html',
              jsonEncode({'title': '演示', 'html': '<div id="good">ok</div>'}),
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
                'delta': {'content': '演示已完成，可以拖动查看'},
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
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final res = await Llm.ask(_settings(server.port), const [], '演示一下', '');
    expect(bodies.length, 2);
    final round2Msgs = (bodies[1]['messages'] as List).cast<Map>();
    final toolMsg = round2Msgs.lastWhere((m) => m['role'] == 'tool');
    expect(toolMsg['content'], contains('运行自检报告'));
    expect(toolMsg['content'], contains('自检通过'));
    expect(res.html, contains('id="good"'));
    expect(res.htmlTitle, '演示');
    expect(res.text, contains('演示已完成'));
  });

  test('Llm.ask：render_html 自检失败后模型重新提交修正版，最后一版生效', () async {
    debugHtmlProbeRunner = _fakeProbe();
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      final round = bodies.length;
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      if (round == 1) {
        req.response.write(
          _sse(
            _toolChunk(
              'render_html',
              jsonEncode({'title': '演示', 'html': '<div id="bad">v1</div>'}),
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
      } else if (round == 2) {
        req.response.write(
          _sse(
            _toolChunk(
              'render_html',
              jsonEncode({'title': '演示', 'html': '<div id="good">v2</div>'}),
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
                'delta': {'content': '已修正并确认'},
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
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final res = await Llm.ask(_settings(server.port), const [], '演示一下', '');
    expect(bodies.length, 3);
    final round2Msgs = (bodies[1]['messages'] as List).cast<Map>();
    expect(
      round2Msgs.lastWhere((m) => m['role'] == 'tool')['content'],
      contains('自检发现问题'),
    );
    final round3Msgs = (bodies[2]['messages'] as List).cast<Map>();
    expect(
      round3Msgs.lastWhere((m) => m['role'] == 'tool')['content'],
      contains('自检通过'),
    );
    expect(res.html, contains('id="good"'));
    expect(res.text, contains('已修正并确认'));
  });

  test('Llm.ask：自检确认轮模型返回空内容时保留已生成的演示，不当作失败', () async {
    debugHtmlProbeRunner = _fakeProbe();
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      final round = bodies.length;
      req.response.headers.set(
        'content-type',
        'text/event-stream; charset=utf-8',
      );
      if (round == 1) {
        req.response.write(
          _sse(
            _toolChunk(
              'render_html',
              jsonEncode({'title': '演示', 'html': '<div id="good">ok</div>'}),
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
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final res = await Llm.ask(_settings(server.port), const [], '演示一下', '');
    expect(bodies.length, 2);
    expect(res.html, contains('id="good"'));
  });
}
