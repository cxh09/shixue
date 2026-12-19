import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'widgets.dart';

Widget _fadeScaleTransition(
  BuildContext ctx,
  Animation<double> a1,
  Animation<double> a2,
  Widget child,
) {
  final t = CurvedAnimation(parent: a1, curve: Curves.easeOutCubic);
  return FadeTransition(
    opacity: t,
    child: ScaleTransition(
      scale: Tween<double>(begin: 0.94, end: 1).animate(t),
      child: child,
    ),
  );
}

/// 全屏查看函数图像：拖动平移、双指/滚轮缩放、双击放大复原
Future<void> showPlotViewer(BuildContext context, String kind, {required Color accent}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierLabel: '查看函数图像',
    barrierColor: const Color(0xF20A0A0C),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, a1, a2) => _PlotViewerPage(kind: kind, accent: accent),
    transitionBuilder: _fadeScaleTransition,
  );
}

/// 全屏预览图片：点击聊天 / 上传的图片后弹出，支持双击、双指/滚轮缩放与拖动平移
Future<void> showImageViewer(
  BuildContext context,
  String dataUrl, {
  String tag = '图片预览',
}) {
  final bytes = decodeDataUrl(dataUrl);
  if (bytes == null) return Future.value();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierLabel: '预览图片',
    barrierColor: const Color(0xF20A0A0C),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, a1, a2) => _ImageViewerPage(bytes: bytes, tag: tag),
    transitionBuilder: _fadeScaleTransition,
  );
}

/// 查看器通用骨架：黑底、顶部关闭与信息角标、可缩放拖动的内容、放大后底部「复原」
class _ZoomStage extends StatefulWidget {
  final Widget child;
  final String label;

  const _ZoomStage({Key? key, required this.child, required this.label}) : super(key: key);

  @override
  State<_ZoomStage> createState() => _ZoomStageState();
}

class _ZoomStageState extends State<_ZoomStage> {
  final TransformationController _ctrl = TransformationController();
  Offset _tapPos = Offset.zero;
  bool _zoomed = false;
  DateTime? _lastTapAt;
  Offset? _lastTapPos;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onTransform);
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onTransform);
    _ctrl.dispose();
    super.dispose();
  }

  void _onTransform() {
    final z = _ctrl.value.getMaxScaleOnAxis() > 1.02;
    if (z != _zoomed && mounted) setState(() => _zoomed = z);
  }

  /// 用原始指针事件识别双击（不与 InteractiveViewer 的缩放/拖动竞争手势）
  void _onPointerDown(PointerDownEvent e) {
    final now = DateTime.now();
    final last = _lastTapAt, lp = _lastTapPos;
    if (last != null &&
        lp != null &&
        now.difference(last) <= const Duration(milliseconds: 320) &&
        (e.localPosition - lp).distance <= 28) {
      _lastTapAt = null;
      _tapPos = e.localPosition;
      _toggleDoubleTap();
    } else {
      _lastTapAt = now;
      _lastTapPos = e.localPosition;
    }
  }

  /// 双击：未放大时以点击位置为中心放大 2.5 倍，已放大则复原
  void _toggleDoubleTap() {
    if (_zoomed) {
      _ctrl.value = Matrix4.identity();
      return;
    }
    const s = 2.5;
    final p = _tapPos;
    final m = Matrix4.identity()
      ..translate(p.dx, p.dy)
      ..scale(s)
      ..translate(-p.dx, -p.dy);
    _ctrl.value = m;
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF0A0A0C),
      child: Stack(
        children: [
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _onPointerDown,
              child: InteractiveViewer(
                transformationController: _ctrl,
                minScale: 1.0,
                maxScale: 6.0,
                boundaryMargin: const EdgeInsets.all(160),
                panEnabled: true,
                scaleEnabled: true,
                trackpadScrollCausesScale: true,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ),
          // 顶部：左侧关闭，右上角信息角标
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    button: true,
                    label: '关闭',
                    child: GestureDetector(
                      key: const ValueKey('viewer-close'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.of(context).pop(),
                      child: Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          color: Color(0x991C1C20),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(LucideIcons.x, size: 21, color: Colors.white),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0x991C1C20),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: Colors.white,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_zoomed)
            SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Semantics(
                    button: true,
                    label: '复原大小',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _ctrl.value = Matrix4.identity(),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                        decoration: BoxDecoration(
                          color: const Color(0xCC1C1C20),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0x33FFFFFF)),
                        ),
                        child: const Text(
                          '复原',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PlotViewerPage extends StatelessWidget {
  final String kind;
  final Color accent;
  const _PlotViewerPage({Key? key, required this.kind, required this.accent}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // 全屏查看不再套卡片：坐标轴、网格与曲线铺满查看区域，仅避开顶部操作栏
    return _ZoomStage(
      label: plotInfo(kind),
      child: SafeArea(
        minimum: const EdgeInsets.only(top: 48, bottom: 12),
        child: PlotView(kind, accentColor: accent, fullscreen: true),
      ),
    );
  }
}

class _ImageViewerPage extends StatelessWidget {
  final Uint8List bytes;
  final String tag;
  const _ImageViewerPage({Key? key, required this.bytes, required this.tag}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return _ZoomStage(
      label: tag,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
      ),
    );
  }
}
