import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'backup_qr_cert.dart';
import 'backup_qr_core.dart';
import 'lan_share.dart' show lanIPv4Addresses, pickLanIp;
import 'native.dart';
import 'state.dart';
import 'store.dart';
import 'theme.dart';

/* ============================================================
 * 数据备份 · 二维码传输（io 端：本机起临时 HTTPS 服务 / 扫码拉取）
 * ============================================================ */

String _randomToken() {
  final r = Random.secure();
  final sb = StringBuffer();
  for (var i = 0; i < 12; i++) {
    sb.write(r.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

/// 在后台 isolate 里 gzip 压缩备份 JSON（含大量 base64 图片时体积可降到约 1/3，
/// 蓝牙传输与二维码拉取都显著更快），避免阻塞 UI 线程。
List<int> _gzipIsolate(List<int> bytes) => gzip.encode(bytes);

/// 异步压缩备份文本：小内容直接同步压缩，较大内容走后台 isolate。
Future<List<int>> gzipBackupJson(String text) async {
  final raw = utf8.encode(text);
  if (raw.length < 256 * 1024) return gzip.encode(raw);
  try {
    return await compute(_gzipIsolate, raw).timeout(const Duration(seconds: 20));
  } catch (_) {
    return gzip.encode(raw);
  }
}

/// 解压 gzip 备份（兼容未压缩 JSON）：带 GZIP 魔数才解压，否则原样返回。
Future<String> gunzipBackupText(List<int> bytes) async {
  if (bytes.isEmpty) return '';
  final gz = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
  if (!gz) return utf8.decode(bytes);
  return utf8.decode(gzip.decode(bytes));
}

/// 导出端临时服务器：只对外提供当前这一份备份，弹层关闭即停止。
/// 每次开启现场生成临时自签证书，指纹写入二维码 `#fp=` 片段；私钥不落盘、不入库。
///
/// 支持：
/// - 多网卡候选地址切换（[ips] / [useIp]），WiFi 与热点并存时扫码打不开可换地址；
/// - gzip 传输（`Accept-Encoding: gzip` 或路径以 `.gz` 结尾时返回 `application/gzip`），
///   备份含图片时体积可降到约 1/3，拉取更快；
/// - 下载内容按需实时刷新（[fetcher]），避免弹层打开期间数据过期。
class BackupExportServer {
  HttpServer? _server;
  String _content = '';
  String Function()? _fetcher;
  String _token = '';
  String? _url;
  int _gen = 0;
  int _port = 0;
  String? _ip;
  List<String> _ips = const [];
  List<int>? _gzipCache;
  String? _gzipCacheFor;
  int served = 0;
  void Function()? onServed;

  String? get url => _url;
  String get token => _token;
  String get fingerprint => _fingerprint;
  String? get ip => _ip;
  int get port => _port;
  List<String> get ips => _ips;
  String _fingerprint = '';

  /// 切换对外展示的网卡地址（已排序的候选 [ips] 之一）
  bool useIp(String ip) {
    final p = _port;
    if (p <= 0 || !_ips.contains(ip)) return false;
    _ip = ip;
    _url = buildBackupQrUrl(ip, p, _token, fingerprint: _fingerprint);
    return true;
  }

  Future<String> start(
    String content, {
    String? certPem,
    String? keyPem,
    String? overrideIp,
    String Function()? fetcher,
  }) async {
    await stop();
    final gen = _gen;
    _content = content;
    _fetcher = fetcher;
    _gzipCache = null;
    _gzipCacheFor = null;
    _token = _randomToken();
    served = 0;
    // 未注入测试证书时，每次传输现场生成一张临时自签证书（私钥仅驻留内存）。
    final ephem = (certPem == null || keyPem == null)
        ? generateEphemeralBackupCert()
        : null;
    final cert = certPem ?? ephem!.certPem;
    final key = keyPem ?? ephem!.keyPem;
    _fingerprint = certFingerprint(certDerFromPem(cert));
    final ctx = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(cert), password: '')
      ..usePrivateKeyBytes(utf8.encode(key), password: '');
    final server = await HttpServer.bindSecure(
      InternetAddress.anyIPv4,
      0,
      ctx,
      shared: false,
    );
    if (gen != _gen) {
      try {
        await server.close(force: true);
      } catch (_) {}
      throw StateError('传输已取消');
    }
    server.idleTimeout = null;
    _server = server;
    server.listen(_handle, onError: (_) {}, cancelOnError: false);
    final all = overrideIp != null ? [overrideIp] : await lanIPv4Addresses();
    final ip = overrideIp ?? pickLanIp(all);
    final cands = <String>[];
    if (ip != null) cands.add(ip);
    for (final a in all) {
      if (a.isNotEmpty && !cands.contains(a) && pickLanIp([a]) != null) {
        cands.add(a);
      }
    }
    cands.sort((a, b) {
      int sc(String x) {
        if (x.startsWith('192.168.')) return 3;
        if (x.startsWith('10.')) return 2;
        return 1;
      }

      final d = sc(b).compareTo(sc(a));
      return d != 0 ? d : a.compareTo(b);
    });
    if (gen != _gen) {
      await stop();
      throw StateError('传输已取消');
    }
    if (ip == null) {
      await stop();
      throw StateError('未找到局域网 IPv4 地址（WiFi 可能未连接）');
    }
    _port = server.port;
    _ip = ip;
    _ips = cands;
    _url = buildBackupQrUrl(ip, server.port, _token, fingerprint: _fingerprint);
    return _url!;
  }

  void updateContent(String content) {
    _content = content;
    _gzipCache = null;
  }

  String _currentContent() {
    final f = _fetcher;
    if (f != null) {
      try {
        final s = f();
        if (s.isNotEmpty) _content = s;
      } catch (_) {}
    }
    return _content;
  }

  Future<void> stop() async {
    _gen++;
    final s = _server;
    _server = null;
    _url = null;
    _fingerprint = '';
    _content = '';
    _fetcher = null;
    _gzipCache = null;
    _gzipCacheFor = null;
    _ip = null;
    _port = 0;
    _ips = const [];
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (_) {}
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final base = '$kBackupQrPathPrefix$_token';
      final path = req.uri.path;
      // 仅允许 GET：原样 JSON（兼容旧客户端）或 .gz 压缩流
      final isGzPath = path == '$base.gz';
      final okPath = path == base || isGzPath;
      if (req.method != 'GET' || !okPath) {
        res.statusCode = HttpStatus.notFound;
        res.write('not found');
        await res.close();
        return;
      }
      final text = _currentContent();
      final accept = (req.headers.value(HttpHeaders.acceptEncodingHeader) ?? '')
          .toLowerCase();
      final wantGz = isGzPath ||
          (accept.contains('gzip') && text.length > 64 * 1024);
      if (wantGz) {
        List<int> gz;
        if (identical(_gzipCacheFor, text) && _gzipCache != null) {
          gz = _gzipCache!;
        } else {
          gz = await gzipBackupJson(text);
          _gzipCache = gz;
          _gzipCacheFor = text;
        }
        res.statusCode = HttpStatus.ok;
        res.headers.contentType =
            ContentType('application', 'gzip', charset: 'utf-8');
        res.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        res.headers.contentLength = gz.length;
        res.add(gz);
        await res.close();
      } else {
        res.statusCode = HttpStatus.ok;
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        res.write(text);
        await res.close();
      }
      served++;
      onServed?.call();
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }
}

/// 导入端：拉取对方导出的备份文本（只接受二维码 `#fp=` 指定的本次临时证书）。
/// 支持 gzip（请求头 `Accept-Encoding: gzip`）与未压缩 JSON。
Future<String> fetchBackupText(String url) async {
  final pinned = backupFingerprintFromUrl(url);
  if (pinned == null) throw StateError('备份二维码缺少证书指纹');
  if (Uri.parse(url).scheme != 'https') {
    throw StateError('备份传输必须使用 HTTPS');
  }
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 15)
    ..badCertificateCallback = (cert, host, port) =>
        fingerprintEquals(certFingerprint(cert.der), pinned);
  try {
    final req = await client
        .getUrl(Uri.parse(url))
        .timeout(const Duration(seconds: 12));
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode != HttpStatus.ok) {
      throw StateError('HTTP ${res.statusCode}');
    }
    // 整体 60 秒看门狗：慢速连接不至于无限挂起（按实际吞吐放宽）
    final gz = (res.headers.value(HttpHeaders.contentEncodingHeader) ?? '')
        .toLowerCase()
        .contains('gzip');
    final bytes = await res.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (b, chunk) => b..add(chunk),
    ).timeout(const Duration(seconds: 60));
    final raw = bytes.takeBytes();
    if (gz || (raw.length >= 2 && raw[0] == 0x1f && raw[1] == 0x8b)) {
      return gunzipBackupText(raw);
    }
    return utf8.decode(raw);
  } finally {
    client.close(force: true);
  }
}

