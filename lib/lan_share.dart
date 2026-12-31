import 'dart:async';
import 'safe_log.dart';
import 'dart:io';

/// 局域网网页分享：把一份 HTML 挂在本机 HTTP 静态服务器上，
/// 同一 WiFi 下的其他设备（手机/平板/电脑）扫码即可直接打开查看。
/// 关闭弹层即停服务器，不留后台常驻进程。
class LanHtmlServer {
  HttpServer? _server;
  String _html = '';
  String? _url;

  /// 当前对外可访问的地址（如 http://192.168.1.5:8123/），未启动时为 null
  String? get url => _url;

  /// 启动服务器并返回可分享地址。绑定 0.0.0.0 随机端口，
  /// 地址按「优先私有网段 IPv4」拼出；拿不到局域网 IP 时抛异常由上层提示。
  Future<String> start(String html) async {
    await stop();
    final server =
        await HttpServer.bind(InternetAddress.anyIPv4, 0, shared: false);
    _server = server;
    _html = html;
    server.listen(_handle, onError: (_) {}, cancelOnError: false);
    final ip = pickLanIp(await lanIPv4Addresses());
    if (ip == null) {
      await stop();
      throw StateError('未找到局域网 IPv4 地址（WiFi 可能未连接）');
    }
    _url = 'http://$ip:${server.port}/';
    return _url!;
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _url = null;
    _html = '';
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (e) { logIgnored(e); }
    }
  }

  void _handle(HttpRequest req) {
    final res = req.response;
    res.headers.contentType =
        ContentType('text', 'html', charset: 'utf-8');
    res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    res.statusCode = HttpStatus.ok;
    res.write(_html);
    res.close();
  }
}

/// 列出非回环的 IPv4 地址（测试可注入替代）。
Future<List<String>> lanIPv4Addresses() async {
  try {
    final list = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    return [for (final it in list) for (final a in it.addresses) a.address];
  } catch (_) {
    return const [];
  }
}

/// 从候选 IPv4 里挑一个最可能被局域网其他设备访问的：
/// 优先 192.168.*，其次 10.*，再次 172.16-31.*；排除回环与虚拟网段。
/// 纯函数，可单测。
String? pickLanIp(List<String> candidates) {
  String? best;
  int bestScore = -1;
  for (final c in candidates) {
    final parts = c.split('.');
    if (parts.length != 4) continue;
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    if (a == null || b == null) continue;
    int score;
    if (a == 192 && b == 168) {
      score = 4;
    } else if (a == 10) {
      score = 3;
    } else if (a == 172 && b >= 16 && b <= 31) {
      score = 2;
    } else if (a > 0 && a != 127 && !(a == 169 && b == 254)) {
      score = 1;
    } else {
      continue;
    }
    if (score > bestScore) {
      bestScore = score;
      best = c;
    }
  }
  return best;
}
