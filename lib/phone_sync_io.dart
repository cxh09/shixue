import 'dart:async';
import 'safe_log.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

export 'phone_sync_html.dart';

import 'lan_share.dart';
import 'models.dart';
import 'native.dart';
import 'phone_sync_html.dart';
import 'theme.dart';
import 'widgets.dart';

/// 手机扫码同步收集到的内容
class PhoneSyncResult {
  final List<String> images = <String>[]; // JPEG data URL
  final List<PickedDoc> docs = <PickedDoc>[];
  String? text;

  bool get isEmpty =>
      images.isEmpty && docs.isEmpty && (text == null || text!.trim().isEmpty);
  int get count =>
      images.length + docs.length + ((text == null || text!.trim().isEmpty) ? 0 : 1);
}

/// 电脑端已收到的一条上传记录（用于手机端「已收到」列表与撤回，以及电脑端弹层内展示）。
class PhoneSyncRecord {
  final String id;
  final String kind; // image | file | text
  final String name;
  final int size;

  /// 删除定位键：file/text 用文件名（text 为空），image 用内容哈希；
  /// 手机端「撤回」会带此 key 回来，电脑端据此移除对应上传项。
  final String key;

  /// 列表展示用摘要：文字取前几十个字，图片 / 文件用名称。
  final String preview;

  const PhoneSyncRecord({
    required this.id,
    required this.kind,
    required this.name,
    required this.size,
    this.key = '',
    this.preview = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'name': name,
        'size': size,
        'key': key,
        if (preview.isNotEmpty) 'preview': preview,
      };
}

/// 局域网手机同步服务器：
/// 电脑端弹二维码 -> 手机同 WiFi 扫码 -> 上传图片/文件/文字，并可读取电脑端对话。
/// 随机 token 校验，弹层关闭即停服务器，不留后台常驻进程。
class PhoneSyncServer {
  HttpServer? _server;
  final String token;

  /// 上传回调：弹层会把自己的接收逻辑挂到这里（外部构造时可不传）
  void Function(PhoneSyncItem item) onItem;

  /// 手机端「已收到」列表出现「撤回」时回调（电脑端移除该上传项）
  void Function(String id, String key)? onDelete;

  /// 弹层注入监听：把外部传入的 onItem/onDelete 与弹层自己的处理串起来。
  /// 返回取消函数，弹层销毁时调用，避免常驻服务累积已销毁弹层的回调。
  VoidCallback attachListeners({
    required void Function(PhoneSyncItem item) onItem,
    void Function(String id, String key)? onDelete,
  }) {
    final prevItem = this.onItem;
    final prevDelete = this.onDelete;
    this.onItem = (item) {
      prevItem(item);
      onItem(item);
    };
    this.onDelete = (id, key) {
      prevDelete?.call(id, key);
      onDelete?.call(id, key);
    };
    return () {
      this.onItem = prevItem;
      this.onDelete = prevDelete;
    };
  }

  /// 手机页「API 配置」：读取电脑端模型接入配置（JSON，不含完整 Key）
  final String Function()? configProvider;

  /// 手机页「API 配置」：保存配置；返回 null 表示成功，否则返回错误文案
  final String? Function(Map<String, dynamic> data)? configSaver;

  /// 手机页直接对话：把网页带过来的消息历史交给电脑端代理请求 AI，返回回复文本
  final Future<String> Function(List<Map<String, dynamic>> messages)?
      chatHandler;

  /// 返回电脑端当前对话 JSON（供手机页展示）
  final String Function()? conversationProvider;

  /// 返回电脑端会话列表 JSON（供手机页「对话切换」抽屉展示）
  final String Function()? sessionsProvider;

  /// 手机端选择某个会话时回调
  final void Function(String id)? onSelectSession;

  /// 手机端点击「新对话」时回调
  final VoidCallback? onNewSession;

  final String title;
  final bool allowImages;
  final bool allowFiles;
  final bool allowText;
  final int maxImages;

  String? _url;
  String? get url => _url;
  String? _ip;
  String? get ip => _ip;
  int? _port;

  /// 本机可被手机访问的所有候选地址（多网卡 / 热点 / 虚拟网卡时供用户切换）
  List<String> _ips = const [];
  List<String> get ips => _ips;

