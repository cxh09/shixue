import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'plot.dart';
import 'theme.dart';
import 'transitions.dart';
import 'widgets.dart';

/// 全屏查看器统一转场：恢复原先的淡入 + 轻微放大弹出动画（0.94→1，easeOutCubic 220ms），
/// 不再使用整屏侧滑位移。

/// 全屏查看函数图像：拖动平移、双指/滚轮缩放、双击放大复原
Future<void> showPlotViewer(
  BuildContext context,
  String kind, {
  required Color accent,
}) {
  return trackModalRoute(
    Navigator.of(context),
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: '查看函数图像',
      barrierColor: const Color(0xF20A0A0C),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, a1, a2) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: kDarkSystemUiStyle,
        child: _PlotViewerPage(kind: kind, accent: accent),
      ),
      transitionBuilder: popupFadeScaleTransition,
    ),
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
  return trackModalRoute(
    Navigator.of(context),
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: '预览图片',
      barrierColor: const Color(0xF20A0A0C),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, a1, a2) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: kDarkSystemUiStyle,
        child: _ImageViewerPage(bytes: bytes, tag: tag),
      ),
      transitionBuilder: popupFadeScaleTransition,
    ),
  );
}

/// 查看器通用骨架：黑底、顶部关闭与信息角标、可缩放拖动的内容、放大后底部「复原」
class _ZoomStage extends StatefulWidget {
  final Widget child;
  final String label;

  const _ZoomStage({Key? key, required this.child, required this.label})
    : super(key: key);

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
                        child: const Icon(
                          LucideIcons.x,
                          size: 21,
                          color: Colors.white,
                        ),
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
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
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
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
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

/// 函数图像全屏查看器：自管视口（世界坐标中心 + 缩放），平移/缩放时实时重绘，
/// 曲线始终按当前可见区域连续绘制，不会因固定范围而中断或露白。
class _PlotViewerPage extends StatefulWidget {
  final String kind;
  final Color accent;
  const _PlotViewerPage({Key? key, required this.kind, required this.accent})
    : super(key: key);

  @override
  State<_PlotViewerPage> createState() => _PlotViewerPageState();
}

class _PlotViewerPageState extends State<_PlotViewerPage> {
  PlotSpec get _spec =>
      PlotSpec.tryParse(widget.kind) ?? PlotSpec.legacy('quad')!;
  // 视口中心（世界坐标）与当前缩放（像素/世界单位）；在首帧布局后初始化
  double? _cx, _cy, _scale;
  Size _size = Size.zero;
  Offset? _lastFocal;
  double? _startScale;
  Offset _doubleTapPos = Offset.zero;

  bool get _ready =>
      _cx != null && _cy != null && _scale != null && _size.width > 0;

  /// 依据画布尺寸与函数范围计算「初始视口」：原范围占约 65%，四周留出延伸空间
  (double, double, double) _initialViewport(Size s) {
    final dx = _spec.xmax - _spec.xmin;
    final dy = _spec.ymax - _spec.ymin;
    final sc = math.min(s.width * 0.65 / dx, s.height * 0.65 / dy);
    return ((_spec.xmin + _spec.xmax) / 2, (_spec.ymin + _spec.ymax) / 2, sc);
  }

  void _reset() {
    if (_size == Size.zero) return;
    final (cx, cy, sc) = _initialViewport(_size);
    setState(() {
      _cx = cx;
      _cy = cy;
      _scale = sc;
    });
  }

  void _onScaleStart(ScaleStartDetails d) {
    _lastFocal = d.focalPoint;
    _startScale = _scale;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (!_ready) return;
    // 缩放：相对手势开始时的比例
    final startScale = _startScale ?? _scale!;
    var newScale = startScale * d.scale;
    if (newScale < startScale / 50) newScale = startScale / 50;
    if (newScale > startScale * 20) newScale = startScale * 20;
    final focal = d.focalPoint;
    final last = _lastFocal ?? focal;
    // 以上一帧焦点对应的世界坐标为锚点，平移与缩放后把它落到当前焦点位置：
    // 手指移动多少像素，图像就跟随移动多少像素，不再按焦点偏移量放大位移。
    final lastFx = last.dx - _size.width / 2;
    final lastFy = _size.height / 2 - last.dy;
    final worldX = _cx! + lastFx / _scale!;
    final worldY = _cy! + lastFy / _scale!;
    final fx = focal.dx - _size.width / 2;
    final fy = _size.height / 2 - focal.dy;
    setState(() {
      _scale = newScale;
      _cx = worldX - fx / newScale;
      _cy = worldY - fy / newScale;
      _lastFocal = focal;
    });
  }

