import 'dart:async';
import 'safe_log.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'html_view.dart';
import 'native.dart';
import 'state.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

/// 用系统扫码能力识别本地图片中的二维码/条码（Android 走 ML Kit 图片解码，
/// 无需额外依赖）；桌面与测试环境无原生实现，返回 null。纯函数便于单测。
Future<String?> decodeScanImageBytes(List<int> bytes) async {
  if (bytes.isEmpty) return null;
  try {
    return await Native.decodeQrFromImage(bytes);
  } catch (_) {
    return null;
  }
}

/// 扫码结果类型
enum ScanKind { link, wifi, contact, text }

/// 把扫描原始内容归一化为可展示文本（去首尾空白）
String normalizeScanRaw(String raw) => raw.trim();

/// 是否为可用浏览器打开的网址
bool isScanLink(String raw) {
  final u = Uri.tryParse(raw.trim());
  if (u == null) return false;
  final s = u.scheme.toLowerCase();
  return (s == 'http' || s == 'https') && u.host.isNotEmpty;
}

/// 把扫描到的 wifi 二维码（WIFI:T:...;S:...;P:...;;）解析为字段，
/// 非 wifi 内容返回 null。纯函数，便于单测。
Map<String, String>? parseScanWifi(String raw) {
  final t = raw.trim();
  if (!t.startsWith('WIFI:')) return null;
  final body = t.substring(5);
  final out = <String, String>{};
  var i = 0;
  while (i < body.length) {
    // 跳过连续分号（wifi 二维码以 ";;" 结尾）
    while (i < body.length && body[i] == ';') {
      i++;
    }
    if (i >= body.length) break;
    final colon = body.indexOf(':', i);
    if (colon < 0) break;
    final key = body.substring(i, colon).toUpperCase();
    var j = colon + 1;
    final sb = StringBuffer();
    while (j < body.length) {
      final ch = body[j];
      if (ch == '\\' && j + 1 < body.length) {
        final n = body[j + 1];
        sb.write(n == ';' || n == ',' || n == ':' || n == '"' || n == '\\'
            ? n
            : ch + n);
        j += 2;
      } else if (ch == ';') {
        break;
      } else {
        sb.write(ch);
        j++;
      }
    }
    out[key] = sb.toString();
    i = j + 1;
  }
  if (out.isEmpty) return null;
  if (out['S'] == null && out['P'] == null) return null;
  return out;
}

/// 把扫描到的名片二维码（MECARD:...;;）解析为字段，非名片内容返回 null。
Map<String, String>? parseScanContact(String raw) {
  final t = raw.trim();
  if (!t.startsWith('MECARD:')) return null;
  final out = <String, String>{};
  final parts = t.substring(7).split(';');
  for (final p in parts) {
    final idx = p.indexOf(':');
    if (idx <= 0) continue;
    out[p.substring(0, idx).toUpperCase()] = p.substring(idx + 1);
  }
  if (out.isEmpty) return null;
  return out;
}

/// 把原始扫码内容归类，供结果卡片按类型展示文案与快捷操作。
ScanKind classifyScan(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return ScanKind.text;
  if (parseScanWifi(t) != null) return ScanKind.wifi;
  if (parseScanContact(t) != null) return ScanKind.contact;
  if (isScanLink(t)) return ScanKind.link;
  return ScanKind.text;
}

/// 结果类型的中文名（用于卡片头部小标签）
String scanKindLabel(ScanKind kind) {
  switch (kind) {
    case ScanKind.link:
      return '网址链接';
    case ScanKind.wifi:
      return 'Wi-Fi 网络';
    case ScanKind.contact:
      return '名片信息';
    case ScanKind.text:
      return '文本内容';
  }
}

/// 取景框位置：居中正方形，边长受屏宽与屏高双重约束。
Rect scanFrameRect(Size size) {
  final side = math.min(size.width * 0.66, size.height * 0.62);
  return Rect.fromCenter(
    center: Offset(size.width / 2, size.height / 2),
    width: side,
    height: side,
  );
}

