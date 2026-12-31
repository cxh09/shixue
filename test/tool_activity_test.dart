import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/models.dart';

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

  test('工具名统一映射为界面 activity key', () {
    expect(Llm.activityForTool('ShowReport'), 'report');
    expect(Llm.activityForTool('show_report'), 'report');
    expect(Llm.activityForTool('report'), 'report');
    expect(Llm.activityForTool('Memory'), 'memory');
    expect(Llm.activityForTool('AskForUpload'), 'upload');
    expect(Llm.activityForTool('render_card'), 'render_card');
    expect(Llm.activityForTool('some_builtin'), 'tool');
  });

  test('同轮 Memory + ShowReport：先出报告，之后不再回退到记忆提示，Memory 只执行一次', () async {
    var calls = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      calls++;
      await utf8.decoder.bind(req).join();
      final item = {
        'no': '20',
        'stem': '求 |AB| 的最小值',
        'verdict': '全对',
        'isEstimate': true,
        'comment': '过程完整，结果正确',
        'errors': [],
        'tips': [],
      };
      req.response.write(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'c_mem',
                    'type': 'function',
                    'function': {
                      'name': 'Memory',
                      'arguments': jsonEncode({'action': 'read'}),
                    },
                  },
                ],
              },
            },
          ],
        })}\n\n',
      );
      req.response.write(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 1,
                    'id': 'c_rep',
                    'type': 'function',
                    'function': {
                      'name': 'ShowReport',
                      'arguments': jsonEncode({
                        'items': [item],
                      }),
                    },
                  },
                ],
              },
            },
          ],
        })}\n\n',
      );
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    addTearDown(server.close);

    final acts = <String?>[];
    final mem = <String>[];
    final reports = <ReportToolArgs>[];
    final res = await Llm.ask(
      Settings(
        llmBaseUrl: 'http://127.0.0.1:${server.port}/v1',
        llmKey: 'sk-test',
        llmModel: 'deepseek-chat',
      ),
      const [],
      '批改这题并记住薄弱点',
      '',
      onActivity: acts.add,
      onMemory: (args) {
        mem.add(args);
        return jsonEncode({'ok': true});
      },
      onReport: reports.add,
    );
    expect(mem.length, 1);
    expect(reports.length, 1);
    expect(res.report, isNotNull);
    expect(res.report!.resolvedItems.single.gradeLabel, '全对');
    // 报告回调之后不应再出现 memory / continue 提示
    final reportIdx = acts.lastIndexOf('report');
    expect(reportIdx, greaterThanOrEqualTo(0));
    final after = acts.sublist(reportIdx + 1);
    expect(after.contains('memory'), isFalse);
    expect(after.contains('continue'), isFalse);
    expect(calls, 1);
  });
}