  /// 已收到列表（供手机端 /hello 轮询）
  final List<PhoneSyncRecord> _records = <PhoneSyncRecord>[];
  List<PhoneSyncRecord> get records => List.unmodifiable(_records);
  final Set<String> _freshIds = <String>{};
  int _seq = 0;

  /// 最近一次收到上传的时间（用于弹层里「已连接」状态判断）
  DateTime? _lastUploadAt;
  DateTime? get lastUploadAt => _lastUploadAt;

  PhoneSyncServer({
    String? token,
    void Function(PhoneSyncItem item)? onItem,
    this.onDelete,
    this.conversationProvider,
    this.sessionsProvider,
    this.onSelectSession,
    this.onNewSession,
    this.configProvider,
    this.configSaver,
    this.chatHandler,
    this.title = '手机联动',
    this.allowImages = true,
    this.allowFiles = true,
    this.allowText = true,
    this.maxImages = 9,
  }) : token = token ?? _randomToken(),
       onItem = onItem ?? ((_) {});

  static String _randomToken() {
    final rnd = Random.secure();
    return List.generate(
      16,
      (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<String>? _starting;
  int _gen = 0;

  Future<String> start() {
    final cur = _starting;
    if (cur != null) return cur;
    final f = _doStart();
    _starting = f;
    f.whenComplete(() {
      if (identical(_starting, f)) _starting = null;
    }).catchError((_) => '');
    return f;
  }

  Future<String> _doStart() async {
    await stop();
    final gen = _gen;
    final server =
        await HttpServer.bind(InternetAddress.anyIPv4, 0, shared: false);
    if (gen != _gen) {
      try {
        await server.close(force: true);
      } catch (e) { logIgnored(e); }
      throw StateError('服务已停止');
    }
    _server = server;
    // 关闭 Dart HttpServer 默认的 120 秒空闲连接巡检定时器：
    // 常驻服务本身不依赖它清理连接，同时避免后台无意义的周期唤醒与测试残留定时器。
    server.idleTimeout = null;
    server.listen(_handle, onError: (_) {}, cancelOnError: false);
    final all = await lanIPv4Addresses();
    if (gen != _gen) {
      await stop();
      throw StateError('服务已停止');
    }
    final ip = pickLanIp(all);
    if (ip == null) {
      await stop();
      throw StateError('未找到局域网 IPv4 地址（WiFi 可能未连接）');
    }
    _ip = ip;
    _port = server.port;
    _ips = sortLanIps(all);
    _url = phoneSyncUrl(ip, server.port, token);
    return _url!;
  }

  /// 手动切换到另一张网卡的地址（WiFi / 热点 / 有线），便于同一路由器多网段时重试
  void switchIp(String ip) {
    final port = _port;
    if (port == null || ip == _ip) return;
    _ip = ip;
    _url = phoneSyncUrl(ip, port, token);
  }

  /// 重新扫描本机网卡，更新候选地址（网络切换后可刷新）
  Future<void> refreshIps() async {
    final all = await lanIPv4Addresses();
    _ips = sortLanIps(all);
    final cur = _ip;
    if (cur == null || !_ips.contains(cur)) {
      final best = pickLanIp(all);
      if (best != null) switchIp(best);
    }
  }

  Future<void> stop() async {
    _gen++;
    final s = _server;
    _server = null;
    _url = null;
    _ip = null;
    _port = null;
    _ips = const [];
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (e) { logIgnored(e); }
    }
  }

  /// 新增一条已收记录（供 _handle 上传与测试调用）
  PhoneSyncRecord _addRecord(PhoneSyncItem item) {
    final key = item.kind == 'file'
        ? (item.name ?? 'file')
        : (item.kind == 'text' ? 'text' : _quickHash(item.image ?? ''));
    var preview = item.displayName;
    if (item.kind == 'text') {
      final t = (item.text ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
      preview = t.length > 60 ? '${t.substring(0, 60)}…' : t;
    }
    final rec = PhoneSyncRecord(
      id: '${++_seq}-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      kind: item.kind,
      name: item.displayName,
      size: item.kind == 'file'
          ? (item.bytes?.length ?? 0)
          : (item.kind == 'image'
              ? (item.size ?? (item.image?.length ?? 0))
              : utf8.encode(item.text ?? '').length),
      key: key,
      preview: preview,
    );
    _records.add(rec);
    _freshIds.add(rec.id);
    _lastUploadAt = DateTime.now();
    return rec;
  }

  /// 移除一条记录（手机端撤回 / 电脑端删除），返回被移除前的位置索引
  int? _removeRecord(String id) {
    final i = _records.indexWhere((r) => r.id == id);
    if (i < 0) return null;
    _records.removeAt(i);
    _freshIds.remove(id);
    return i;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    var responded = false;
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && (path == '/' || path == '/index.html')) {
        // 页面本身是无数据静态壳；token 由扫码地址的 # 片段带给页面 JS
        res.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
        res.write(buildPhoneSyncHtml(
          token,
          title,
          allowImages: allowImages,
          allowFiles: allowFiles,
          allowText: allowText,
          maxImages: maxImages,
        ));
        await res.close();
        responded = true;
        return;
      }
      // 所有数据接口都要求请求头携带 x-sync-token，token 不出现在 URL 中
      if (path.startsWith('/api/') &&
          req.headers.value('x-sync-token') != token) {
        res.statusCode = HttpStatus.forbidden;
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        res.write(jsonEncode({'ok': false, 'error': 'token 无效或已过期'}));
        await res.close();
        responded = true;
        return;
      }
      if (req.method == 'GET' && path == '/api/conversation') {
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        res.write(conversationProvider?.call() ??
            encodePhoneSyncConversation(const []));
        await res.close();
        responded = true;
        return;
      }
      if (req.method == 'GET' && path == '/api/sessions') {
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        res.write(sessionsProvider?.call() ?? '{"sessions":[]}');
        await res.close();
        responded = true;
        return;
      }
      if (req.method == 'GET' && path == '/api/config') {
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        res.write(configProvider?.call() ??
            jsonEncode({
              'ok': true,
              'baseUrl': '',
              'model': '',
              'visionModel': '',
              'hasKey': false,
              'keyHint': '',
              'thinking': true,
              'webSearch': false,
            }));
        await res.close();
        responded = true;
        return;
      }
      if (req.method == 'POST' && path == '/api/config') {
        final bytes = await _readLimited(req, 16 * 1024);
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! Map) throw const FormatException('invalid config');
        final data = Map<String, dynamic>.from(decoded);
        final saver = configSaver;
        final String? err = saver == null ? '当前模式不支持远程配置' : saver(data);
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        if (err != null) {
          res.statusCode = HttpStatus.badRequest;
          res.write(jsonEncode({'ok': false, 'error': err}));
        } else {
          var cfg = const <String, dynamic>{};
          try {
            final c = jsonDecode(configProvider?.call() ?? '{}');
            if (c is Map) cfg = Map<String, dynamic>.from(c);
          } catch (_) {}
          res.write(jsonEncode({'ok': true, 'config': cfg}));
        }
        await res.close();
        responded = true;
        return;
      }
      if (req.method == 'POST' && path == '/api/chat') {
        final bytes = await _readLimited(req, 32 * 1024 * 1024);
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! Map) throw const FormatException('invalid chat payload');
        final rawMsgs = decoded['messages'];
        if (rawMsgs is! List || rawMsgs.isEmpty) {
          throw const FormatException('消息不能为空');
        }
        final msgs = <Map<String, dynamic>>[];
        for (final m in rawMsgs) {
          if (m is Map) msgs.add(Map<String, dynamic>.from(m));
        }
        final handler = chatHandler;
        if (handler == null) throw const FormatException('当前模式不支持在线对话');
        final reply = await handler(msgs);
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        res.write(jsonEncode({'ok': true, 'reply': reply}));
        await res.close();
        responded = true;
        return;
      }
      if (req.method == 'POST' && path == '/api/session') {
        final bytes = await _readLimited(req, 16 * 1024);
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! Map) throw const FormatException('invalid session action');
        final action = decoded['action']?.toString() ?? '';
        if (action == 'new') {
          onNewSession?.call();
        } else if (action == 'open') {
          final id = decoded['id']?.toString() ?? '';
          if (id.isEmpty) throw const FormatException('empty session id');
          onSelectSession?.call(id);
        } else {
          throw FormatException('unknown session action: $action');
        }
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        res.write('{"ok":true}');
        await res.close();
        responded = true;
        return;
      }
      if (req.method == 'GET' && path == '/api/hello') {
        // 手机轮询：返回连接状态 + 已收列表 + 新到达项（高亮），并消费 fresh 标记
        final fresh = _freshIds.toList();
        _freshIds.clear();
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        res.write(jsonEncode({
          'ok': true,
          'title': title,
          'count': _records.length,
          'items': [for (final r in _records) r.toJson()],
          'fresh': fresh,
          'now': DateTime.now().millisecondsSinceEpoch,
        }));
        await res.close();
        responded = true;
        return;
      }
      if (req.method == 'POST' && path == '/api/upload') {
        final bytes = await _readLimited(req, 60 * 1024 * 1024);
        final body = utf8.decode(bytes);
        var decoded = const <String, dynamic>{};
        try {
          final d = jsonDecode(body);
          if (d is Map) decoded = Map<String, dynamic>.from(d);
        } catch (_) {
          throw const FormatException('invalid json');
        }
        if (decoded['kind'] == 'delete') {
          // 手机端撤回：删除已收项并通知电脑端
          final id = decoded['id']?.toString() ?? '';
          final key = decoded['key']?.toString() ?? '';
          final idx = _removeRecord(id);
          onDelete?.call(id, key);
          res.headers.contentType =
              ContentType('application', 'json', charset: 'utf-8');
          res.write(jsonEncode({'ok': true, 'removed': idx != null}));
          await res.close();
          responded = true;
          return;
        }
        final item = parsePhoneSyncPayload(body);
        if (item.kind == 'image' && !allowImages) {
          throw const FormatException('当前模式不支持图片');
        }
        if (item.kind == 'file' && !allowFiles) {
          throw const FormatException('当前模式不支持文件');
        }
        if (item.kind == 'text' && !allowText) {
          throw const FormatException('当前模式不支持文字');
        }
        onItem(item);
        _addRecord(item);
        res.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        res.write('{"ok":true}');
        await res.close();
        responded = true;
        return;
      }
      res.statusCode = HttpStatus.notFound;
      res.write('Not found');
      await res.close();
      responded = true;
    } catch (e) {
      if (!responded) {
        try {
          // 令牌校验失败已单独返回 403；其余格式/大小错误区分 413，便于客户端提示
          final msg = formatSyncError(e);
          res.statusCode = msg.contains('过大')
              ? HttpStatus.requestEntityTooLarge
              : HttpStatus.badRequest;
          res.headers.contentType =
              ContentType('application', 'json', charset: 'utf-8');
          res.write(jsonEncode({'ok': false, 'error': formatSyncError(e)}));
          await res.close();
        } catch (e) { logIgnored(e); }
      }
    }
  }

  /// 读取请求体并限制最大长度，防止异常上传撑爆内存
  static Future<Uint8List> _readLimited(HttpRequest req, int maxBytes) async {
    final builder = BytesBuilder();
    int total = 0;
    await for (final chunk in req) {
      total += chunk.length;
      if (total > maxBytes) {
        throw const FormatException('内容过大（最大 45MB）');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }
}

/// 把底层异常转为面向用户的简明错误（手机端直接展示）
String formatSyncError(Object e) {
  final s = e.toString();
  if (e is FormatException) return e.message;
  if (s.contains('SocketException')) return '网络异常，请确认手机与电脑在同一 WiFi';
  if (s.contains('TimeoutException')) return '连接超时，请重试';
  if (s.contains('StateError')) return e.toString().replaceFirst('Bad state: ', '');
  return s;
}

/// 轻量哈希：给图片记录生成删除定位键（FNV-1a 32 位，足够区分一次会话里的上传）
String _quickHash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16);
}