/// 取景框四个角标的线段：每个角各朝框内延伸，两条线段共 4 个端点。
///
/// [top] 为 true 表示位于取景框上边，[left] 为 true 表示位于取景框左边；
/// 四角因此得到四个朝向不同的 L 形，不会看起来完全一样。
/// 抽成顶层函数便于单测直接校验四角差异。
List<Offset> scanCornerSegments({
  required bool top,
  required bool left,
  required Size size,
  double len = 22.0,
  double edge = 2.0,
}) {
  final double cy = top ? edge : size.height - edge;
  final double cx = left ? edge : size.width - edge;
  final double hDir = left ? 1.0 : -1.0; // 横向延伸方向
  final double vDir = top ? 1.0 : -1.0; // 纵向延伸方向
  return <Offset>[
    Offset(cx, cy),
    Offset(cx + hDir * len, cy),
    Offset(cx, cy + vDir * len),
  ];
}

/// 扫码结果展示卡片：显示内容并提供复制、打开链接、带去答疑、重新扫描。
/// 独立成组件，便于在无相机的测试环境中验证交互。
class ScanResultPanel extends StatelessWidget {
  final AppState app;
  const ScanResultPanel(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // 订阅 AppState：结果被清空 / 替换时立即重建，不留残影
    final accent = AppScope.of(context).accent;
    final raw = app.scanRaw;
    final kind = classifyScan(raw);
    // 无结果时让出整个画面（遮罩点击收起是异步通知，这里提前退场避免残留一帧）
    if (raw.isEmpty) return const SizedBox.shrink();
    final link = kind == ScanKind.link;
    final wifi = kind == ScanKind.wifi ? parseScanWifi(raw) : null;
    final contact = kind == ScanKind.contact ? parseScanContact(raw) : null;
    final card = _buildCard(accent, raw, kind, link, wifi, contact);
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withOpacity(0.72),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 点卡片外的暗色区域收起结果，回到取景继续扫码
          onTap: app.clearScan,
          child: Material(
            color: Colors.transparent,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                top: false,
                child: LayoutBuilder(builder: (context, box) {
                  return ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 560,
                      maxHeight: box.maxHeight * 0.86,
                    ),
                    child: SingleChildScrollView(
                      child: GestureDetector(
                        // 吞掉卡片内点击，避免穿透到外层遮罩
                        behavior: HitTestBehavior.opaque,
                        onTap: () {},
                        child: card,
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCard(
    Accent accent,
    String raw,
    ScanKind kind,
    bool link,
    Map<String, String>? wifi,
    Map<String, String>? contact,
  ) {
    return Container(
      key: const ValueKey('scan-result-card'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.a(0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(LucideIcons.qrCode, size: 18, color: accent.hex),
              const SizedBox(width: 8),
              Text('扫描结果', style: ts(15, w: FontWeight.w700, color: C.strong)),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.a(0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  scanKindLabel(kind),
                  key: const ValueKey('scan-result-kind'),
                  style: ts(11, w: FontWeight.w600, color: accent.hex),
                ),
              ),
              const Spacer(),
              Semantics(
                button: true,
                label: '关闭结果',
                child: GestureDetector(
                  key: const ValueKey('scan-close'),
                  behavior: HitTestBehavior.opaque,
                  onTap: app.clearScan,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(LucideIcons.x, size: 18, color: C.text3),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (wifi != null)
            _WifiInfo(wifi: wifi)
          else if (contact != null)
            _ContactInfo(contact: contact),
          if (kind == ScanKind.text)
            // 文本内容：只给一个文字框，用户可自行长按选择处理，不放任何操作按钮
            Container(
              constraints: const BoxConstraints(minHeight: 120, maxHeight: 260),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: C.fill,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  raw,
                  key: const ValueKey('scan-result-text'),
                  style: ts(14, color: C.text, h: 1.6),
                ),
              ),
            )
          else if (wifi == null && contact == null)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: C.fill,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                raw,
                key: const ValueKey('scan-result-text'),
                style: ts(14, color: C.text, h: 1.5),
              ),
            ),
          // 文本 / 网址不显示任何操作按钮：文本由用户自行处理，网址直接进应用内 WebView
          if (!link && kind != ScanKind.text) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _ScanBtn(
                    key: const ValueKey('scan-copy'),
                    icon: LucideIcons.copy,
                    label: '复制',
                    onTap: app.scanCopy,
                  ),
                ),
                if (wifi != null)
                  Expanded(
                    child: _ScanBtn(
                      key: const ValueKey('scan-open-link'),
                      icon: LucideIcons.wifi,
                      label: '复制 Wi-Fi',
                      onTap: app.scanCopy,
                    ),
                  ),
                Expanded(
                  child: _ScanBtn(
                    key: const ValueKey('scan-to-ask'),
                    icon: LucideIcons.messageCircle,
                    label: '填入答疑',
                    accent: true,
                    onTap: app.scanToAsk,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Wi-Fi 二维码的解析结果展示（网络名 / 加密 / 密码）
class _WifiInfo extends StatelessWidget {
  final Map<String, String> wifi;
  const _WifiInfo({required this.wifi});

  @override
  Widget build(BuildContext context) {
    final ssid = wifi['S'] ?? '';
    final pass = wifi['P'] ?? '';
    final auth = (wifi['T'] ?? '').toUpperCase();
    final enc = switch (auth) {
      'WPA' || 'WPA2' || 'WPA3' => '加密',
      'WEP' => 'WEP',
      'NOPASS' => '开放',
      _ => (auth.isEmpty ? '未知' : auth),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: C.fill,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(ssid,
              key: const ValueKey('scan-wifi-ssid'),
              style: ts(15, w: FontWeight.w700, color: C.strong)),
          const SizedBox(height: 6),
          Text('加密方式：$enc', style: ts(12.5, color: C.text2)),
          if (pass.isNotEmpty) ...[
            const SizedBox(height: 2),
            SelectableText('密码：$pass',
                key: const ValueKey('scan-wifi-pass'),
                style: ts(12.5, color: C.text2)),
          ],
        ],
      ),
    );
  }
}

/// 名片二维码的解析结果展示
class _ContactInfo extends StatelessWidget {
  final Map<String, String> contact;
  const _ContactInfo({required this.contact});

  @override
  Widget build(BuildContext context) {
    final rows = <String>[
      if ((contact['N'] ?? '').isNotEmpty) '姓名：${contact['N']}',
      if ((contact['T'] ?? '').isNotEmpty) '电话：${contact['T']}',
      if ((contact['TEL'] ?? '').isNotEmpty) '电话：${contact['TEL']}',
      if ((contact['EMAIL'] ?? '').isNotEmpty) '邮箱：${contact['EMAIL']}',
      if ((contact['ORG'] ?? '').isNotEmpty) '单位：${contact['ORG']}',
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: C.fill,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1.5),
              child: SelectableText(r, style: ts(13, color: C.text, h: 1.5)),
            ),
          if (rows.isEmpty)
            Text('名片编码：${contact.entries.first.value}',
                style: ts(13, color: C.text)),
        ],
      ),
    );
  }
}

class _ScanBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool accent;
  const _ScanBtn({
    Key? key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.accent = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final a = AppScope.read(context).accent;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          margin: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            color: accent ? a.a(0.14) : C.fill,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accent ? a.a(0.5) : C.lineSoft),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: accent ? a.hex : C.text2),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ts(12.5, w: FontWeight.w600, color: accent ? a.hex : C.text2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 全屏扫码页：相机预览 + 取景框 + 结果弹层
class ScanPage extends StatefulWidget {
  final AppState app;
  const ScanPage(this.app, {Key? key}) : super(key: key);

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
  );

  /// 相机错误（权限被拒 / 不可用），用于显示对应说明与重试按钮
  MobileScannerException? _camError;

  /// 是否正在相册识别图片
  bool _picking = false;

  /// 最近一次检测时间：用于防抖，避免同一码在极短时间内反复触发
  DateTime? _lastHit;

  /// 手电筒是否开启（与控制器 torchState 同步）
  bool _torchOn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onController);
  }

