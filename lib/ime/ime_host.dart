import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../responsive.dart';
import '../state.dart';
import 'ime_keyboard.dart';

const double _kFloatWinMaxW = 680;
// 浮窗内容固定高度：30(手柄) + 82(候选栏) + 6 + 4*50(键) + 3*8(行距) + 10
const double _kFloatEstH = 332;

/// 内置输入法宿主：
/// - 手机：键盘贴底铺满，内容区随之整体上移（平滑淡入 + 高度展开动画）
/// - 平板：键盘为可拖动浮窗，浮在内容之上
/// 同时用 TextFieldTapRegion 包裹，避免点按键盘时触发输入框的 onTapOutside 失焦。
class ImeHost extends StatefulWidget {
  final Widget child;
  final AppState app;

  const ImeHost({super.key, required this.child, required this.app});

  @override
  State<ImeHost> createState() => _ImeHostState();
}

class _ImeHostState extends State<ImeHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late final CurvedAnimation _curve;
  late final Animation<Offset> _slide;
  bool _mountedKeyboard = false;
  Offset? _floatPos;

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _curve = CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.08),
      end: Offset.zero,
    ).animate(_curve);
    final ime = app.ime;
    ime.enabled = app.settings.imeEnabled;
    ime.layout = app.settings.imeLayout;
    ime.attach();
    if (ime.visible) {
      _mountedKeyboard = true;
      _anim.value = 1.0;
    }
    ime.addListener(_onImeChanged);
  }

  void _onImeChanged() {
    final visible = app.ime.visible;
    if (visible) {
      if (!_mountedKeyboard) _mountedKeyboard = true;
      _anim.forward();
      if (mounted) setState(() {});
    } else if (_mountedKeyboard) {
      _anim.reverse().whenComplete(() {
        if (!mounted) return;
        if (!app.ime.visible) setState(() => _mountedKeyboard = false);
      });
      if (mounted) setState(() {});
    } else if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    app.ime.removeListener(_onImeChanged);
    app.ime.detach();
    _curve.dispose();
    _anim.dispose();
    super.dispose();
  }

  Offset _currentFloatPos(Size size, double winW, EdgeInsets pad) {
    const minX = 8.0;
    final maxX = math.max(minX, size.width - winW - 8);
    final minY = pad.top + 8;
    final maxY = math.max(minY, size.height - _kFloatEstH - pad.bottom - 8);
    final base = _floatPos ?? Offset((size.width - winW) / 2, maxY);
    return Offset(
      base.dx.clamp(minX, maxX).toDouble(),
      base.dy.clamp(minY, maxY).toDouble(),
    );
  }

  void _dragBy(Offset delta, Size size, double winW, EdgeInsets pad) {
    final cur = _currentFloatPos(size, winW, pad);
    setState(() => _floatPos = cur + delta);
  }

  @override
  Widget build(BuildContext context) {
    final ime = app.ime;
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final tablet = size.shortestSide >= kTabletMinShortestSide;
    final show = _mountedKeyboard && (ime.visible || _anim.value > 0);

    if (!tablet) {
      return Column(
        children: [
          Expanded(child: widget.child),
          if (show)
            SizeTransition(
              sizeFactor: _curve,
              alignment: Alignment.topCenter,
              child: FadeTransition(
                opacity: _curve,
                child: TextFieldTapRegion(
                  child: ExcludeFocus(child: ImeKeyboard(app: app)),
                ),
              ),
            ),
        ],
      );
    }

    final winW = math.min(_kFloatWinMaxW, size.width - 48);
    final pos = _currentFloatPos(size, winW, pad);
    return Stack(
      children: [
        widget.child,
        if (show)
          Positioned(
            left: pos.dx,
            top: pos.dy,
            width: winW,
            child: FadeTransition(
              opacity: _curve,
              child: SlideTransition(
                position: _slide,
                child: TextFieldTapRegion(
                  child: ExcludeFocus(
                    child: ImeKeyboard(
                      app: app,
                      floating: true,
                      onDrag: (delta) => _dragBy(delta, size, winW, pad),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
