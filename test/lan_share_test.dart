import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/lan_share.dart';

void main() {
  test('pickLanIp：按私有网段优先级挑选，排除回环与链路本地地址', () {
    expect(pickLanIp([]), isNull);
    expect(pickLanIp(['127.0.0.1', '169.254.3.2']), isNull);
    expect(
      pickLanIp(['127.0.0.1', '172.20.1.5', '192.168.31.24', '10.0.0.2']),
      '192.168.31.24',
    );
    expect(pickLanIp(['10.8.0.1', '172.20.1.5']), '10.8.0.1');
    expect(pickLanIp(['172.16.0.9', '172.32.0.1']), '172.16.0.9');
    expect(pickLanIp(['100.64.0.3']), '100.64.0.3');
    expect(pickLanIp(['not-an-ip']), isNull);
  });

  test('LanHtmlServer：启动后可 GET 完整页面（真实 HTTP），stop 后不可访问，可重启',
      () async {
    final server = LanHtmlServer();
    final url = await server.start('<h1>你好演示</h1>');
    expect(url, startsWith('http://'));
    expect(RegExp(r':\d+/$').hasMatch(url), isTrue);

    final client = HttpClient();
    final req = await client.getUrl(Uri.parse(url));
    final resp = await req.close();
    expect(resp.statusCode, 200);
    expect(resp.headers.contentType.toString(), contains('text/html'));
    expect(resp.headers.value('cache-control'), 'no-store');
    final body = await resp.transform(utf8.decoder).join();
    expect(body, '<h1>你好演示</h1>');

    await server.stop();

    // 关闭后同端口不可访问
    var failed = false;
    try {
      final req2 = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 2));
      final resp2 = await req2.close().timeout(const Duration(seconds: 2));
      failed = resp2.statusCode >= 400;
    } catch (_) {
      failed = true;
    }
    expect(failed, isTrue);

    // 可重新启动（内容更新）
    final url2 = await server.start('<b>第二次</b>');
    expect(url2, startsWith('http://'));
    final req3 = await client.getUrl(Uri.parse(url2));
    final resp3 = await req3.close();
    expect(await resp3.transform(utf8.decoder).join(), '<b>第二次</b>');
    await server.stop();
    client.close(force: true);
  });
}
