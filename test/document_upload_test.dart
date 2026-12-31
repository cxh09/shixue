import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/image_sheet.dart';
import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/main.dart';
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
    AppStore.debugPickDocument = null;
  });

  test('文档解析方式：PDF/Word/PPT/图片走 rich_layout_recognition，文本表格走 user_data', () {
    for (final n in [
      'report.pdf',
      '讲义.PDF',
      'notes.docx',
      'old.doc',
      'slides.pptx',
      'deck.ppt',
      'scan.png',
      'photo.jpg',
      'pic.jpeg',
      'a.webp',
    ]) {
      expect(Llm.documentPurpose(n), Llm.purposeRich, reason: n);
      expect(Llm.documentPurpose(n), 'rich_layout_recognition');
    }
    for (final n in [
      'notes.txt',
      'README.md',
      'data.csv',
      'config.json',
      'scores.xlsx',
      'old.xls',
      'book.epub',
      'book.mobi',
      'noext',
    ]) {
      expect(Llm.documentPurpose(n), Llm.purposePlain, reason: n);
    }

    // Files API 根地址：对话接口带 /v1，文件接口去掉版本段
    expect(Settings().filesUrl, 'https://api.deepseek.com/files');
    expect(
      Settings(llmBaseUrl: 'https://api.deepseek.com/v1/').filesUrl,
      'https://api.deepseek.com/files',
    );
    expect(
      Settings(llmBaseUrl: 'https://api.deepseek.com/beta').filesUrl,
      'https://api.deepseek.com/files',
    );
    expect(
      Settings(llmBaseUrl: 'https://proxy.example.com/api/v1').filesUrl,
      'https://proxy.example.com/api/files',
    );
  });

  test('Files API 上传：multipart 中 purpose 必须在 file 之前，并带回 file_id', () async {
    String rawBody = '';
    Map<String, String> headers = {};
    final server = await _serve((req) async {
      headers = {};
      req.headers.forEach((name, values) {
        headers[name] = values.join(',');
      });
      final bytes = await req.fold<List<int>>([], (a, b) => a..addAll(b));
      rawBody = latin1.decode(bytes);
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode({
          'id': 'file-api-test123',
          'object': 'file',
          'bytes': 5,
          'filename': '讲义.pdf',
          'purpose': 'rich_layout_recognition',
        }),
      );
      await req.response.close();
    });
    addTearDown(server.close);

    final up = await Llm.uploadDocument(
      _settings(server.port),
      name: '讲义.pdf',
      bytes: Uint8List.fromList([1, 2, 3, 4, 5]),
    );
    expect(up.id, 'file-api-test123');
    expect(up.name, '讲义.pdf');
    expect(up.purpose, 'rich_layout_recognition');
    expect(headers['authorization'], 'Bearer sk-test');

    // purpose 字段必须排在 file 字段之前，否则 DeepSeek 返回 400
    final pIdx = rawBody.indexOf('name="purpose"');
    final fIdx = rawBody.indexOf('name="file"');
    expect(pIdx, greaterThanOrEqualTo(0));
    expect(fIdx, greaterThan(pIdx));
    expect(rawBody.contains('rich_layout_recognition'), isTrue);
    expect(rawBody.contains('filename='), isTrue);
  });

  test('Files API 错误：400 不可重试并给出原因，503 可重试', () async {
    var status = 400;
    final server = await _serve((req) async {
      await req.drain<void>();
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode({
          'error': {
            'message': status == 400 ? 'invalid file format' : 'busy',
          },
        }),
      );
      await req.response.close();
    });
    addTearDown(server.close);
    final s = _settings(server.port);

    await expectLater(
      Llm.uploadDocument(s, name: 'a.pdf', bytes: Uint8List.fromList([1])),
      throwsA(
        isA<LlmException>()
            .having((e) => e.message, 'msg', contains('文档无法解析'))
            .having((e) => e.message, 'msg', contains('invalid file format'))
            .having((e) => e.retryable, 'retryable', isFalse),
      ),
    );

    status = 503;
    await expectLater(
      Llm.uploadDocument(s, name: 'a.pdf', bytes: Uint8List.fromList([1])),
      throwsA(
        isA<LlmException>()
            .having((e) => e.message, 'msg', contains('服务繁忙'))
            .having((e) => e.retryable, 'retryable', isTrue),
      ),
    );
  });

  test('Llm.ask：当前与历史文档都以 file 块提交，DeepSeek 下自动使用 deepseek-flash', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': '这份文档讲了单调性的判断方法。'},
          },
        ],
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);
    final s = _settings(server.port);

    final prior = <ChatMsg>[
      ChatMsg(role: 'ai', text: '你好'),
      ChatMsg(
        role: 'user',
        text: '先读这份讲义',
        docId: 'file-api-old',
        docName: '第一章.pdf',
      ),
      ChatMsg(role: 'ai', text: '看完了，第一章讲函数概念。'),
    ];
    var full = '';
    await Llm.ask(
      s,
      prior,
      '总结要点',
      '',
      docId: 'file-api-new',
      onDelta: (t) => full = t,
    );
    expect(full, contains('单调性'));

    final body = bodies.single;
    expect(body['model'], 'deepseek-flash');
    final msgs = (body['messages'] as List).cast<Map>();
    // 历史带文档的 user 消息也要回传 file 块
    final oldUser = msgs.firstWhere(
      (m) => m['role'] == 'user' && jsonEncode(m['content']).contains('file-api-old'),
    );
    final oldParts = (oldUser['content'] as List).cast<Map>();
    expect(
      oldParts.any((p) => p['type'] == 'file' && p['file_id'] == 'file-api-old'),
      isTrue,
    );
    // 当前消息：文字 + file 块
    final lastUser = msgs.lastWhere((m) => m['role'] == 'user');
    final parts = (lastUser['content'] as List).cast<Map>();
    expect(parts.first, {'type': 'text', 'text': '总结要点'});
    expect(parts[1], {'type': 'file', 'file_id': 'file-api-new'});
  });

  test('Llm.ask：自定义代理模型不做强制替换，同时支持文档与图片', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': '好的'},
          },
        ],
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);
    final s = Settings(
      llmBaseUrl: 'http://127.0.0.1:${server.port}/v1',
      llmKey: 'sk-test',
      llmModel: 'my-model',
    );
    await Llm.ask(s, const [], '看看', 'data:image/jpeg;base64,AAAA', docId: 'file-api-x');
    final body = bodies.single;
    expect(body['model'], 'my-model');
    final lastUser = (body['messages'] as List).cast<Map>().last;
    final parts = (lastUser['content'] as List).cast<Map>();
    expect(parts.any((p) => p['type'] == 'file' && p['file_id'] == 'file-api-x'), isTrue);
    expect(
      parts.any((p) =>
          p['type'] == 'image_url' &&
          (p['image_url'] as Map)['url'] == 'data:image/jpeg;base64,AAAA'),
      isTrue,
    );
  });

  test('选择文档后立即上传解析，得到 file_id；移除后清空', () async {
    final server = await _serve((req) async {
      await req.drain<void>();
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode({
          'id': 'file-api-state',
          'filename': '物理讲义.pdf',
          'purpose': 'rich_layout_recognition',
        }),
      );
      await req.response.close();
    });
    addTearDown(server.close);

    final app = AppState();
    addTearDown(app.dispose);
    app.settings.llmBaseUrl = 'http://127.0.0.1:${server.port}/v1';
    app.settings.llmKey = 'sk-test';
    app.settings.llmModel = 'deepseek-chat';
    AppStore.debugPickDocument = () async =>
        PickedDoc('物理讲义.pdf', Uint8List.fromList(List.filled(32, 7)));

    await app.pickAskDoc();
    final doc = app.ask.pendingDoc;
    expect(doc, isNotNull);
    expect(doc!.uploading, isFalse);
    expect(doc.ready, isTrue);
    expect(doc.fileId, 'file-api-state');
    expect(doc.name, '物理讲义.pdf');
    expect(doc.purpose, 'rich_layout_recognition');

    app.removePendingDoc();
    expect(app.ask.pendingDoc, isNull);
  });

  test('上传解析失败：不保留待发送附件并提示', () async {
    final server = await _serve((req) async {
      await req.drain<void>();
      req.response.statusCode = 504;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'error': {'message': 'timeout'}}));
      await req.response.close();
    });
    addTearDown(server.close);

    final app = AppState();
    addTearDown(app.dispose);
    app.settings.llmBaseUrl = 'http://127.0.0.1:${server.port}/v1';
    app.settings.llmKey = 'sk-test';
    app.settings.llmModel = 'deepseek-chat';
    AppStore.debugPickDocument = () async =>
        PickedDoc('大文件.pdf', Uint8List.fromList(List.filled(16, 1)));

    await app.pickAskDoc();
    expect(app.ask.pendingDoc, isNull);
    expect(app.toast.text, contains('解析超时'));
    expect(app.toast.show, isTrue);
  });

  test('发送文档问题：消息记录 file_id/文件名，请求体带 file 块', () async {
    final bodies = <Map<String, dynamic>>[];
    final server = await _serve((req) async {
      final raw = await utf8.decoder.bind(req).join();
      bodies.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      req.response.write(_sse({
        'choices': [
          {
            'delta': {'content': '文档要点如下。'},
          },
        ],
      }));
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final app = AppState();
    addTearDown(app.dispose);
    app.settings.llmBaseUrl = 'http://127.0.0.1:${server.port}/v1';
    app.settings.llmKey = 'sk-test';
    app.settings.llmModel = 'deepseek-chat';
    app.ask.pendingDoc = DocAttachment(
      name: '化学笔记.pdf',
      purpose: Llm.purposeRich,
      fileId: 'file-api-send',
      uploading: false,
    );
    await app.sendAsk('总结一下');
    expect(app.ask.pendingDoc, isNull);
    final userMsg = app.ask.messages.firstWhere((m) => m.role == 'user');
    expect(userMsg.docId, 'file-api-send');
    expect(userMsg.docName, '化学笔记.pdf');
    expect(userMsg.text, '总结一下');
    final body = bodies.first;
    final lastUser = (body['messages'] as List).cast<Map>().last;
    final parts = (lastUser['content'] as List).cast<Map>();
    expect(
      parts.any((p) => p['type'] == 'file' && p['file_id'] == 'file-api-send'),
      isTrue,
    );
    final reply = app.ask.messages.last;
    expect(reply.text, contains('文档要点如下'));
  });

  testWidgets('答疑加号面板：有「文档」入口，选中后展示解析中的附件条', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.pendingDoc = DocAttachment(
      name: '化学笔记.pdf',
      purpose: Llm.purposeRich,
      uploading: true,
    );
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    app.tab = 'ask';
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 已选文档时加号仍常驻，展示附件条：解析中… + 文件名
    expect(find.byKey(const ValueKey('ask-add-btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('ask-pending-doc')), findsOneWidget);
    expect(find.text('化学笔记.pdf'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('ask-pending-doc-loading')),
      findsOneWidget,
    );

    // 解析完成：转圈与提示消失，保留文件名
    app.ask.pendingDoc!
      ..uploading = false
      ..fileId = 'file-api-ui';
    app.touch();
    await tester.pump();
    expect(find.byKey(const ValueKey('ask-pending-doc')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('ask-pending-doc-loading')),
      findsNothing,
    );
    expect(find.text('化学笔记.pdf'), findsOneWidget);

    // 移除附件：恢复加号
    await tester.tap(find.byKey(const ValueKey('ask-remove-pending-doc')));
    await tester.pump();
    expect(find.byKey(const ValueKey('ask-pending-doc')), findsNothing);
    expect(find.byKey(const ValueKey('ask-add-btn')), findsOneWidget);
    expect(app.ask.pendingDoc, isNull);

    // 加号面板里有「文档」入口
    await tester.tap(find.byKey(const ValueKey('ask-add-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AddGridPanel), findsOneWidget);
    expect(find.text('文档'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });

  testWidgets('用户消息气泡展示已上传的文档名', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Scaffold(
            body: UserBubble(
              ChatMsg(
                role: 'user',
                text: '请查看这份文档。',
                docId: 'file-api-bubble',
                docName: '数学讲义.pdf',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('chat-doc')), findsOneWidget);
    expect(find.text('数学讲义.pdf'), findsOneWidget);
    expect(find.text('请查看这份文档。'), findsOneWidget);
  });
}
