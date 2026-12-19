import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'state.dart';
import 'theme.dart';
import 'widgets.dart';

/// 把扫描原始内容归一化为可展示文本（去首尾空白）
String normalizeScanRaw(String raw) => raw.trim();

/// 是否为可用浏览器打开的网址
bool isScanLink(String raw) {
  final u = Uri.tryParse(raw.trim());
  if (u == null) return false;
  final s = u.scheme.toLowerCase();
  return (s == 'http' || s == 'https') && u.host.isNotEmpty;
}

/// 扫码结果展示卡片：显示内容并提供复制、打开链接、带去答疑、重新扫描。
/// 独立成组件，便于在无相机的测试环境中验证交互。
class ScanResultPanel extends StatelessWidget {
  final AppState app;
  const ScanResultPanel(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = app.accent;
    final raw = app.scanRaw;
    final link = isScanLink(raw);
    return Positioned.fill(
      child: Container(
        color: Colors.black.withOpacity(0.72),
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
                child: Container(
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
                    const Spacer(),
                    GestureDetector(
                      key: const ValueKey('scan-close'),
                      behavior: HitTestBehavior.opaque,
                      onTap: app.clearScan,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(LucideIcons.x, size: 18, color: C.text3),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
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
                    maxLines: 6,
                  ),
                ),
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
                    if (link)
                      Expanded(
                        child: _ScanBtn(
                          key: const ValueKey('scan-open-link'),
                          icon: LucideIcons.externalLink,
                          label: '打开链接',
                          onTap: app.scanOpenLink,
                        ),
                      ),
                    Expanded(
                      child: _ScanBtn(
                        key: const ValueKey('scan-to-ask'),
                        icon: LucideIcons.messageCircle,
                        label: '带去答疑',
                        accent: true,
                        onTap: app.scanToAsk,
                      ),
                    ),
                  ],
                ),
              ],
            ),
              ),
            ),
            );
          }),
        ),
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
    final a = AppScope.of(context).accent;
    return GestureDetector(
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
            Text(
              label,
              style: ts(12.5, w: FontWeight.w600, color: accent ? a.hex : C.text2),
            ),
          ],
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

class _ScanPageState extends State<ScanPage> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    for (final barcode in capture.barcodes) {
      final raw = normalizeScanRaw(barcode.rawValue ?? '');
      if (raw.isEmpty) continue;
      widget.app.onScanDetect(raw);
      break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.app.accent;
    return Material(
      color: Colors.black,
      child: Stack(
        children: [
          Positioned.fill(
            child: MobileScanner(
              controller: _controller,
              onDetect: _onDetect,
              errorBuilder: (context, error, child) => Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.cameraOff, size: 36, color: Colors.white70),
                      const SizedBox(height: 12),
                      Text(
                        '无法打开相机，请检查相机权限后重试',
                        textAlign: TextAlign.center,
                        style: ts(13, color: Colors.white70, h: 1.6),
                      ),
                      const SizedBox(height: 16),
                      GestureDetector(
                        onTap: () => _controller.start(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                          decoration: BoxDecoration(
                            color: accent.hex,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text('重新尝试', style: ts(13, w: FontWeight.w700, color: Colors.white)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // 取景框遮罩
          Positioned.fill(child: _ScanMask(color: accent.hex)),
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
                      icon: LucideIcons.chevronLeft,
                      tooltip: '返回',
                      color: Colors.white,
                      // 扫码页是黑色相机画面：固定用半透明深色圆底，避免浅色主题下白底白图标看不见
                      bg: const Color(0x66000000),
                      onTap: widget.app.goBack,
                    ),
                    const SizedBox(width: 10),
                    Text('扫一扫', style: ts(16, w: FontWeight.w700, color: Colors.white)),
                  ],
                ),
              ),
            ),
          ),
          // 底部提示
          if (widget.app.scanRaw.isEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 28),
                  child: Text(
                    '将二维码放入框内，即可自动识别',
                    textAlign: TextAlign.center,
                    style: ts(13, color: Colors.white70),
                  ),
                ),
              ),
            ),
          // 结果弹层
          if (widget.app.scanRaw.isNotEmpty) ScanResultPanel(widget.app),
        ],
      ),
    );
  }
}

/// 半透明遮罩 + 中间取景框 + 四角高亮
class _ScanMask extends StatelessWidget {
  final Color color;
  const _ScanMask({required this.color});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final h = box.maxHeight;
        final side = math.min(w * 0.66, h * 0.62);
        final rect = Rect.fromCenter(
          center: Offset(w / 2, h / 2),
          width: side,
          height: side,
        );
        return CustomPaint(
          painter: _HolePainter(rect: rect),
          child: Stack(
            children: [
              Positioned(
                left: rect.left,
                top: rect.top,
                child: _Corner(color, tl: true, tr: true),
              ),
              Positioned(
                right: w - rect.right,
                top: rect.top,
                child: _Corner(color, tl: true, tr: false),
              ),
              Positioned(
                left: rect.left,
                bottom: h - rect.bottom,
                child: _Corner(color, tl: false, tr: true),
              ),
              Positioned(
                right: w - rect.right,
                bottom: h - rect.bottom,
                child: _Corner(color, tl: false, tr: false),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Corner extends StatelessWidget {
  final Color color;
  final bool tl;
  final bool tr;
  const _Corner(this.color, {required this.tl, required this.tr});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: CustomPaint(painter: _CornerPainter(color, tl: tl, tr: tr)),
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
  final bool tl;
  final bool tr;
  _CornerPainter(this.color, {required this.tl, required this.tr});
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    const len = 22.0;
    canvas.drawLine(Offset(2, 2), Offset(len, 2), p);
    canvas.drawLine(Offset(2, 2), Offset(2, len), p);
  }
  @override
  bool shouldRepaint(covariant _CornerPainter old) =>
      old.color != color || old.tl != tl || old.tr != tr;
}
