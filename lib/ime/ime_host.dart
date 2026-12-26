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

class _ImeHostState extends State<ImeHost> with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  bool _mountedKeyboard = false;
  Offset? _floatPos;
  double _startFactor = 0;
  double _targetFactor = 0;

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      value: 1,
    );
    final ime = app.ime;
    ime.enabled = app.settings.imeEnabled;
    ime.layout = app.settings.imeLayout;
    ime.attach();
    if (ime.visible) {
      _mountedKeyboard = true;
      _startFactor = 1;
      _targetFactor = 1;
    } else {
      _startFactor = 0;
      _targetFactor = 0;
      _anim.value = 0;
    }
    ime.addListener(_onImeChanged);
  }

  double _factor() {
    final t = Curves.easeOutCubic.transform(_anim.value);
    return (_startFactor + (_targetFactor - _startFactor) * t)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  void _onImeChanged() {
    final visible = app.ime.visible;
    final target = visible ? 1.0 : 0.0;
    if (visible) _mountedKeyboard = true;
    if (target != _targetFactor) {
      _startFactor = _factor();
      _targetFactor = target;
      final ms = (200 * (target - _startFactor).abs())
          .round()
          .clamp(60, 200)
          .toInt();
      _anim.duration = Duration(milliseconds: ms);
      // 与底部 Tab 栏同样从 0 正向跑 easeOutCubic（剩余时长按距离比例折算），
      // 即使展开途中立刻收起，键盘高度与底栏收起比例也同相线性过渡，不跳变不过冲。
      _anim.forward(from: 0).whenComplete(() {
        if (!mounted || _targetFactor != 0 || app.ime.visible) return;
        setState(() => _mountedKeyboard = false);
      });
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    app.ime.removeListener(_onImeChanged);
    app.ime.detach();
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
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final tablet = size.shortestSide >= kTabletMinShortestSide;
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final factor = _factor();
        final show = _mountedKeyboard && factor > 0;
        final keyboard = TextFieldTapRegion(
          child: ExcludeFocus(
            child: ImeKeyboard(
              app: app,
              floating: tablet,
              onDrag: tablet
                  ? (delta) => _dragBy(
                      delta,
                      size,
                      math.min(_kFloatWinMaxW, size.width - 48),
                      pad,
                    )
                  : null,
            ),
          ),
        );
        if (!tablet) {
          return Column(
            children: [
              Expanded(child: widget.child),
              if (show)
                ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: factor,
                    child: Opacity(opacity: factor, child: keyboard),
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
                child: Opacity(
                  opacity: factor,
                  child: FractionalTranslation(
                    translation: Offset(0, 0.08 * (1 - factor)),
                    child: keyboard,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