/// 多网卡候选地址排序：优先 192.168 / 10 / 172 私有段，其余靠后
List<String> sortLanIps(List<String> all) {
  final seen = <String>{};
  final out = <String>[];
  for (final ip in all) {
    if (pickLanIp([ip]) == null) continue;
    if (seen.add(ip)) out.add(ip);
  }
  out.sort((a, b) {
    int score(String ip) {
      if (ip.startsWith('192.168.')) return 3;
      if (ip.startsWith('10.')) return 2;
      return 1;
    }
    final d = score(b).compareTo(score(a));
    if (d != 0) return d;
    return a.compareTo(b);
  });
  return out;
}

/// 弹出「手机联动」二维码弹层，返回手机上传的内容。
/// 传入外部常驻 [server] 时弹层关闭不会停止它；[onItem] 可在主动同步模式下实时处理每一条上传。
Future<PhoneSyncResult?> showPhoneSyncSheet(
  BuildContext context, {
  String title = '手机联动',
  String Function()? conversationProvider,
  String Function()? sessionsProvider,
  void Function(String id)? onSelectSession,
  VoidCallback? onNewSession,
  String Function()? configProvider,
  String? Function(Map<String, dynamic> data)? configSaver,
  Future<String> Function(List<Map<String, dynamic>> messages)? chatHandler,
  int maxImages = 9,
  bool allowImages = true,
  bool allowFiles = true,
  bool allowText = true,

  /// 单图/文档/文字模式：收到第一项即自动关闭；多图模式需手动点「完成」
  bool closeOnFirst = true,
  ValueChanged<PhoneSyncItem>? onItem,
  void Function(String id, String key)? onDelete,
  PhoneSyncServer? server,
}) {
  final nav = Navigator.of(context, rootNavigator: true);
  return trackModalRoute(
    nav,
    showDialog<PhoneSyncResult>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierColor: const Color(0x80000000),
      builder: (_) => PhoneSyncSheet(
        title: title,
        conversationProvider: conversationProvider,
        sessionsProvider: sessionsProvider,
        onSelectSession: onSelectSession,
        onNewSession: onNewSession,
        configProvider: configProvider,
        configSaver: configSaver,
        chatHandler: chatHandler,
        maxImages: maxImages,
        allowImages: allowImages,
        allowFiles: allowFiles,
        allowText: allowText,
        closeOnFirst: closeOnFirst,
        onItem: onItem,
        onDelete: onDelete,
        server: server,
      ),
    ),
  );
}