  /// 双击：未放大时以点击位置为中心放大 2.4 倍，已放大则复原
  void _toggleDoubleTap(Offset p) {
    if (!_ready) return;
    final (rcx, rcy, rsc) = _initialViewport(_size);
    final isZoomed =
        _scale! > rsc * 1.15 ||
        (_cx! - rcx).abs() > 0.01 ||
        (_cy! - rcy).abs() > 0.01;
    if (isZoomed) {
      _reset();
      return;
    }
    final fx = p.dx - _size.width / 2;
    final fy = _size.height / 2 - p.dy;
    final worldX = _cx! + fx / _scale!;
    final worldY = _cy! + fy / _scale!;
    final ns = _scale! * 2.4;
    setState(() {
      _scale = ns;
      _cx = worldX - fx / ns;
      _cy = worldY - fy / ns;
    });
  }

  void _onScroll(PointerScrollEvent e) {
    if (!_ready) return;
    final f = e.localPosition;
    final fx = f.dx - _size.width / 2;
    final fy = _size.height / 2 - f.dy;
    final worldX = _cx! + fx / _scale!;
    final worldY = _cy! + fy / _scale!;
    final factor = e.scrollDelta.dy > 0 ? 0.88 : 1.12;
    var ns = _scale! * factor;
    if (ns < _scale! / 50) ns = _scale! / 50;
    if (ns > _scale! * 20) ns = _scale! * 20;
    setState(() {
      _scale = ns;
      _cx = worldX - fx / ns;
      _cy = worldY - fy / ns;
    });
  }

  bool get _isZoomed {
    if (!_ready) return false;
    final (rcx, rcy, rsc) = _initialViewport(_size);
    return _scale! > rsc * 1.15 ||
        (_cx! - rcx).abs() > 0.01 ||
        (_cy! - rcy).abs() > 0.01;
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF0A0A0C),
      child: Stack(
        children: [
          Positioned.fill(
            child: SafeArea(
              minimum: const EdgeInsets.only(top: 48, bottom: 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = Size(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  );
                  // 首帧或尺寸变化时初始化视口
                  if (size.width > 0 && size != _size) {
                    _size = size;
                    if (_cx == null || _scale == null) {
                      final (cx, cy, sc) = _initialViewport(size);
                      _cx = cx;
                      _cy = cy;
                      _scale = sc;
                    }
                  }
                  final xmin = _cx! - (size.width / 2) / _scale!;
                  final xmax = _cx! + (size.width / 2) / _scale!;
                  final ymin = _cy! - (size.height / 2) / _scale!;
                  final ymax = _cy! + (size.height / 2) / _scale!;
                  return Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerSignal: (e) {
                      if (e is PointerScrollEvent) _onScroll(e);
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: _onScaleStart,
                      onScaleUpdate: _onScaleUpdate,
                      onDoubleTapDown: (d) => _doubleTapPos = d.localPosition,
                      onDoubleTap: () => _toggleDoubleTap(_doubleTapPos),
                      child: PlotView(
                        widget.kind,
                        accentColor: widget.accent,
                        fullscreen: true,
                        viewXmin: xmin,
                        viewXmax: xmax,
                        viewYmin: ymin,
                        viewYmax: ymax,
                      ),
                    ),
                  );
                },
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
                        child: const Icon(
                          LucideIcons.x,
                          size: 21,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 300),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x991C1C20),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: PlotFormula(
                                _spec,
                                key: const ValueKey('plot-formula-full'),
                                fontSize: 11.5,
                              ),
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
          if (_isZoomed)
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
                      onTap: _reset,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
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

class _ImageViewerPage extends StatelessWidget {
  final Uint8List bytes;
  final String tag;
  const _ImageViewerPage({Key? key, required this.bytes, required this.tag})
    : super(key: key);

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
