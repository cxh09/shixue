import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/phone_sync_io.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? prevOverrides;
  setUpAll(() {
    prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() {
    HttpOverrides.global = prevOverrides;
  });

  test('手机联动 H5：直接传输页，不再包含对话与 API 配置入口', () {
    final html = buildPhoneSyncHtml('tok123', '手机联动');
    expect(html, contains('id="sentList"'));
    expect(html, contains('id="textInput"'));
    expect(html, contains('id="btnText"'));
    expect(html, contains('id="btnAdd"'));
    expect(html, contains('id="btnCamera"'));
    expect(html, contains('id="btnGallery"'));
    expect(html, contains('id="btnFile"'));
    expect(html, contains("api('/upload'"));
    expect(html, contains('已同步到电脑'));
    expect(html, isNot(contains('id="btnApiConfig"')));
    expect(html, isNot(contains('id="configMask"')));
    expect(html, isNot(contains('id="sessionList"')));
    expect(html, isNot(contains('id="btnNew"')));
    expect(html, isNot(contains("'/chat'")));
    expect(html, isNot(contains('localStorage')));
  });

  test('手机联动服务端：/api/config 读取与保存配置，校验 token 与错误文案', () async {
    const token = 'cfgtoken123456';
    Map<String, dynamic>? saved;
    var failNext = true;
    final server = PhoneSyncServer(
      token: token,
      configProvider: () => jsonEncode({
        'ok': true,
        'baseUrl': 'https://api.deepseek.com/v1',
        'model': 'deepseek-chat',
        'visionModel': '',
        'hasKey': true,
        'keyHint': '••••abcd',
        'thinking': true,
        'webSearch': false,
      }),
      configSaver: (data) {
        if (failNext) return '接口地址格式不正确';
        saved = data;
        return null;
      },
    );
    final url = await server.start();
    addTearDown(server.stop);
    final parsed = Uri.parse(url);
    final base = Uri(scheme: 'http', host: '127.0.0.1', port: parsed.port);
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    addTearDown(client.close);

    // 未带 token 被拒绝
    final noAuth = await client.getUrl(base.replace(path: '/api/config'));
    final noAuthResp = await noAuth.close();
    expect(noAuthResp.statusCode, 403);
    await noAuthResp.drain<void>();

    // 读取当前配置
    final getReq = await client.getUrl(base.replace(path: '/api/config'));
    getReq.headers.set('x-sync-token', token);
    final getResp = await getReq.close();
    expect(getResp.statusCode, 200);
    final cfg = Map<String, dynamic>.from(
      jsonDecode(await getResp.transform(utf8.decoder).join()) as Map,
    );
    expect(cfg['baseUrl'], 'https://api.deepseek.com/v1');
    expect(cfg['hasKey'], true);
    expect(cfg['keyHint'], '••••abcd');

    // 保存失败返回错误文案
    Future<(int, Map<String, dynamic>)> postConfig(Map<String, dynamic> body) async {
      final req = await client.postUrl(base.replace(path: '/api/config'));
      req.headers.set('x-sync-token', token);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      return (resp.statusCode, Map<String, dynamic>.from(jsonDecode(text) as Map));
    }

    final bad = await postConfig({'baseUrl': 'x', 'model': ''});
    expect(bad.$1, 400);
    expect(bad.$2['ok'], false);
    expect(bad.$2['error'], '接口地址格式不正确');

    // 保存成功返回 ok + 更新后的配置
    failNext = false;
    final ok = await postConfig({
      'baseUrl': 'https://api.example.com/v1',
      'apiKey': 'sk-new',
      'model': 'gpt-x',
      'visionModel': 'gpt-v',
      'thinking': false,
      'webSearch': true,
    });
    expect(ok.$1, 200);
    expect(ok.$2['ok'], true);
    expect((ok.$2['config'] as Map)['baseUrl'], 'https://api.deepseek.com/v1');
    expect(saved?['apiKey'], 'sk-new');
    expect(saved?['model'], 'gpt-x');
    expect(saved?['visionModel'], 'gpt-v');
    expect(saved?['thinking'], false);
    expect(saved?['webSearch'], true);
  });

  test('手机联动服务端：/api/chat 代理 AI 对话并校验载荷', () async {
    const token = 'chattoken123456';
    List<Map<String, dynamic>>? received;
    final server = PhoneSyncServer(
      token: token,
      chatHandler: (messages) async {
        received = messages;
        return '这是 AI 的回复';
      },
    );
    final url = await server.start();
    addTearDown(server.stop);
    final parsed = Uri.parse(url);
    final base = Uri(scheme: 'http', host: '127.0.0.1', port: parsed.port);
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    addTearDown(client.close);

    Future<(int, Map<String, dynamic>)> postChat(Map<String, dynamic> body) async {
      final req = await client.postUrl(base.replace(path: '/api/chat'));
      req.headers.set('x-sync-token', token);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      return (resp.statusCode, Map<String, dynamic>.from(jsonDecode(text) as Map));
    }

    final ok = await postChat({
      'messages': [
        {'role': 'user', 'text': '1+1=?', 'images': []},
      ],
    });
    expect(ok.$1, 200);
    expect(ok.$2['ok'], true);
    expect(ok.$2['reply'], '这是 AI 的回复');
    expect(received?.first['text'], '1+1=?');

    // 空消息被拒绝
    final bad = await postChat({'messages': []});
    expect(bad.$1, 400);
    expect(bad.$2['ok'], false);
    expect(bad.$2['error'], '消息不能为空');

    // 未带 token 被拒绝
    final noAuth = await client.postUrl(base.replace(path: '/api/chat'));
    noAuth.headers.contentType = ContentType.json;
    noAuth.write(jsonEncode({'messages': []}));
    final noAuthResp = await noAuth.close();
    expect(noAuthResp.statusCode, 403);
    await noAuthResp.drain<void>();
  });

  test('电脑端：远程读写 API 配置，Key 不回传且留空不覆盖', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.settings
      ..llmBaseUrl = 'https://api.deepseek.com/v1'
      ..llmKey = 'sk-origin-12345678'
      ..llmModel = 'deepseek-chat';

    final current = Map<String, dynamic>.from(
      jsonDecode(app.phoneSyncConfigJson()) as Map,
    );
    expect(current['hasKey'], true);
    expect(current['keyHint'], '••••5678');
    expect(current.toString(), isNot(contains('sk-origin-12345678')));

    // 留空 Key：沿用本机原 Key
    expect(
      app.phoneSyncSaveConfig({
        'baseUrl': 'https://api.example.com/v1',
        'apiKey': '',
        'model': 'gpt-4o-mini',
        'visionModel': 'gpt-4o',
        'thinking': false,
        'webSearch': true,
      }),
      isNull,
    );
    expect(app.settings.llmBaseUrl, 'https://api.example.com/v1');
    expect(app.settings.llmKey, 'sk-origin-12345678');
    expect(app.settings.llmModel, 'gpt-4o-mini');
    expect(app.settings.llmVisionModel, 'gpt-4o');
    expect(app.settings.llmThinking, false);
    expect(app.settings.llmWebSearch, true);
    expect(app.toast.text, '已从手机更新 API 配置');

    // 传入新 Key 则覆盖
    expect(
      app.phoneSyncSaveConfig({
        'baseUrl': 'https://api.example.com/v1',
        'apiKey': 'sk-new-key',
        'model': 'gpt-4o-mini',
      }),
      isNull,
    );
    expect(app.settings.llmKey, 'sk-new-key');

    // 校验失败不改动设置
    expect(
      app.phoneSyncSaveConfig({'baseUrl': '', 'model': 'm'}),
      '请填写接口地址',
    );
    expect(
      app.phoneSyncSaveConfig({'baseUrl': 'https://a.com/v1', 'model': ''}),
      '请填写模型名称',
    );
    expect(
      app.phoneSyncSaveConfig({
        'baseUrl': 'http://192.168.1.5:8000/v1',
        'model': 'm',
      }),
      contains('明文 HTTP'),
    );
    expect(app.settings.llmBaseUrl, 'https://api.example.com/v1');
    app.dispose();
  });

  test('电脑端：未配置模型时手机端直接对话给出明确提示', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    await expectLater(
      app.phoneSyncChat([
        {'role': 'user', 'text': '你好', 'images': []},
      ]),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('尚未配置 AI 模型'),
        ),
      ),
    );
    app.dispose();
  });
}
