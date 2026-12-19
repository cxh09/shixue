import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/dev.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';

void main() {
  group('integrateResponseText', () {
    test('把 SSE 流式块拼接成完整正文与思考过程', () {
      final raw = [
        'data: {"choices":[{"delta":{"content":null,"reasoning_content":"The"}}]}',
        'data: {"choices":[{"delta":{"content":null,"reasoning_content":" user"}}]}',
        'data: {"choices":[{"delta":{"content":"你"}}]}',
        'data: {"choices":[{"delta":{"content":"好"}}]}',
        'data: [DONE]',
      ].join('\n');
      final r = integrateResponseText(raw);
      expect(r.answer, '你好');
      expect(r.reasoning, 'The user');
      expect(r.chunks, 4);
      expect(r.hasContent, isTrue);
      expect(r.fullText, contains('【思考过程】'));
      expect(r.fullText, contains('【回答内容】'));
      expect(r.fullText, contains('你好'));
    });

    test('兼容单段 JSON 响应', () {
      final r = integrateResponseText('{"choices":[{"message":{"content":"你好"}}]}');
      expect(r.answer, '你好');
      expect(r.chunks, 1);
      expect(r.hasContent, isTrue);
    });

    test('解析 error 字段；纯文本无法整合时回退', () {
      final e = integrateResponseText('data: {"error":{"message":"额度不足"}}');
      expect(e.error, contains('额度不足'));
      expect(e.hasContent, isTrue);

      final t = integrateResponseText('请求超时');
      expect(t.hasContent, isFalse);
      expect(t.chunks, 0);
      expect(t.answer, isEmpty);
    });

    test('多模态 content 列表按 text 片段拼接', () {
      final raw = '{"choices":[{"delta":{"content":[{"type":"text","text":"A"},{"type":"text","text":"B"}]}}]}';
      final r = integrateResponseText(raw);
      expect(r.answer, 'AB');
    });
  });

  testWidgets('请求详情默认整合展示，可在底部面板切回原始数据', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    final raw = [
      'data: {"choices":[{"delta":{"content":null,"reasoning_content":"想"}}]}',
      'data: {"choices":[{"delta":{"content":"答案"}}]}',
      'data: [DONE]',
    ].join('\n');
    final log = LlmLog(
      id: 'integrated-1',
      at: DateTime.now().toIso8601String(),
      tag: '对话请求',
      method: 'POST',
      url: 'https://api.example.com/v1/chat/completions',
      response: raw,
      status: 200,
      ms: 10,
      ok: true,
    );
    app.devLogs.insert(0, log);
    app.openDevLog(log.id);
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 450));

    expect(app.sheet, 'devLog');
    expect(find.byKey(const ValueKey('dev-response-answer')), findsOneWidget);
    expect(find.text('答案'), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-response-reasoning')), findsOneWidget);
    expect(find.text('整合内容'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('dev-response-view')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('响应数据展示方式'), findsOneWidget);

    // 面板内选项用固定字号 14 的分段按钮，精确定位后滚入可见区再点击
    final rawOpt = find.byWidgetPredicate(
        (w) => w is Text && w.data == '原始数据' && w.style?.fontSize == 14);
    expect(rawOpt, findsOneWidget);
    await tester.ensureVisible(rawOpt);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(rawOpt);
    await tester.pump(const Duration(milliseconds: 500));
    // 选中后面板保持打开，点右上角确认后才切换展示方式
    expect(find.text('响应数据展示方式'), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-response-answer')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('choice-sheet-confirm')));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const ValueKey('dev-response-raw')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-response-answer')), findsNothing);
    expect(find.textContaining('data: {"choices"'), findsOneWidget);

    app.dispose();
  });
}
