import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/lan_share.dart';
import 'package:shixue_ai/phone_sync_html.dart';
import 'package:shixue_ai/phone_sync_io.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';


Future<HttpClientResponse> _getWithToken(
    HttpClient c, String token, Uri u) async {
  final r = await c.getUrl(u);
  r.headers.set('x-sync-token', token);
  return r.close();
}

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

  group('手机联动协议', () {
    test('解析图片 data URL', () {
      final item = parsePhoneSyncPayload(jsonEncode({
        'kind': 'image',
        'data': 'data:image/jpeg;base64,/9j/4AAQSkZJRg==',
      }));
      expect(item.kind, 'image');
      expect(item.image, 'data:image/jpeg;base64,/9j/4AAQSkZJRg==');
    });

    test('解析文字与文件', () {
      final text = parsePhoneSyncPayload(
          jsonEncode({'kind': 'text', 'text': '  题目文字  '}));
      expect(text.kind, 'text');
      expect(text.text, '  题目文字  ');

      final file = parsePhoneSyncPayload(jsonEncode({
        'kind': 'file',
        'name': 'a.pdf',
        'mime': 'application/pdf',
        'data': 'data:application/pdf;base64,aGVsbG8=',
      }));
      expect(file.kind, 'file');
      expect(file.name, 'a.pdf');
      expect(utf8.decode(file.bytes!), 'hello');
    });

    test('拒绝非法载荷', () {
      expect(() => parsePhoneSyncPayload(''), throwsFormatException);
      expect(() => parsePhoneSyncPayload(jsonEncode({'kind': 'text'})),
          throwsFormatException);
      expect(() => parsePhoneSyncPayload(jsonEncode({'kind': 'image', 'data': 'x'})),
          throwsFormatException);
      expect(() => parsePhoneSyncPayload(jsonEncode({'kind': 'unknown'})),
          throwsFormatException);
    });

    test('地址拼接与对话摘要编码', () {
      expect(phoneSyncUrl('192.168.1.7', 8123, 'abc'),
          'http://192.168.1.7:8123/#abc');
      final encoded = encodePhoneSyncConversation([
        {'role': 'user', 'text': '1+1=?'},
        {'role': 'ai', 'text': '2'},
      ]);
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      expect((decoded['messages'] as List).length, 2);
    });

    test('H5 页面注入 token、标题转义与模块开关', () {
      final html = buildPhoneSyncHtml('tok123', '<题目&A>',
          allowImages: false, allowFiles: false, allowText: false, maxImages: 3);
      expect(html, contains("const BASE = '/api';"));
      expect(html, contains('const MAX_IMAGES = 3;'));
      expect(html, contains('&lt;题目&amp;A&gt;'));
      expect(html, contains('拾学 AI · 手机联动'));
      expect(html, isNot(contains('__BASE__')));
      expect(html, isNot(contains('__MAX_IMAGES__')));
      expect(html, contains('id="btnCamera" class="hidden"'));
      expect(html, contains('id="btnGallery" class="hidden"'));
      expect(html, contains('id="btnFile" class="hidden"'));
      expect(html, contains('id="btnText" class="hidden"'));
      expect(html, contains('id="btnAdd" class="hidden"'));
      expect(html, contains('class="composer-wrap hidden" id="composer"'));
    });

    test('局域网 IP 选择优先私有网段', () {
      expect(pickLanIp(['169.254.1.2', '10.0.0.5', '192.168.1.9']), '192.168.1.9');
      expect(pickLanIp(['127.0.0.1', '172.16.2.3']), '172.16.2.3');
    });
  });

  test('PhoneSyncServer 端到端：扫码页、对话同步与上传回调', () async {
    final ip = pickLanIp(await lanIPv4Addresses());
    if (ip == null) return; // 无局域网接口的环境跳过
    const token = 'testtoken123456';
    final received = <PhoneSyncItem>[];
    final server = PhoneSyncServer(
      token: token,
      onItem: received.add,
      conversationProvider: () =>
          encodePhoneSyncConversation([{'role': 'user', 'text': '同步测试'}]),
    );
    final url = await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    addTearDown(client.close);
    final base = Uri.parse(url).replace(fragment: '');

    final page = await client.getUrl(base);
    final pageResp = await page.close();
    expect(pageResp.statusCode, 200);
    final html = await pageResp.transform(utf8.decoder).join();
    expect(html, contains("const BASE = '/api';"));

    final convResp =
        await _getWithToken(client, token, base.replace(path: '/api/conversation'));
    expect(convResp.statusCode, 200);
    expect(await convResp.transform(utf8.decoder).join(), contains('同步测试'));

    final req = await client.postUrl(base.replace(path: '/api/upload'));
    req.headers.set('x-sync-token', token);
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'kind': 'text', 'text': '手机发来的题目'}));
    final upResp = await req.close();
    expect(upResp.statusCode, 200);
    expect(await upResp.transform(utf8.decoder).join(), contains('"ok":true'));
    expect(received.length, 1);
    expect(received.first.text, '手机发来的题目');

    final badResp =
        await _getWithToken(client, token, base.replace(path: '/api/other'));
    expect(badResp.statusCode, 404);

    // token 缺失或错误的接口请求一律 403
    final unauth =
        await (await client.getUrl(base.replace(path: '/api/hello'))).close();
    expect(unauth.statusCode, 403);
    await unauth.drain<void>();
  });

  test('手机联动：会话列表与切换/新对话接口', () async {
    final ip = pickLanIp(await lanIPv4Addresses());
    if (ip == null) return;
    const token = 'sessions12345678';
    final opened = <String>[];
    var newCount = 0;
    final server = PhoneSyncServer(
      token: token,
      sessionsProvider: () => jsonEncode({
        'sessions': [
          {'id': 's1', 'title': '题目一', 'current': true},
          {'id': 's2', 'title': '题目二', 'current': false},
        ],
      }),
      onSelectSession: opened.add,
      onNewSession: () => newCount++,
    );
    final url = await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    addTearDown(client.close);
    final base = Uri.parse(url).replace(fragment: '');

    final listResp =
        await _getWithToken(client, token, base.replace(path: '/api/sessions'));
    expect(listResp.statusCode, 200);
    final listJson =
        jsonDecode(await listResp.transform(utf8.decoder).join()) as Map;
    expect((listJson['sessions'] as List).length, 2);
    expect((listJson['sessions'] as List).first['title'], '题目一');

    Future<int> postSession(Map<String, dynamic> body) async {
      final req = await client.postUrl(base.replace(path: '/api/session'));
      req.headers.set('x-sync-token', token);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final r = await req.close();
      await r.drain<void>();
      return r.statusCode;
    }

    expect(await postSession({'action': 'open', 'id': 's2'}), 200);
    expect(opened, ['s2']);
    expect(await postSession({'action': 'new'}), 200);
    expect(newCount, 1);
    expect(await postSession({'action': 'open', 'id': ''}), 400);
    expect(await postSession({'action': 'unknown'}), 400);
  });

  test('解析：图片带 size 与文件名，空图/空文件被拒', () {
    final item = parsePhoneSyncPayload(jsonEncode({
      'kind': 'image',
      'data': 'data:image/jpeg;base64,/9j/4AAQSkZJRg==',
      'name': '题1.jpg',
      'size': 12345,
    }));
    expect(item.kind, 'image');
    expect(item.name, '题1.jpg');
    expect(item.displayName, '题1.jpg');
    expect(item.size, 12345);
    expect(item.deleteKey, isNotEmpty);

    // 没有名字时用占位名称
    final noName = parsePhoneSyncPayload(jsonEncode({
      'kind': 'image',
      'data': 'data:image/png;base64,AAAA',
    }));
    expect(noName.displayName, '图片');

    expect(
      () => parsePhoneSyncPayload(jsonEncode({'kind': 'image', 'data': 'data:image/jpeg;base64,'})),
      throwsFormatException,
      reason: '空图片内容应被拒',
    );
    expect(
      () => parsePhoneSyncPayload(jsonEncode({'kind': 'file', 'data': 'data:application/pdf;base64,'})),
      throwsFormatException,
      reason: '空文件应被拒',
    );
    expect(
      () => parsePhoneSyncPayload('{bad json'),
      throwsA(isA<FormatException>()),
    );
  });

  test('删除定位键：file 用文件名、text 固定、image 用内容哈希', () {
    final f = parsePhoneSyncPayload(jsonEncode({
      'kind': 'file', 'name': 'a.pdf', 'data': 'data:application/pdf;base64,aGVsbG8=',
    }));
    expect(f.deleteKey, 'a.pdf');
    final t = parsePhoneSyncPayload(jsonEncode({'kind': 'text', 'text': 'hi'}));
    expect(t.deleteKey, 'text');
    final i1 = parsePhoneSyncPayload(jsonEncode({'kind': 'image', 'data': 'data:image/jpeg;base64,AAAA'}));
    final i2 = parsePhoneSyncPayload(jsonEncode({'kind': 'image', 'data': 'data:image/jpeg;base64,BBBB'}));
    expect(i1.deleteKey, isNot(i2.deleteKey));
  });

  test('H5 页面：直接传输页（文字/图片/文档发送即同步），无对话与配置入口', () {
    final html = buildPhoneSyncHtml('tok123', 'SCAN WEB', maxImages: 9);
    expect(html, contains("const BASE = '/api';"));
    expect(html, contains('const MAX_IMAGES = 9;'));
    expect(html, contains('const ALLOW_IMAGES = true;'));
    expect(html, contains('const ALLOW_FILES = true;'));
    expect(html, contains('const ALLOW_TEXT = true;'));
    expect(html, isNot(contains('__BASE__')));
    expect(html, isNot(contains('__MAX_IMAGES__')));
    expect(html, isNot(contains('__ALLOW_IMAGES__')));
    expect(html, isNot(contains('__ALLOW_FILES__')));
    expect(html, isNot(contains('__ALLOW_TEXT__')));
    // 直接传输页：输入框 + 添加菜单 + 已同步列表
    expect(html, contains('id="sentList"'));
    expect(html, contains('id="composer"'));
    expect(html, contains('id="textInput"'));
    expect(html, contains('id="btnAdd"'));
    expect(html, contains('id="btnCamera"'));
    expect(html, contains('id="btnGallery"'));
    expect(html, contains('id="btnFile"'));
    expect(html, contains('id="btnText"'));
    // 接口：hello / upload，token 放请求头
    expect(html, contains("api('/hello'"));
    expect(html, contains("api('/upload'"));
    expect(html, contains('const TOKEN = (location.hash'));
    expect(html, contains('x-sync-token'));
    // 不再包含本地对话、会话切换、API 配置与待发送确认
    expect(html, isNot(contains('STORE_KEY')));
    expect(html, isNot(contains('localStorage')));
    expect(html, isNot(contains('pendingBar')));
    expect(html, isNot(contains("'/chat'")));
    expect(html, isNot(contains('id="btnMenu"')));
    expect(html, isNot(contains('id="btnNew"')));
    expect(html, isNot(contains('id="sessionList"')));
    expect(html, isNot(contains('id="btnApiConfig"')));
    expect(html, isNot(contains('configMask')));
    expect(html, isNot(contains('queueCard')));
    expect(html, isNot(contains('sentCard')));
    expect(html, contains('拾学 AI · 手机联动'));
  });

  test('H5 页面：模块关闭时对应按钮隐藏且 JS 开关为 false', () {
    final html = buildPhoneSyncHtml('tok', 'T', allowImages: false, allowFiles: false, allowText: false);
    expect(html, contains('const ALLOW_IMAGES = false;'));
    expect(html, contains('const ALLOW_FILES = false;'));
    expect(html, contains('const ALLOW_TEXT = false;'));
    expect(html, contains('id="btnCamera" class="hidden"'));
    expect(html, contains('id="btnGallery" class="hidden"'));
    expect(html, contains('id="btnFile" class="hidden"'));
    expect(html, contains('id="btnText" class="hidden"'));
    expect(html, contains('id="btnAdd" class="hidden"'));
    expect(html, contains('class="composer-wrap hidden" id="composer"'));
  });

  test('多网卡地址排序：私有段优先且去重', () {
    expect(
      sortLanIps(['10.0.0.5', '192.168.1.9', '172.16.2.3', '127.0.0.1', '169.254.1.2', '192.168.1.9']),
      ['192.168.1.9', '10.0.0.5', '172.16.2.3'],
    );
  });

  test('双工：HELLO 返回已收列表与 fresh 标记，第二轮回空；删除同步并通知上层', () async {
    final ip = pickLanIp(await lanIPv4Addresses());
    if (ip == null) return;
    const token = 'duplex1234567890';
    final received = <PhoneSyncItem>[];
    final deleted = <String>[];
    final server = PhoneSyncServer(
      token: token,
      onItem: received.add,
      onDelete: (id, key) => deleted.add('$id|$key'),
    );
    final url = await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    addTearDown(client.close);
    final base = Uri.parse(url).replace(fragment: '');

    Future<Map<String, dynamic>> hello() async {
      final r = await _getWithToken(client, token, base.replace(path: '/api/hello'));
      expect(r.statusCode, 200);
      return Map<String, dynamic>.from(jsonDecode(await r.transform(utf8.decoder).join()) as Map);
    }

    // 1) 初始为空
    var h = await hello();
    expect(h['ok'], true);
    expect((h['items'] as List), isEmpty);
    expect((h['fresh'] as List), isEmpty);

    // 2) 上传文字 → 记录 + fresh
    final up = await client.postUrl(base.replace(path: '/api/upload'));
    up.headers.set('x-sync-token', token);
    up.headers.contentType = ContentType.json;
    up.write(jsonEncode({'kind': 'text', 'text': '手机发的'}));
    final upResp = await up.close();
    expect(upResp.statusCode, 200);
    await upResp.drain<void>();
    expect(received.length, 1);

    h = await hello();
    final items = (h['items'] as List).cast<Map>();
    expect(items.length, 1);
    expect(items.first['kind'], 'text');
    expect(items.first['name'], '文字');
    expect(items.first['key'], 'text');
    final fresh = (h['fresh'] as List).cast<String>();
    expect(fresh.length, 1);

    // 3) 第二轮 fresh 已被消费
    h = await hello();
    expect((h['fresh'] as List), isEmpty);
    expect((h['count'] as int), 1);

    // 4) 手机端撤回 → 服务端移除记录 + 回调 onDelete
    final del = await client.postUrl(base.replace(path: '/api/upload'));
    del.headers.set('x-sync-token', token);
    del.headers.contentType = ContentType.json;
    del.write(jsonEncode({'kind': 'delete', 'id': fresh.first, 'key': 'text'}));
    final delResp = await del.close();
    expect(delResp.statusCode, 200);
    final delJson = Map<String, dynamic>.from(jsonDecode(await delResp.transform(utf8.decoder).join()) as Map);
    expect(delJson['ok'], true);
    expect(delJson['removed'], true);
    expect(deleted, ['${fresh.first}|text']);

    h = await hello();
    expect((h['items'] as List), isEmpty);
    expect((h['count'] as int), 0);
  });

  test('开关校验：不允许的 kind 被拒且记录数不变', () async {
    final ip = pickLanIp(await lanIPv4Addresses());
    if (ip == null) return;
    const token = 'allowcheck123456';
    final received = <PhoneSyncItem>[];
    final server = PhoneSyncServer(
      token: token,
      onItem: received.add,
      allowImages: false,
      allowFiles: false,
      allowText: true,
    );
    final url = await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    addTearDown(client.close);
    final base = Uri.parse(url).replace(path: '/api/upload');

    final img = await client.postUrl(base);
    img.headers.set('x-sync-token', token);
    img.headers.contentType = ContentType.json;
    img.write(jsonEncode({'kind': 'image', 'data': 'data:image/jpeg;base64,AAAA'}));
    final imgResp = await img.close();
    expect(imgResp.statusCode, 400);
    final imgBody = await imgResp.transform(utf8.decoder).join();
    expect(imgBody, contains('不支持图片'));
    expect(received, isEmpty);

    final ok = await client.postUrl(base);
    ok.headers.set('x-sync-token', token);
    ok.headers.contentType = ContentType.json;
    ok.write(jsonEncode({'kind': 'text', 'text': '允许'}));
    final okResp = await ok.close();
    expect(okResp.statusCode, 200);
    await okResp.drain<void>();
    expect(received.length, 1);
  });

  test('无效 JSON 与超大请求返回 400 语义', () async {
    final ip = pickLanIp(await lanIPv4Addresses());
    if (ip == null) return;
    const token = 'badiophrase123456';
    final server = PhoneSyncServer(token: token, onItem: (_) {});
    final url = await server.start();
    addTearDown(server.stop);
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    addTearDown(client.close);
    final base = Uri.parse(url).replace(path: '/api/upload');

    final req = await client.postUrl(base);
    req.headers.set('x-sync-token', token);
    req.headers.contentType = ContentType.json;
    req.write('not a json');
    final resp = await req.close();
    expect(resp.statusCode, 400);
    await resp.drain<void>();
  });

  test('formatSyncError：异常转可读文案', () {
    expect(formatSyncError(const FormatException('内容过大')), '内容过大');
    expect(formatSyncError(StateError('未找到局域网 IPv4 地址（WiFi 可能未连接）')),
        contains('未找到局域网'));
    expect(formatSyncError('x: SocketException: Connection refused'), contains('同一 WiFi'));
  });

  test('电脑模式默认开启常驻服务：开启即启动，关闭电脑模式才停止', () async {
    await AppStore.clearData();
    final app = AppState();
    addTearDown(app.dispose);
    await app.init();
    final fake = TestPhoneSyncServer();
    addTearDown(fake.stop);
    app.debugPhoneSyncServerFactory = () => fake;

    app.setPcMode(true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(fake.started, isTrue);
    expect(app.phoneSyncActive, isTrue);

    app.setPcMode(false);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(fake.started, isFalse);
    expect(app.phoneSyncActive, isFalse);
  });

  groupSheetTests();
}

