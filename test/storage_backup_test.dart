import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/backup_qr_core.dart';
import 'package:shixue_ai/backup_qr_io.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/storage_info.dart';
import 'package:shixue_ai/store.dart';

Future<AppState> _freshApp() async {
  await AppStore.clearData();
  final app = AppState();
  await app.init();
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('字节格式化与备份二维码内容识别', () {
    expect(formatStorageBytes(0), '0 B');
    expect(formatStorageBytes(512), '512 B');
    expect(formatStorageBytes(2048), '2.0 KB');
    expect(formatStorageBytes(1024 * 1024 * 2), '2.00 MB');
    expect(formatStorageBytes(-1), '0 B');

    final fp = 'a' * 64;
    final url = buildBackupQrUrl('192.168.1.5', 8443, 'abc123', fingerprint: fp);
    expect(url, 'https://192.168.1.5:8443/shixue-backup/abc123#fp=$fp');
    expect(backupFingerprintFromUrl(url), fp);
    expect(isBackupQrContent(url), true);
    expect(normalizeBackupQrContent('  $url '), url);
    expect(isBackupQrContent('https://example.com/shixue-backup/x#fp=$fp'), true);
    expect(isBackupQrContent('https://example.com/shixue-backup/x'), false);
    expect(isBackupQrContent('http://192.168.1.5:8443/shixue-backup/x#fp=$fp'), false);
    expect(isBackupQrContent('https://example.com/shixue-backup/x#fp=short'), false);
    expect(isBackupQrContent('https://example.com/other'), false);
    expect(isBackupQrContent('https://192.168.1.5:8443/shixue-backup/'), false);
    expect(isBackupQrContent('wifi:abc'), false);
    expect(backupFileName(DateTime(2026, 3, 5)), '拾学AI-备份-20260305.zip');
  });

  test('备份打包：zip 往返解包，兼容旧版裸 JSON，坏字节拒绝', () async {
    final app = await _freshApp();
    final json = jsonEncode({'app': 'shixue-ai', 'version': '9.9.9'});
    final zip = app.stZipBackup(json);
    // zip 魔数 PK
    expect(zip[0], 0x50);
    expect(zip[1], 0x4B);
    expect(app.stUnzipBackup(zip), json);
    // 旧版裸 JSON 仍可导入
    expect(app.stUnzipBackup(Uint8List.fromList(utf8.encode(json))), json);
    // 无效字节拒绝
    expect(app.stUnzipBackup(Uint8List.fromList([1, 2, 3, 4])), isNull);
  });

  test('储存空间：分区统计与按分区清除', () async {
    final app = await _freshApp();
    app.settings.llmKey = 'sk-secret';
    app.history.add(HistoryEntry(
      id: 'h1',
      kind: 'single',
      title: '测试题',
      report: {'score': 8, 'fullScore': 10, 'errors': []},
      form: SingleForm(
        question: '题目',
        qImg: 'data:image/jpeg;base64,AAAA',
      ).toJson(),
    ));
    app.memory.points.add(WeakPoint(kp: '函数', mastery: 0.2));
    app.personalDescription = '偏好简洁讲解';

    final parts = app.storageParts();
    final ids = parts.map((p) => p.id).toList();
    expect(
      ids,
      ['history', 'ask', 'favs', 'mistakes', 'memory', 'profile', 'settings', 'other'],
    );
    final history = parts.firstWhere((p) => p.id == 'history');
    expect(history.bytes, greaterThan(0));
    expect(history.desc, contains('1 条'));
    expect(history.desc, contains('1 张图片'));
    final memory = parts.firstWhere((p) => p.id == 'memory');
    expect(memory.bytes, greaterThan(0));
    expect(memory.desc, contains('薄弱知识点 1 个'));

    // 第一次点击只进入待确认，不清除
    app.armOrClearPart('history');
    expect(app.clearPartArmed, 'history');
    expect(app.history.length, 1);
    // 第二次点击才真正清除，且不影响其他分区
    app.armOrClearPart('history');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(app.clearPartArmed, '');
    expect(app.history, isEmpty);
    expect(app.memory.weak, contains('函数'));
    expect(app.personalDescription, '偏好简洁讲解');
    expect(app.toast.text, '已清除');
    expect(app.settings.llmKey, 'sk-secret');

    // 清除「学习记忆」只清记忆相关字段
    app.armOrClearPart('memory');
    app.armOrClearPart('memory');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(app.memory.weak, isEmpty);
    expect(app.personalDescription, '');
    app.dispose();
  });

  test('备份 JSON：统一用于二维码与文件导出，并可校验导入', () async {
    final app = await _freshApp();
    app.settings.llmKey = 'sk-secret';
    app.profile.name = '测试用户';
    app.personalDescription = '个人描述';

    final full = jsonDecode(app.buildBackupJson()) as Map<String, dynamic>;
    expect(full['app'], 'shixue-ai');
    expect(full['profile']['name'], '测试用户');
    expect((full['settings'] as Map).containsKey('llmKey'), false);
    // 备份始终包含 HTML 演示源码与图片数据
    expect(full['htmlFavs'], isA<List>());
    expect(full['history'], isA<List>());
    expect(full['ask'], isA<Map>());

    expect(await app.importBackupText('not-json'), false);
    expect(app.toast.text, '导入失败');

    // 本机已有数据：默认合并导入，本机资料与 API Key 不被覆盖
    final ok = await app.importBackupText(jsonEncode({
      'app': 'shixue-ai',
      'version': kAppVersion,
      'profile': {'name': '来自二维码', 'avatar': ''},
      'history': [
        {
          'id': 'h-remote',
          'kind': 'single',
          'title': '远程记录',
          'report': {'score': 8, 'fullScore': 10, 'errors': []},
          'form': {},
        },
      ],
    }));
    expect(ok, true);
    expect(app.profile.name, '测试用户');
    expect(app.settings.llmKey, 'sk-secret');
    expect(app.history.length, 1);
    expect(app.history.first.title, '远程记录');
    expect(app.toast.text, contains('已合并导入'));

    // replace: 强制整体替换
    final ok2 = await app.importBackupText(
      jsonEncode({
        'app': 'shixue-ai',
        'version': kAppVersion,
        'profile': {'name': '来自二维码', 'avatar': ''},
        'personalDescription': '新描述',
      }),
      replace: true,
    );
    expect(ok2, true);
    expect(app.profile.name, '来自二维码');
    expect(app.personalDescription, '新描述');
    expect(app.settings.llmKey, 'sk-secret');

    // 新机（空数据）首次导入：直接采用备份内容
    await AppStore.clearData();
    final phone2 = await _freshApp();
    phone2.settings.llmKey = 'sk-phone2';
    final ok3 = await phone2.importBackupText(jsonEncode({
      'app': 'shixue-ai',
      'profile': {'name': '来自旧手机', 'avatar': ''},
    }));
    expect(ok3, true);
    expect(phone2.profile.name, '来自旧手机');
    expect(phone2.settings.llmKey, 'sk-phone2');
    app.dispose();
    phone2.dispose();
  });

  test('二维码导出服务器：局域网地址可取到备份，错误 token 返回 404', () async {
    final server = BackupExportServer();
    final url = await server.start(
      '{"app":"shixue-ai"}',
      overrideIp: '127.0.0.1',
    );
    expect(isBackupQrContent(url), true);
    expect(backupFingerprintFromUrl(url), server.fingerprint);
    expect(url, startsWith('https://127.0.0.1:'));
    HttpOverrides.global = null;
    final client = HttpClient()..badCertificateCallback = (c, h, p) => true;
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close();
      expect(res.statusCode, 200);
      expect(res.headers.contentType?.mimeType, 'application/json');
      expect(await res.transform(utf8.decoder).join(), '{"app":"shixue-ai"}');
      expect(server.served, 1);

      // 更新内容后再取（切换含图片）
      server.updateContent('{"app":"shixue-ai","v":2}');
      final req2 = await client.getUrl(Uri.parse(url));
      final res2 = await req2.close();
      expect(await res2.transform(utf8.decoder).join(), contains('"v":2'));

      final bad = url.replaceFirst(server.token, 'deadbeef');
      final req3 = await client.getUrl(Uri.parse(bad));
      final res3 = await req3.close();
      expect(res3.statusCode, 404);
      await res3.drain<void>();

      // 正常指纹可通过 fetchBackupText 拉取；指纹不匹配时拒绝（防伪造服务器）
      expect(await fetchBackupText(url), '{"app":"shixue-ai","v":2}');
      final spoofed = url.replaceFirst(server.fingerprint, 'b' * 64);
      await expectLater(fetchBackupText(spoofed), throwsA(isA<Exception>()));
    } finally {
      client.close(force: true);
      await server.stop();
    }
  });

  test('备份导出选项：不含图片 / 不含演示源码 / 限制图片数量', () async {
    final app = await _freshApp();
    const img = 'data:image/jpeg;base64,AAAA';
    app.profile.avatar = img;
    app.htmlFavs.add(HtmlFavorite(id: 'f1', title: '演示', html: '<html>1</html>', createdAt: 't'));
    app.history.add(HistoryEntry(
      id: 'h1', kind: 'single', title: '题', report: {'score': 1},
      form: SingleForm(question: 'q', qImg: img).toJson(),
    ));

    final full = jsonDecode(app.buildBackupJson()) as Map<String, dynamic>;
    expect((full['profile'] as Map)['avatar'], img);
    expect((full['htmlFavs'] as List).first['html'], '<html>1</html>');
    expect(jsonEncode(full['history']), contains(img));

    final noImg = jsonDecode(app.buildBackupJson(
      const BackupExportOptions(images: false, html: true),
    )) as Map<String, dynamic>;
    expect((noImg['profile'] as Map)['avatar'], '');
    expect(jsonEncode(noImg['history']), isNot(contains('data:image')));
    expect((noImg['htmlFavs'] as List).first['html'], '<html>1</html>');
    expect((noImg['exportOptions'] as Map)['images'], false);

    // 导出选项只影响 html；图片保留（用 history 的 qImg 验证）
    app.htmlFavs.add(HtmlFavorite(id: 'f2', title: '演示2', html: '<html>2</html>', createdAt: 't'));
    final noHtml = jsonDecode(app.buildBackupJson(
      const BackupExportOptions(images: true, html: false),
    )) as Map<String, dynamic>;
    expect((noHtml['htmlFavs'] as List).every((f) => f['html'] == ''), isTrue);
    expect(jsonEncode(noHtml['history']), contains(img));

    // 限制图片数量
    app.history.add(HistoryEntry(
      id: 'h2', kind: 'single', title: '题2', report: {'score': 1},
      form: SingleForm(question: 'q', qImg: '${img}BB').toJson(),
    ));
    final capped = jsonDecode(app.buildBackupJson(
      const BackupExportOptions(maxImages: 1),
    )) as Map<String, dynamic>;
    // 保留最新的 1 张（h2 的 qImg），较早的 h1 图片被清掉（按字段长度判断互不包含）
    final entries = capped['history'] as List;
    final h1 = entries.firstWhere((e) => e['id'] == 'h1');
    final h2 = entries.firstWhere((e) => e['id'] == 'h2');
    expect((h2['form'] as Map)['qImg'], '${img}BB');
    expect((h1['form'] as Map)['qImg'], '');
    app.dispose();
  });

  test('自动备份：覆盖导入前自动落盘，且可列出与读取', () async {
    await AppStore.clearData();
    final app = await _freshApp();
    app.profile.name = '本机重要资料';
    app.history.add(HistoryEntry(
      id: 'h-local', kind: 'single', title: '本地记录', report: {'score': 1}, form: {},
    ));
    final ok = await app.createAutoBackupNow();
    expect(ok, true);
    final list = await AppStore.listAutoBackups();
    expect(list, isNotEmpty);
    final txt = await AppStore.readAutoBackup(list.first);
    expect(txt, contains('本机重要资料'));
    expect(txt, contains('h-local'));

    // 覆盖导入（replace）前会先自动备份，且导入后可从自动备份恢复
    final replaceOk = await app.importBackupText(
      jsonEncode({
        'app': 'shixue-ai',
        'profile': {'name': '覆盖后的名字', 'avatar': ''},
      }),
      replace: true,
    );
    expect(replaceOk, true);
    expect(app.profile.name, '覆盖后的名字');
    final list2 = await AppStore.listAutoBackups();
    expect(list2.length, greaterThanOrEqualTo(1));
    final restored = await app.restoreAutoBackup(list2.first);
    expect(restored, true);
    expect(app.profile.name, '本机重要资料');
    app.dispose();
  });

  test('gzip 备份往返：压缩后可解压回原文；未压缩内容原样返回', () async {
    final big = jsonEncode({
      'app': 'shixue-ai',
      'history': [for (var i = 0; i < 50; i++) {'i': i, 't': '重复内容' * 200}],
    });
    final gz = await gzipBackupJson(big);
    expect(gz.length, lessThan(big.length));
    expect(await gunzipBackupText(gz), big);
    expect(await gunzipBackupText(utf8.encode(big)), big);
  });

  test('二维码导出服务器：gzip 传输、按需刷新内容、404', () async {
    var counter = 0;
    final server = BackupExportServer();
    final url = await server.start(
      '{"app":"shixue-ai","n":0}',
      overrideIp: '127.0.0.1',
      fetcher: () => '{"app":"shixue-ai","n":${++counter}}',
    );
    HttpOverrides.global = null;
    final client = HttpClient()..badCertificateCallback = (c, h, p) => true;
    final origin = url.replaceFirst('/shixue-backup/', '/');
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('accept-encoding', 'gzip');
      final res = await req.close();
      expect(res.statusCode, 200);
      final gzBytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
      // 小内容可能不强压，但内容必须可还原
      final text = await gunzipBackupText(gzBytes);
      expect(text, contains('shixue-ai'));

      // 内容按需刷新（fetcher）
      final req2 = await client.getUrl(Uri.parse(url));
      final res2 = await req2.close();
      final t2 = await res2.transform(utf8.decoder).join();
      expect(t2, contains('"n":'));
      expect(server.served, greaterThanOrEqualTo(2));

      // .gz 路径固定返回 gzip
      final gzReq = await client.getUrl(Uri.parse(url.replaceFirst('#', '.gz#')));
      final gzRes = await gzReq.close();
      expect(gzRes.statusCode, 200);
      expect(gzRes.headers.value('content-encoding'), 'gzip');
      await gzRes.drain<void>();
      final badReq = await client.getUrl(Uri.parse(origin));
      final badRes = await badReq.close();
      expect(badRes.statusCode, 404);
      await badRes.drain<void>();
    } finally {
      client.close(force: true);
      await server.stop();
    }
  });

  testWidgets('我的页入口为储存空间，储存空间页含分区占用与数据备份', (tester) async {
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 200));
    app.openSheet('data');
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('储存空间'), findsOneWidget);
    expect(find.text('拾学占用空间'), findsOneWidget);
    expect(find.byKey(const ValueKey('storage-clear-all')), findsOneWidget);
    expect(find.text('批改记录'), findsWidgets);
    expect(find.text('答疑会话'), findsWidgets);
    expect(find.text('演示收藏'), findsWidgets);
    expect(find.text('数据备份'), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-qr-export')), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-qr-import')), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-bt-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-file-export-full')), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-file-export-slim')), findsNothing);
    expect(find.byKey(const ValueKey('backup-file-import')), findsOneWidget);
    expect(find.textContaining('文件导入导出（备用）'), findsOneWidget);
  });
}

// ---------------- 新增：备份/传输修复回归 ----------------

void main2() {}