/// 二维码传输的目标体积：超过此值提示用户备份较大、拉取较慢。
const int kBackupQrWarnBytes = 8 * 1024 * 1024;

String formatBackupBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${i == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(i == 1 ? 1 : 2)} ${units[i]}';
}

/* ---------- 二维码导出弹层 ---------- */
Future<void> showBackupQrExportDialog(BuildContext context, AppState app) {
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierColor: const Color(0x80000000),
    builder: (_) => _BackupQrExportDialog(app: app),
  );
}

class _BackupQrExportDialog extends StatefulWidget {
  final AppState app;
  const _BackupQrExportDialog({Key? key, required this.app}) : super(key: key);

  @override
  State<_BackupQrExportDialog> createState() => _BackupQrExportDialogState();
}

class _BackupQrExportDialogState extends State<_BackupQrExportDialog> {
  final BackupExportServer _server = BackupExportServer();
  bool _starting = true;
  bool _serving = false;
  String? _url;
  String? _error;
  int _trying = 0;

  @override
  void initState() {
    super.initState();
    Native.keepScreenOn(true);
    _server.onServed = () {
      if (mounted) setState(() {});
    };
    _start();
  }

  Future<void> _start() async {
    if (_serving && _server.url != null) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    final tryId = ++_trying;
    try {
      // 内容按需在请求时实时生成（fetcher），打开弹层时先只试一小段，避免大备份卡住启动
      final url = await _server.start(
        widget.app.buildBackupJson(),
        fetcher: widget.app.buildBackupJson,
      );
      if (!mounted || tryId != _trying) return;
      setState(() {
        _url = url;
        _starting = false;
        _serving = true;
      });
    } catch (e) {
      if (!mounted || tryId != _trying) return;
      setState(() {
        _starting = false;
        _serving = false;
        _error = '启动传输服务失败：请确认已连接 Wi-Fi 后重试';
      });
    }
  }