class PhoneSyncSheet extends StatefulWidget {
  final String title;
  final String Function()? conversationProvider;
  final String Function()? sessionsProvider;
  final void Function(String id)? onSelectSession;
  final VoidCallback? onNewSession;
  final String Function()? configProvider;
  final String? Function(Map<String, dynamic> data)? configSaver;
  final Future<String> Function(List<Map<String, dynamic>> messages)?
      chatHandler;
  final int maxImages;
  final bool allowImages;
  final bool allowFiles;
  final bool allowText;
  final bool closeOnFirst;
  final ValueChanged<PhoneSyncItem>? onItem;
  final void Function(String id, String key)? onDelete;
  final PhoneSyncServer? server;

  const PhoneSyncSheet({
    Key? key,
    required this.title,
    this.conversationProvider,
    this.sessionsProvider,
    this.onSelectSession,
    this.onNewSession,
    this.configProvider,
    this.configSaver,
    this.chatHandler,
    this.maxImages = 9,
    this.allowImages = true,
    this.allowFiles = true,
    this.allowText = true,
    this.closeOnFirst = true,
    this.onItem,
    this.onDelete,
    this.server,
  }) : super(key: key);

  @override
  State<PhoneSyncSheet> createState() => _PhoneSyncSheetState();
}

class _PhoneSyncSheetState extends State<PhoneSyncSheet> {
  late final PhoneSyncServer _server = widget.server ?? PhoneSyncServer(
        title: widget.title,
        conversationProvider: widget.conversationProvider,
        sessionsProvider: widget.sessionsProvider,
        onSelectSession: widget.onSelectSession,
        onNewSession: widget.onNewSession,
        configProvider: widget.configProvider,
        configSaver: widget.configSaver,
        chatHandler: widget.chatHandler,
        allowImages: widget.allowImages,
        allowFiles: widget.allowFiles,
        allowText: widget.allowText,
        maxImages: widget.maxImages,
      );
  final PhoneSyncResult _result = PhoneSyncResult();
  VoidCallback? _detach;
  String? _url;
  String? _error;
  bool _copied = false;
  bool _closing = false;
  bool _starting = false;