// ---------------------------------------------------------------------------
// 弹层 UI 测试：注入真实 PhoneSyncServer（回环启动）验证状态展示
// ---------------------------------------------------------------------------

void groupSheetTests() {
  group('PhoneSyncSheet', () {
    testWidgets('手机上传一项后在弹层内展示缩略条与计数（多图常驻模式）', (tester) async {
      final received = <PhoneSyncItem>[];
      final server = TestPhoneSyncServer(
        onItem: received.add,
        lanIps: const ['192.168.1.20'],
      );
      addTearDown(server.stop);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: TextButton(
                onPressed: () => showPhoneSyncSheet(
                  ctx,
                  title: '手机联动',
                  closeOnFirst: false,
                  server: server,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(() async {
        for (var i = 0; i < 40 && !server.started; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const ValueKey('phone-sync-qr')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-sync-url')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-sync-error')), findsNothing);
      expect(find.byKey(const ValueKey('phone-sync-count')), findsNothing);
      // 弹层只保留标题与二维码，不再显示操作说明与局域网地址行
      expect(find.textContaining('自动同步到电脑'), findsNothing);
      expect(find.textContaining('局域网地址'), findsNothing);

      // 模拟手机上传一项（走 server 的记录与提醒逻辑）
      server.emitText('手机发来的文字');
      await tester.pump();
      expect(received.length, 1);
      expect(find.byKey(const ValueKey('phone-sync-count')), findsOneWidget);
      expect(find.text('已收 1 项'), findsOneWidget);
      expect(find.textContaining('已收到 1 项'), findsOneWidget);

      // 再来一张图（1x1 png）
      const tiny =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
      server.emitImage(tiny);
      await tester.pump();
      expect(find.byKey(const ValueKey('phone-sync-count')), findsOneWidget);
      expect(find.text('已收 2 项'), findsOneWidget);

      // 手机撤回文字：弹层内计数回到 1 项
      server.emitDelete('text');
      await tester.pump();
      expect(find.text('已收 1 项'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('phone-sync-done')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('open'), findsOneWidget);
      // 外部常驻服务：关闭弹层窗口不会停止服务，手机连接不断开
      expect(server.started, isTrue);
    });

    testWidgets('单图模式：收到图即自动关闭弹层并返回结果', (tester) async {
      final server = TestPhoneSyncServer(onItem: (_) {}, lanIps: const ['192.168.1.20']);
      addTearDown(server.stop);
      PhoneSyncResult? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: TextButton(
                onPressed: () async {
                  result = await showPhoneSyncSheet(
                    ctx,
                    title: '扫码上传题目图片',
                    maxImages: 1,
                    closeOnFirst: true,
                    allowFiles: false,
                    allowText: false,
                    server: server,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.runAsync(() async {
        for (var i = 0; i < 40 && !server.started; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();
      expect(find.byKey(const ValueKey('phone-sync-qr')), findsOneWidget);

      server.emitImage(
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(result, isNotNull);
      expect(result!.images, hasLength(1));
      expect(find.byKey(const ValueKey('phone-sync-qr')), findsNothing);
    });

    testWidgets('多网卡：展示切换胶囊，点击切换当前地址', (tester) async {
      final server = TestPhoneSyncServer(
        onItem: (_) {},
        lanIps: const ['192.168.1.20', '10.0.0.8'],
      );
      addTearDown(server.stop);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: TextButton(
                onPressed: () => showPhoneSyncSheet(
                  ctx,
                  title: '手机联动',
                  closeOnFirst: false,
                  server: server,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.runAsync(() async {
        for (var i = 0; i < 40 && !server.started; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();

      expect(find.byKey(const ValueKey('phone-sync-ip-192.168.1.20')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-sync-ip-10.0.0.8')), findsOneWidget);
      expect(server.url, contains('192.168.1.20'));

      await tester.tap(find.byKey(const ValueKey('phone-sync-ip-10.0.0.8')));
      await tester.pump();
      expect(server.url, contains('10.0.0.8'));
      expect(server.ip, '10.0.0.8');
    });

    testWidgets('启动失败：展示错误与重试按钮', (tester) async {
      final server = TestPhoneSyncServer(onItem: (_) {}, startError: StateError('未找到局域网 IPv4 地址（WiFi 可能未连接）'));
      addTearDown(server.stop);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: TextButton(
                onPressed: () => showPhoneSyncSheet(
                  ctx,
                  title: '手机联动',
                  closeOnFirst: false,
                  server: server,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.runAsync(() async {
        for (var i = 0; i < 40 && !server.attempted; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();
      expect(find.byKey(const ValueKey('phone-sync-error')), findsOneWidget);
      expect(find.textContaining('未找到局域网 IPv4'), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-sync-retry')), findsOneWidget);
    });
  });
}

/// 测试用服务器替身：不绑定真实端口，直接暴露 emit 方法模拟手机端上传。
/// start() 在测试的 fake-async 环境里可能被 pump 调用，这里用 Future 立即完成。
class TestPhoneSyncServer extends PhoneSyncServer {
  TestPhoneSyncServer({
    super.onItem,
    super.onDelete,
    super.conversationProvider,
    super.title,
    super.allowImages,
    super.allowFiles,
    super.allowText,
    super.maxImages,
    List<String> lanIps = const ['192.168.1.20'],
    this.startError,
  }) : _ips = lanIps;

  final List<String> _ips;
  final Object? startError;
  bool started = false;
  bool attempted = false;
  String? _url;
  String? _ip;
  int _id = 0;

  @override
  String? get url => _url;

  @override
  String? get ip => _ip;

  @override
  List<String> get ips => _ips;

  @override
  Future<String> start() async {
    attempted = true;
    if (startError != null) throw startError!;
    started = true;
    _ip = _ips.first;
    _url = phoneSyncUrl(_ip!, 8123, token);
    return _url!;
  }

  @override
  Future<void> stop() async {
    started = false;
    _url = null;
    _ip = null;
  }

  @override
  void switchIp(String ip) {
    if (!_ips.contains(ip)) return;
    _ip = ip;
    _url = phoneSyncUrl(ip, 8123, token);
  }

  @override
  Future<void> refreshIps() async {}

  /// 模拟手机端上传一项：弹层构造自有 server 时会把 _onItem 注册为 onItem，
  /// 这里直接调用它，等价于收到一次 POST /upload。
  void emitImage(String dataUrl, {String name = '图片'}) {
    final item = PhoneSyncItem(
      kind: 'image',
      image: dataUrl,
      name: name,
      size: dataUrl.length,
    );
    onItem(item);
  }

  void emitText(String text) {
    final item = PhoneSyncItem(kind: 'text', text: text, name: '文字');
    onItem(item);
  }

  void emitDelete(String key) {
    onDelete?.call('${++_id}', key);
  }
}