  void _switchIp(String ip) {
    if (!_server.useIp(ip)) return;
    setState(() => _url = _server.url);
  }

  @override
  void dispose() {
    Native.keepScreenOn(false);
    _server.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.app.accent;
    final ips = _server.ips;
    final showSwitch = _serving && ips.length > 1 && _url != null;
    final backupSize = utf8.encode(widget.app.buildBackupJson()).length;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        decoration: BoxDecoration(
          color: const Color(0xFF1D1E23),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white12),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.qrCode,
                      size: 19, color: Colors.white70),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('二维码导出备份',
                        style:
                            ts(16, w: FontWeight.w700, color: Colors.white)),
                  ),
                  GestureDetector(
                    key: const ValueKey('backup-qr-export-close'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).pop(),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(LucideIcons.circleX,
                          size: 20, color: Colors.white54),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_starting)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                  ),
                )
              else if (_error != null) ...[
                const SizedBox(height: 6),
                const Icon(LucideIcons.wifiOff, size: 36, color: Colors.white38),
                const SizedBox(height: 10),
                Text(_error!,
                    key: const ValueKey('backup-qr-export-error'),
                    textAlign: TextAlign.center,
                    style: ts(13, color: Colors.white70, h: 1.5)),
                const SizedBox(height: 12),
                Center(
                  child: TextButton(
                    key: const ValueKey('backup-qr-export-retry'),
                    onPressed: _start,
                    child: Text('重试',
                        style:
                            ts(13, w: FontWeight.w600, color: Colors.white)),
                  ),
                ),
              ] else if (_url != null) ...[
                Center(
                  child: Container(
                    key: const ValueKey('backup-qr-export-qr'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: QrImageView(
                      data: _url!,
                      size: 196,
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '备份大小约 ${formatBackupBytes(backupSize)}（传输时自动压缩）。',
                  key: const ValueKey('backup-qr-export-size'),
                  textAlign: TextAlign.center,
                  style: ts(11.5, color: Colors.white54, h: 1.5),
                ),
                if (backupSize > kBackupQrWarnBytes) ...[
                  const SizedBox(height: 4),
                  Text(
                    '备份含较多图片，拉取可能较慢；请让两台设备靠近路由器并保持本弹层不要关闭。',
                    textAlign: TextAlign.center,
                    style: ts(11, color: const Color(0xFFFFC777), h: 1.5),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  '在另一台设备打开 拾学 AI → 我的 → 储存空间 → 扫码导入备份，扫描上方二维码即可接收当前备份。',
                  textAlign: TextAlign.center,
                  style: ts(12, color: Colors.white70, h: 1.6),
                ),
                const SizedBox(height: 10),
                Text(
                  '备份包含头像、批改截图、会话图片与演示源码；备份不含 API Key。',
                  textAlign: TextAlign.center,
                  style: ts(11, color: Colors.white38, h: 1.5),
                ),
                if (showSwitch) ...[
                  const SizedBox(height: 8),
                  Center(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final ip in ips)
                          GestureDetector(
                            key: ValueKey('backup-qr-ip-$ip'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _switchIp(ip),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: ip == _server.ip
                                    ? Colors.white.withOpacity(0.16)
                                    : Colors.white.withOpacity(0.06),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: ip == _server.ip
                                      ? Colors.white38
                                      : Colors.white12,
                                ),
                              ),
                              child: Text(
                                ip,
                                style: ts(
                                  11.5,
                                  w: ip == _server.ip
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: ip == _server.ip
                                      ? Colors.white
                                      : Colors.white60,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '对方扫码连接失败时，换一个网卡地址再扫码',
                    textAlign: TextAlign.center,
                    style: ts(10.5, color: Colors.white38),
                  ),
                ],
                const SizedBox(height: 10),
                Center(
                  child: Text(
                    _server.served > 0
                        ? '已接收 ${_server.served} 次'
                        : '等待另一台设备扫码…',
                    key: const ValueKey('backup-qr-served'),
                    style: ts(
                      12,
                      w: FontWeight.w600,
                      color: _server.served > 0
                          ? accent.hex
                          : Colors.white54,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: TextButton(
                    key: const ValueKey('backup-qr-export-done'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('完成',
                        style: ts(13, w: FontWeight.w600, color: Colors.white)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/* ---------- 扫码导入弹层 ---------- */
Future<void> showBackupQrImportDialog(BuildContext context, AppState app) {
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierColor: const Color(0x80000000),
    builder: (_) => _BackupQrImportDialog(app: app),
  );
}

class _BackupQrImportDialog extends StatefulWidget {
  final AppState app;
  const _BackupQrImportDialog({Key? key, required this.app}) : super(key: key);

  @override
  State<_BackupQrImportDialog> createState() => _BackupQrImportDialogState();
}

class _BackupQrImportDialogState extends State<_BackupQrImportDialog>
    with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
  );
  final TextEditingController _linkCtrl = TextEditingController();
  MobileScannerException? _camError;
  bool _busy = false;
  bool _picking = false;
  String _status = '';
  String _warn = '';
  DateTime? _lastWarn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _pauseCamera();
    } else if (state == AppLifecycleState.resumed) {
      _resumeCamera();
    }
  }

  Future<void> _pauseCamera() async {
    try {
      if (_controller.value.isRunning) await _controller.stop();
    } catch (_) {}
  }

  Future<void> _resumeCamera() async {
    try {
      if (!_controller.value.isRunning) {
        if (mounted && _camError != null) setState(() => _camError = null);
        await _controller.start();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _linkCtrl.dispose();
    try {
      unawaited(_controller.dispose().catchError((_) {}));
    } catch (_) {}
    super.dispose();
  }

  void _showWarn(String text) {
    final now = DateTime.now();
    if (_lastWarn != null &&
        now.difference(_lastWarn!) < const Duration(milliseconds: 1500)) {
      return;
    }
    _lastWarn = now;
    if (mounted) setState(() => _warn = text);
  }

  void _onDetect(BarcodeCapture capture) {
    if (_busy || !mounted) return;
    for (final b in capture.barcodes) {
      final raw = (b.rawValue ?? '').trim();
      if (raw.isEmpty) continue;
      final url = normalizeBackupQrContent(raw);
      if (url == null) {
        _showWarn('不是拾学 AI 的备份二维码');
        return;
      }
      _receive(url);
      return;
    }
  }

  Future<void> _receive(String url) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _warn = '';
      _status = '正在接收备份…';
    });
    await _pauseCamera();
    var gotText = false;
    try {
      final text = await fetchBackupText(url).timeout(const Duration(seconds: 75));
      gotText = true;
      if (!mounted) return;
      setState(() => _status = '正在校验并导入…');
      final ok = await widget.app.importBackupText(text);
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop();
        return;
      }
      setState(() {
        _busy = false;
        _status = '';
        _warn = '备份内容无效，请确认对方导出的是拾学备份';
      });
      await _resumeCamera();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '';
        _warn = gotText
            ? '备份校验失败：内容可能不完整，请让对方重新导出后再试'
            : '连接失败：请确认两台设备在同一 Wi-Fi、对方导出弹层未关闭，并在对方弹层里换一个网卡地址再扫码';
      });
      await _resumeCamera();
    }
  }

  Future<void> _receiveFromInput() async {
    if (_busy) return;
    final raw = _linkCtrl.text.trim();
    if (raw.isEmpty) {
      _showWarn('请粘贴备份链接');
      return;
    }
    final url = normalizeBackupQrContent(raw);
    if (url == null) {
      _showWarn('不是拾学 AI 的备份链接');
      return;
    }
    await _receive(url);
  }

  Future<void> _pickFromGallery() async {
    if (_picking || _busy) return;
    setState(() => _picking = true);
    await _pauseCamera();
    try {
      // 读原图字节直接识别：pickImage 会把小二维码压缩糊掉
      final raw = await AppStore.pickQrImage();
      if (!mounted) return;
      if (raw == null) {
        _showWarn('未在图片中识别到二维码');
      } else {
        final url = normalizeBackupQrContent(raw);
        if (url == null) {
          _showWarn('图片中的二维码不是拾学 AI 的备份码');
        } else {
          await _receive(url);
        }
      }
    } catch (_) {
      if (mounted) _showWarn('图片读取失败');
    } finally {
      await _resumeCamera();
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _retryCamera() async {
    final prev = _camError;
    setState(() => _camError = null);
    try {
      await _controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;
      if (!_controller.value.isRunning) {
        setState(() => _camError = prev ??
            MobileScannerException(
              errorCode: MobileScannerErrorCode.permissionDenied,
            ));
      }
    } catch (_) {
      if (mounted) setState(() => _camError = prev);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.app.accent;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        decoration: BoxDecoration(
          color: const Color(0xFF1D1E23),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white12),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.scanLine,
                      size: 19, color: Colors.white70),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('扫码导入备份',
                        style:
                            ts(16, w: FontWeight.w700, color: Colors.white)),
                  ),
                  GestureDetector(
                    key: const ValueKey('backup-qr-import-close'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).pop(),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(LucideIcons.circleX,
                          size: 20, color: Colors.white54),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_busy) ...[
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 34),
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                  ),
                ),
                Text(_status,
                    key: const ValueKey('backup-qr-import-status'),
                    textAlign: TextAlign.center,
                    style: ts(13, color: Colors.white70)),
              ] else if (_camError != null) ...[
                const SizedBox(height: 6),
                const Icon(LucideIcons.cameraOff,
                    size: 36, color: Colors.white38),
                const SizedBox(height: 10),
                Text(
                  _camError!.errorCode ==
                          MobileScannerErrorCode.permissionDenied
                      ? '未获得相机权限，请在系统设置中开启后重试'
                      : '无法打开相机，请检查相机权限后重试',
                  textAlign: TextAlign.center,
                  style: ts(13, color: Colors.white70, h: 1.5),
                ),
                const SizedBox(height: 12),
                Center(
                  child: TextButton(
                    key: const ValueKey('backup-qr-import-retry'),
                    onPressed: _retryCamera,
                    child: Text('重试',
                        style:
                            ts(13, w: FontWeight.w600, color: Colors.white)),
                  ),
                ),
              ] else ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    height: 240,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: MobileScanner(
                            controller: _controller,
                            onDetect: _onDetect,
                            errorBuilder: (context, error, child) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted &&
                                    _camError?.errorCode != error.errorCode) {
                                  setState(() => _camError = error);
                                }
                              });
                              return const ColoredBox(color: Colors.black);
                            },
                            placeholderBuilder: (context, child) =>
                                const ColoredBox(color: Colors.black),
                          ),
                        ),
                        IgnorePointer(
                          child: Center(
                            child: Container(
                              width: 168,
                              height: 168,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: accent.hex.withOpacity(0.85),
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Text(
                '扫描另一台设备「二维码导出备份」里展示的二维码；两台设备需连接同一 Wi-Fi。',
                textAlign: TextAlign.center,
                style: ts(12, color: Colors.white70, h: 1.6),
              ),
              const SizedBox(height: 6),
              TextField(
                key: const ValueKey('backup-qr-link-input'),
                controller: _linkCtrl,
                style: ts(12.5, color: Colors.white),
                decoration: InputDecoration(
                  hintText: '或粘贴对方显示的备份链接',
                  hintStyle: ts(12, color: Colors.white38),
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Colors.white24),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: accent.hex),
                  ),
                ),
                onSubmitted: (_) => _receiveFromInput(),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    key: const ValueKey('backup-qr-link-go'),
                    onPressed: _busy ? null : _receiveFromInput,
                    child: Text('接收链接备份',
                        style: ts(12.5, color: Colors.white70)),
                  ),
                ],
              ),
              if (_warn.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(_warn,
                    key: const ValueKey('backup-qr-import-warn'),
                    textAlign: TextAlign.center,
                    style: ts(12, w: FontWeight.w600,
                        color: const Color(0xFFFF9B95))),
              ],
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton.icon(
                    key: const ValueKey('backup-qr-pick-image'),
                    onPressed: _picking ? null : _pickFromGallery,
                    icon: _picking
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(LucideIcons.image,
                            size: 16, color: Colors.white70),
                    label: Text('从相册图片识别',
                        style: ts(13, color: Colors.white70)),
                  ),
                  TextButton(
                    key: const ValueKey('backup-qr-import-done'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('关闭',
                        style: ts(13, w: FontWeight.w600, color: Colors.white)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