  /// 本次会话中最近收到的项（用于弹层内展示，最新在前）
  final List<PhoneSyncItem> _received = <PhoneSyncItem>[];
  String? _activeIp;
  Timer? _ipTimer;

  @override
  void initState() {
    super.initState();
    // 弹层打开期间保持屏幕常亮（电脑端等手机扫码时不想息屏）
    Native.keepScreenOn(true);
    // 把弹层的接收逻辑挂到 server 上（外部注入的常驻 server 也能联动「已收到」预览），
    // 弹层销毁时取消挂载，避免常驻服务累积旧弹层回调。
    _detach = _server.attachListeners(
      onItem: (item) {
        widget.onItem?.call(item);
        _onItem(item);
      },
      onDelete: (id, key) {
        widget.onDelete?.call(id, key);
        _onDeleted(id, key);
      },
    );
    // 自有 server 或外部注入但尚未启动的 server：都统一走 _start()
    // （外部已启动的只读取状态，不重复 start；弹层关闭时也不 stop 它，所有权归调用方）
    if (widget.server == null || widget.server!.url == null) {
      _start();
    } else {
      _url = _server.url;
      _activeIp = _server.ip;
      _beginIpTimer();
    }
  }

  void _beginIpTimer() {
    _ipTimer?.cancel();
    _ipTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      await _server.refreshIps();
      if (mounted) setState(() {});
    });
  }

  Future<void> _start() async {
    if (_starting) return;
    _starting = true;
    try {
      final url = await _server.start();
      if (!mounted) return;
      setState(() {
        _url = url;
        _error = null;
        _activeIp = _server.ip;
      });
      // 定期刷新网卡列表（WiFi / 热点切换后地址会变）
      _beginIpTimer();
    } catch (e) {
      if (mounted) setState(() => _error = formatSyncError(e));
    } finally {
      _starting = false;
    }
  }

  void _switchIp(String ip) {
    _server.switchIp(ip);
    setState(() {
      _activeIp = ip;
      _url = _server.url;
      _copied = false;
    });
  }

  @override
  void dispose() {
    _ipTimer?.cancel();
    _detach?.call();
    _detach = null;
    Native.keepScreenOn(false);
    // 自有 server 由弹层负责停止；外部注入的（如电脑模式常驻服务）不停止，关闭窗口不断连
    if (widget.server == null) _server.stop();
    super.dispose();
  }

  void _onItem(PhoneSyncItem item) {
    // 外部 onItem 已由 server 层分发（见 _server 构造 / attachListeners）
    if (item.kind == 'image' && item.image != null) {
      _result.images.add(item.image!);
    } else if (item.kind == 'file' && item.bytes != null) {
      _result.docs.add(
          PickedDoc(item.name ?? 'file', Uint8List.fromList(item.bytes!)));
    } else if (item.kind == 'text' && item.text != null) {
      _result.text = item.text;
    }
    _received.insert(0, item);
    if (!mounted) return;
    final maxImages = widget.maxImages;
    final done = widget.closeOnFirst
        ? _result.count >= 1
        : (widget.allowImages && maxImages > 0 && _result.images.length >= maxImages);
    if (done) {
      _finish();
    } else {
      setState(() {});
    }
  }

  /// 忙碌动态：「已同步 n 项」实时计数（onItem 已实时应用到电脑端）
  String _doneLabel() {
    if (_received.isEmpty) return '关闭';
    if (widget.server != null || widget.onItem != null) {
      return '关闭（已同步 ${_received.length} 项）';
    }
    return _result.count > 0 ? '完成并带回' : '关闭';
  }

  /// 手机端撤回：把弹层内「已收到」里对应的项也移除，并通知上层
  void _onDeleted(String id, String key) {
    // 外部 onDelete 已由 server 层分发
    _received.removeWhere((it) => it.deleteKey == key);
    if (mounted) setState(() {});
  }

  void _finish() {
    if (_closing) return;
    _closing = true;
    Future.microtask(() {
      if (mounted) Navigator.of(context).pop(_result);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ips = _server.ips;
    final showSwitch = ips.length > 1 && _url != null;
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
                  Icon(LucideIcons.smartphone,
                      size: 19, color: Colors.white.withOpacity(0.87)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(widget.title,
                        style: ts(16, w: FontWeight.w700, color: Colors.white)),
                  ),
                  if (_received.isNotEmpty)
                    Container(
                      key: const ValueKey('phone-sync-count'),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF5CD693).withOpacity(0.16),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text('已收 ${_received.length} 项',
                          style: ts(11, color: const Color(0xFF8BE0AE))),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Icon(LucideIcons.wifiOff, size: 36, color: Colors.white38),
                const SizedBox(height: 10),
                Text('启动失败：$_error',
                    key: const ValueKey('phone-sync-error'),
                    textAlign: TextAlign.center,
                    style: ts(13, color: Colors.white70, h: 1.5)),
                const SizedBox(height: 12),
                Center(
                  child: TextButton(
                    key: const ValueKey('phone-sync-retry'),
                    onPressed: _start,
                    child: Text('重试',
                        style: ts(13, w: FontWeight.w600, color: Colors.white)),
                  ),
                ),
              ] else if (_url == null) ...[
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                  ),
                ),
              ] else ...[
                Center(
                  child: Container(
                    key: const ValueKey('phone-sync-qr'),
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
                Center(
                  child: SelectableText(
                    _url!,
                    key: const ValueKey('phone-sync-url'),
                    textAlign: TextAlign.center,
                    style: ts(12.5, w: FontWeight.w600, color: Colors.white),
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: Text(
                    '关闭此窗口不会断开连接，手机可继续发送内容',
                    key: const ValueKey('phone-sync-hint'),
                    textAlign: TextAlign.center,
                    style: ts(10.5, color: Colors.white38),
                  ),
                ),
                // 多网卡：WiFi / 热点 / 有线地址不同，给个切换入口
                if (showSwitch) ...[
                  const SizedBox(height: 8),
                  Center(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final ip in ips)
                          Semantics(
                            button: true,
                            label: '切换到 $ip',
                            child: GestureDetector(
                              key: ValueKey('phone-sync-ip-$ip'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _switchIp(ip),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: ip == _activeIp
                                      ? Colors.white.withOpacity(0.16)
                                      : Colors.white.withOpacity(0.06),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                      color: ip == _activeIp
                                          ? Colors.white38
                                          : Colors.white12),
                                ),
                                child: Text(
                                  ip,
                                  style: ts(11.5,
                                      w: ip == _activeIp
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: ip == _activeIp
                                          ? Colors.white
                                          : Colors.white60),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Center(
                    child: Text('手机扫码打不开？试试点其他网卡地址重新扫码',
                        style: ts(10.5, color: Colors.white38)),
                  ),
                ],
                if (_received.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _ReceivedStrip(items: _received, count: _received.length),
                ],
              ],
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (_url != null)
                    TextButton.icon(
                      key: const ValueKey('phone-sync-copy'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _url!));
                        setState(() => _copied = true);
                      },
                      icon: Icon(
                          _copied ? LucideIcons.check : LucideIcons.copy,
                          size: 15,
                          color: Colors.white70),
                      label: Text(_copied ? '已复制' : '复制链接',
                          style: ts(12.5, color: Colors.white70)),
                    )
                  else
                    const SizedBox(),
                  TextButton(
                    key: const ValueKey('phone-sync-done'),
                    onPressed: _finish,
                    child: Text(
                      _doneLabel(),
                      style: ts(13, w: FontWeight.w600, color: Colors.white),
                    ),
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

/// 弹层里收到的条目缩略列表（图片显示缩略图，文件/文字显示类型图标 + 名称）
class _ReceivedStrip extends StatelessWidget {
  final List<PhoneSyncItem> items;
  final int count;
  const _ReceivedStrip({required this.items, required this.count});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text('已收到 $count 项（最新在上）',
              style: ts(11.5, color: Colors.white54)),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final it in items.take(12))
              it.kind == 'image' && it.image != null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        base64Decode(it.image!.split(',').last),
                        width: 52,
                        height: 52,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
                    )
                  : _ItemChip(item: it),
          ],
        ),
      ],
    );
  }
}

class _ItemChip extends StatelessWidget {
  final PhoneSyncItem item;
  const _ItemChip({required this.item});

  @override
  Widget build(BuildContext context) {
    final icon = item.kind == 'text'
        ? LucideIcons.messageSquare
        : LucideIcons.fileText;
    return Container(
      constraints: const BoxConstraints(maxWidth: 160),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white60),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              item.kind == 'text'
                  ? (item.text ?? '').trim()
                  : (item.name ?? '文件'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ts(11, color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }
}
