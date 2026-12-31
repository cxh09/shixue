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

  test('DeveloperMode 工具契约与别名归一化', () {
    final fn = Llm.developerModeTool['function'] as Map;
    expect(fn['name'], 'DeveloperMode');
    final desc = fn['description'].toString();
    expect(desc, contains('仅当用户明确要求'));
    expect(desc, contains('严禁调用'));
    expect(desc, contains('不会直接改变开关状态'));
    expect(
      Llm.kToolContract.join('\n'),
      contains('仅当用户在本条消息里明确要求'),
    );
    expect(Llm.canonToolName('developer_mode'), 'DeveloperMode');
    expect(Llm.canonToolName('dev_mode'), 'DeveloperMode');
    expect(Llm.canonToolName('toggle_dev_mode'), 'DeveloperMode');
    expect(Llm.activityForTool('developer_mode'), 'dev_mode');
  });

  test('模型调用 DeveloperMode 时只弹确认框，不续写、不直接改状态', () async {
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests++;
      await utf8.decoder.bind(req).join();
      req.response.write(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'c_dev',
                    'type': 'function',
                    'function': {
                      'name': 'DeveloperMode',
                      'arguments': jsonEncode({'intent': 'on'}),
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
    addTearDown(() async => server.close(force: true));

    final s = Settings(
      llmBaseUrl: 'http://127.0.0.1:${server.port}/v1',
      llmKey: 'test',
      llmModel: 'test-model',
    );
    var prompts = 0;
    final activities = <String?>[];
    ToolEvent? ev;
    await Llm.ask(
      s,
      const [],
      '开启开发者模式',
      '',
      onDeveloperMode: () => prompts++,
      onActivity: (a) => activities.add(a),
      onToolEvent: (e) => ev = e,
    );
    expect(prompts, 1);
    expect(requests, 1);
    expect(activities, contains('dev_mode'));
    expect(ev?.name, 'DeveloperMode');
    expect(ev?.result, contains('等待用户在弹框中选择'));
  });
}