  void _onController() {
    if (!mounted) return;
    final torch = _controller.value.torchState == TorchState.on;
    if (torch != _torchOn) setState(() => _torchOn = torch);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // 切到后台 / 弹系统对话框时立刻释放相机，避免占用与耗电
      _pausedByLifecycle = true;
      _pauseCamera();
    } else if (state == AppLifecycleState.resumed) {
      if (_pausedByLifecycle) {
        _pausedByLifecycle = false;
        _resumeCamera();
      }
    }
  }

  bool _pausedByLifecycle = false;

  Future<void> _pauseCamera() async {
    try {
      if (_controller.value.isRunning) await _controller.stop();
    } catch (e) { logIgnored(e); }
  }

  Future<void> _resumeCamera() async {
    // 相机正常时无需干预；只有之前报错（如权限被拒后用户去设置开了权限）
    // 或从后台回来时，重新拉起相机并清掉错误提示
    try {
      if (!_controller.value.isRunning) {
        if (mounted && _camError != null) setState(() => _camError = null);
        await _controller.start();
      }
    } catch (e) { logIgnored(e); }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onController);
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    // 已有结果面板时不再处理新码，避免遮住卡片后仍在后台换结果
    if (widget.app.scanRaw.isNotEmpty) return;
    final now = DateTime.now();
    if (_lastHit != null &&
        now.difference(_lastHit!) < const Duration(milliseconds: 400)) {
      return;
    }
    for (final barcode in capture.barcodes) {
      final raw = normalizeScanRaw(barcode.rawValue ?? '');
      if (raw.isEmpty) continue;
      _lastHit = now;
      final link = classifyScan(raw) == ScanKind.link;
      widget.app.onScanDetect(raw);
      // 网页链接直接进应用内 WebView，相机先暂停，返回后再恢复取景
      if (link) _pauseCamera();
      break;
    }
  }

  /// 关闭扫码结果 / 网页视图并恢复取景
  void _closeScanResult() {
    final wasLink = classifyScan(widget.app.scanRaw) == ScanKind.link;
    widget.app.clearScan();
    if (wasLink) _resumeCamera();
  }

  Future<void> _retryCamera() async {
    // 先清掉旧错误再尝试启动；若仍无权限/仍失败，错误会再次写入并重新显示提示
    final prev = _camError;
    setState(() => _camError = null);
    try {
      await _controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;
      // start 被权限拒绝时是静默 return 的：600ms 后仍没跑起来就恢复错误提示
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

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
    } catch (e) { logIgnored(e); }
  }

  Future<void> _pickFromGallery() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final data = await AppStore.pickImage('gallery');
      if (data == null || data.isEmpty) return;
      final raw = await _decodeQrFromImage(data);
      if (!mounted) return;
      if (raw == null || raw.trim().isEmpty) {
        widget.app.tip('未在图片中识别到二维码', 'warning');
      } else {
        widget.app.onScanDetect(raw);
      }
    } catch (e) {
      if (mounted) widget.app.tip('图片读取失败', 'warning');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  /// 用系统扫码能力从本地图片中识别二维码；无原生实现（桌面/测试）时返回 null。
  Future<String?> _decodeQrFromImage(String dataUrl) async {
    final comma = dataUrl.indexOf(',');
    if (comma < 0) return null;
    try {
      final bytes = base64Decode(dataUrl.substring(comma + 1));
      return await decodeScanImageBytes(bytes);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    final scanRaw = app.scanRaw;
    final hasResult = scanRaw.isNotEmpty;
    final isLink =
        hasResult && classifyScan(scanRaw) == ScanKind.link;
    final history = app.scanHistoryItems;
    // 黑色相机底：状态栏/导航栏图标强制浅色（不受浅色主题影响），
    // 导航栏透明由页面黑底自然延伸到小白条后面
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: kDarkSystemUiStyle,
      child: PopScope(
        // 结果面板打开时，返回键优先收起结果回到取景继续扫码
        canPop: !hasResult,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _closeScanResult();
        },
        child: Material(
          color: Colors.black,
          child: Stack(
            children: [
              Positioned.fill(
                child: MobileScanner(
                  controller: _controller,
                  onDetect: _onDetect,
                  // 遮罩、取景框、扫描线画在相机预览之上（扫描窗口居中，与遮罩开孔一致）
                  overlayBuilder: (context, box) => _ScanMask(
                    rect: scanFrameRect(Size(box.maxWidth, box.maxHeight)),
                    color: accent.hex,
                    scanning: !hasResult && _camError == null,
                  ),
                  errorBuilder: (context, error, child) {
                    // 记录错误用于关闭系统权限弹窗后自动恢复；错误提示交给外层统一渲染
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && _camError?.errorCode != error.errorCode) {
                        setState(() => _camError = error);
                      }
                    });
                    return const ColoredBox(color: Colors.black);
                  },
                  placeholderBuilder: (context, child) =>
                      const ColoredBox(color: Colors.black),
                ),
              ),
              // 相机被用户主动暂停（切后台）或尚未就绪时的兜底黑底，避免闪烁
              if (_camError != null)
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _camError!.errorCode ==
                                      MobileScannerErrorCode.permissionDenied
                                  ? LucideIcons.shieldAlert
                                  : LucideIcons.cameraOff,
                              size: 36,
                              color: Colors.white70,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _camError!.errorCode ==
                                      MobileScannerErrorCode.permissionDenied
                                  ? '未获得相机权限，请在系统设置中开启后重试'
                                  : '无法打开相机，请检查相机权限后重试',
                              textAlign: TextAlign.center,
                              style: ts(13, color: Colors.white70, h: 1.6),
                            ),
                            const SizedBox(height: 16),
                            GestureDetector(
                              key: const ValueKey('scan-retry'),
                              onTap: _retryCamera,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 18, vertical: 10),
                                decoration: BoxDecoration(
                                  color: accent.hex,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text('重试',
                                    style: ts(13,
                                        w: FontWeight.w700, color: Colors.white)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              // 顶部返回
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Row(
                      children: [
                        RoundBtn(
                          key: const ValueKey('scan-back'),
                          icon: LucideIcons.chevronLeft,
                          tooltip: '返回',
                          color: Colors.white,
                          // 扫码页是黑色相机画面：固定用半透明深色圆底，避免浅色主题下白底白图标看不见
                          bg: const Color(0x66000000),
                          onTap: app.goBack,
                        ),
                        const SizedBox(width: 10),
                        Text('扫一扫',
                            style: ts(16, w: FontWeight.w700, color: Colors.white)),
                        const Spacer(),
                        if (!hasResult && _camError == null)
                          RoundBtn(
                            key: const ValueKey('scan-torch'),
                            icon: _torchOn
                                ? LucideIcons.flashlight
                                : LucideIcons.flashlightOff,
                            tooltip: _torchOn ? '关闭手电筒' : '打开手电筒',
                            color: _torchOn ? accent.hex : Colors.white,
                            bg: const Color(0x66000000),
                            onTap: _toggleTorch,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              // 底部提示与相册识别
              if (!hasResult && _camError == null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '将二维码置于框内，即可自动识别',
                            textAlign: TextAlign.center,
                            style: ts(13, color: Colors.white70),
                          ),
                          const SizedBox(height: 14),
                          Semantics(
                            button: true,
                            label: '从相册识别',
                            child: GestureDetector(
                              key: const ValueKey('scan-gallery'),
                              behavior: HitTestBehavior.opaque,
                              onTap: _pickFromGallery,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 18, vertical: 10),
                                decoration: BoxDecoration(
                                  color: const Color(0x66000000),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: Colors.white24),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_picking)
                                      const SizedBox(
                                        width: 15,
                                        height: 15,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2, color: Colors.white),
                                      )
                                    else
                                      const Icon(LucideIcons.image,
                                          size: 16, color: Colors.white),
                                    const SizedBox(width: 7),
                                    Text(_picking ? '识别中…' : '从相册识别',
                                        style: ts(13,
                                            w: FontWeight.w600,
                                            color: Colors.white)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // 最近识别历史：点一条可重新打开结果，长按移除
                          if (history.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            _ScanHistoryRow(
                              app: app,
                              items: history,
                              onPick: (raw) {
                                app.pickScanHistory(raw);
                                if (classifyScan(raw) == ScanKind.link) {
                                  _pauseCamera();
                                }
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              // 扫描到网页：直接应用内 WebView 打开；其他结果展示结果卡片
              if (isLink)
                Positioned.fill(
                  child: _ScanWebOverlay(
                    url: scanRaw,
                    onBack: _closeScanResult,
                  ),
                )
              else if (hasResult)
                ScanResultPanel(app),
            ],
          ),
        ),
      ),
    );
  }
}

/// 扫描到网页后直接显示的应用内 WebView 全屏页（顶部返回 + 地址，底部网页内容）。
class _ScanWebOverlay extends StatelessWidget {
  final String url;
  final VoidCallback onBack;
  const _ScanWebOverlay({Key? key, required this.url, required this.onBack})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(url.trim());
    final title = (uri != null && uri.host.isNotEmpty) ? uri.host : '网页';
    return Material(
      key: const ValueKey('scan-webview'),
      color: C.bg,
      child: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              color: C.bg,
              child: Row(
                children: [
                  RoundBtn(
                    key: const ValueKey('scan-web-back'),
                    icon: LucideIcons.chevronLeft,
                    tooltip: '返回',
                    onTap: onBack,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(15, w: FontWeight.w700, color: C.strong),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            key: const ValueKey('scan-webview-body'),
            child: ColoredBox(
              color: Colors.white,
              child: buildUrlView(url.trim()),
            ),
          ),
        ],
      ),
    );
  }
}

/// 扫码页底部「最近识别」横向列表：点一条重新打开结果，长按删除。
/// 内容可能很长，行内只显示单行摘要。
class _ScanHistoryRow extends StatelessWidget {
  final AppState app;
  final List<String> items;
  final void Function(String raw)? onPick;
  const _ScanHistoryRow({
    required this.app,
    required this.items,
    this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        itemCount: items.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          if (i == 0) {
            return Center(
              child: Text(
                items.length > 3 ? '最近 ${items.length} 条识别' : '最近识别',
                style: ts(11, color: Colors.white54),
              ),
            );
          }
          final raw = items[i - 1];
          final oneLine = raw.replaceAll(RegExp(r'\s+'), ' ');
          return Center(
            child: GestureDetector(
              key: ValueKey('scan-history-$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (onPick != null) {
                  onPick!(raw);
                } else {
                  app.pickScanHistory(raw);
                }
              },
              onLongPress: () => app.removeScanHistory(raw),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 180),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0x66000000),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white24),
                ),
                child: Text(
                  oneLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ts(11.5, color: Colors.white),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 半透明遮罩 + 中间取景框 + 四角高亮 + 扫描线
class _ScanMask extends StatefulWidget {
  final Rect rect;
  final Color color;
  final bool scanning;
  const _ScanMask({
    required this.rect,
    required this.color,
    this.scanning = true,
  });

  @override
  State<_ScanMask> createState() => _ScanMaskState();
}

class _ScanMaskState extends State<_ScanMask>
    with SingleTickerProviderStateMixin {
  late final AnimationController _line = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void initState() {
    super.initState();
    if (widget.scanning) _line.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _ScanMask old) {
    super.didUpdateWidget(old);
    if (widget.scanning && !_line.isAnimating) {
      _line.repeat(reverse: true);
    } else if (!widget.scanning && _line.isAnimating) {
      _line.stop();
    }
  }

  @override
  void dispose() {
    _line.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rect = widget.rect;
    final w = MediaQuery.sizeOf(context).width;
    final h = MediaQuery.sizeOf(context).height;
    return IgnorePointer(
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: _HolePainter(rect: rect)),
          ),
          // 扫描线：在取景框内上下往复，提示正在取景
          if (widget.scanning)
            Positioned(
              left: rect.left + 10,
              width: rect.width - 20,
              top: rect.top,
              height: rect.height,
              child: AnimatedBuilder(
                animation: _line,
                builder: (context, _) {
                  final t = Curves.easeInOut.transform(_line.value);
                  return Align(
                    alignment: Alignment(0, t * 2 - 1),
                    child: Container(
                      height: 2,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            widget.color.withOpacity(0),
                            widget.color,
                            widget.color.withOpacity(0),
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: widget.color.withOpacity(0.55),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          Positioned(
            left: rect.left,
            top: rect.top,
            child: _Corner(widget.color, top: true, left: true),
          ),
          Positioned(
            right: w - rect.right,
            top: rect.top,
            child: _Corner(widget.color, top: true, left: false),
          ),
          Positioned(
            left: rect.left,
            bottom: h - rect.bottom,
            child: _Corner(widget.color, top: false, left: true),
          ),
          Positioned(
            right: w - rect.right,
            bottom: h - rect.bottom,
            child: _Corner(widget.color, top: false, left: false),
          ),
        ],
      ),
    );
  }
}

class _Corner extends StatelessWidget {
  final Color color;

  /// 位于取景框上边（true）/ 下边（false）
  final bool top;

  /// 位于取景框左边（true）/ 右边（false）
  final bool left;

  const _Corner(this.color, {required this.top, required this.left});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: CustomPaint(painter: _CornerPainter(color, top: top, left: left)),
    );
  }
}

class _HolePainter extends CustomPainter {
  final Rect rect;
  _HolePainter({required this.rect});
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black.withOpacity(0.45);
    canvas.drawPath(
      Path()
        ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
        ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(12)))
        ..fillType = PathFillType.evenOdd,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _HolePainter old) => old.rect != rect;
}

class _CornerPainter extends CustomPainter {
  final Color color;

  /// 是否位于取景框上边（true）/ 下边（false）
  final bool top;

  /// 是否位于取景框左边（true）/ 右边（false）
  final bool left;

  _CornerPainter(this.color, {required this.top, required this.left});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final pts = scanCornerSegments(top: top, left: left, size: size);
    canvas.drawLine(pts[0], pts[1], p);
    canvas.drawLine(pts[0], pts[2], p);
  }

  @override
  bool shouldRepaint(covariant _CornerPainter old) =>
      old.color != color || old.top != top || old.left != left;
}
