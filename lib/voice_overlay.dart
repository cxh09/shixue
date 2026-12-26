import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'responsive.dart';
import 'state.dart';
import 'theme.dart';

/// 语音转文字按钮：点击弹出独立全屏遮罩，在遮罩内按住说话。
/// 手势只发生在遮罩层，不与底层对话区的侧边栏滑动冲突。
class HoldToTalk extends StatelessWidget {
  final AppState app;
  final String target;
  final double width;
  final double height;
  final double iconSize;

  const HoldToTalk(
    this.app,
    this.target, {
    Key? key,
    this.width = 36,
    this.height = 40,
    this.iconSize = 22,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final listening = app.voice.active && app.voice.target == target;
    return Semantics(
      button: true,
      label: listening ? '语音输入中' : '语音转文字',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => app.openVoice(target),
        child: SizedBox(
          width: width,
          height: height,
          child: Icon(
            LucideIcons.audioLines,
            size: iconSize,
            color: listening ? app.accent.hex : C.body,
          ),
        ),
      ),
    );
  }
}

/// 语音转文字全屏浮层（半透明遮罩 + 中央光点 + 底部「取消 / 完成」双选项）。
/// 盖在所有页面之上，按下麦克风时出现，松手完成或取消后淡出。
class VoiceOverlay extends StatefulWidget {
  final AppState app;
  const VoiceOverlay(this.app, {Key? key}) : super(key: key);

  @override
  State<VoiceOverlay> createState() => _VoiceOverlayState();
}

class _VoiceOverlayState extends State<VoiceOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  String _sig = '';

  String _sigOf(AppState app) {
    final v = app.voice;
    return '${v.active}|${v.holding}|${v.choice}|${v.phase}|'
        '${app.accent.hex.value}|${C.dark}';
  }

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    );
    _sig = _sigOf(widget.app);
    widget.app.addListener(_onApp);
  }

  void _onApp() {
    if (!mounted) return;
    final next = _sigOf(widget.app);
    if (next == _sig) return;
    _sig = next;
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant VoiceOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.app, widget.app)) {
      oldWidget.app.removeListener(_onApp);
      widget.app.addListener(_onApp);
      _sig = _sigOf(widget.app);
    }
  }

  @override
  void dispose() {
    widget.app.removeListener(_onApp);
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final v = app.voice;
    final active = v.active;
    // 只在浮层显示时驱动呼吸/波纹动画，隐藏时停表省电
    if (active) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else if (_pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }

    final accent = app.accent;
    final holding = v.holding;
    final doneSelected = v.choice == 'done';
    final phase = v.phase;
    final status = !active
        ? ''
        : (phase == 'ready'
              ? '按住说话'
              : (phase == 'recognizing'
                    ? '正在识别…'
                    : (doneSelected ? '松手 完成' : '松手 取消')));
    final mq = MediaQuery.of(context);
    final w = mq.size.width;
    final h = mq.size.height;
    final wide = AppLayout.of(context).isWide;
    final optionW = wide ? 240.0 : w * 0.47;
    final edge = wide ? (w - optionW * 2 - 20) / 2 : -18.0;
    final safeTop = mq.padding.top;
    final safeBottom = mq.padding.bottom;
    final btnBottom = (safeBottom > 0 ? safeBottom : 14.0) + 34;
    const btnHeight = 92.0;
    // 底部两个选项按钮的屏幕区域，松手时按手指落点判定命中哪一个
    final cancelRect = Rect.fromLTWH(
      edge,
      h - btnBottom - btnHeight,
      optionW,
      btnHeight,
    );
    final doneRect = Rect.fromLTWH(
      w - edge - optionW,
      h - btnBottom - btnHeight,
      optionW,
      btnHeight,
    );
    final dotColor = !holding
        ? accent.hex
        : (doneSelected ? const Color(0xFFF4F4F6) : accent.hex);

    return Positioned.fill(
      // 语音遮罩是深色底：展开时状态栏图标切成浅色，收起后恢复主题样式
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: active ? kDarkSystemUiStyle : appSystemUiStyle(),
        child: IgnorePointer(
          ignoring: !active,
          child: ExcludeSemantics(
            excluding: !active,
            child: AnimatedOpacity(
              opacity: active ? 1 : 0,
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              // 用空的手势处理器接管拖动手势，避免遮罩上滑动时被下层抽屉等手势抢走
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                onPanStart: (_) {},
                onPanUpdate: (_) {},
                onPanEnd: (_) {},
                child: ColoredBox(
                  color: const Color(0xDE0B0B0C),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // 底部弧形面板（参考图里托住双选项的大弧面）
                      Positioned(
                        left: -80,
                        right: -80,
                        bottom: wide ? -140 : -190,
                        height: wide ? 240 : 310,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0xFF2A2A30),
                            borderRadius: BorderRadius.vertical(
                              top: Radius.elliptical(w * 0.95, 150),
                            ),
                          ),
                        ),
                      ),
                      // 左侧：取消（默认选中）
                      Positioned(
                        left: edge,
                        bottom: btnBottom,
                        width: optionW,
                        child: _option(
                          '取消',
                          selected: holding && !doneSelected,
                          angle: -0.075,
                        ),
                      ),
                      // 右侧：完成（手指移到按钮上松手即完成）
                      Positioned(
                        right: edge,
                        bottom: btnBottom,
                        width: optionW,
                        child: _option(
                          '完成',
                          selected: holding && doneSelected,
                          angle: 0.075,
                        ),
                      ),
                      // 顶部关闭按钮：点击直接放弃本次语音
                      Positioned(
                        top: safeTop + 6,
                        right: 14,
                        child: Semantics(
                          button: true,
                          label: '关闭语音输入',
                          child: InkWell(
                            key: const ValueKey('voice-close'),
                            onTap: () => app.cancelVoice(),
                            borderRadius: BorderRadius.circular(22),
                            child: Container(
                              width: 44,
                              height: 44,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: const Color(0x33FFFFFF),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                LucideIcons.x,
                                size: 22,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                      // 中央录音区：按住说话、移到「取消/完成」上松手执行。
                      // 手势在此 Listener 内闭环，绝不透传给底层对话区的侧边栏手势。
                      Positioned.fill(
                        child: Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (e) {
                            // 顶部关闭按钮区域不触发收音
                            if (e.position.dy < safeTop + 62) return;
                            if (phase == 'ready') {
                              app.beginVoice(
                                e.position,
                                cancelRect: cancelRect,
                                doneRect: doneRect,
                              );
                            }
                          },
                          onPointerMove: (e) {
                            if (phase == 'recording' || app.voice.holding) {
                              app.moveVoice(e.position);
                            }
                          },
                          onPointerUp: (e) {
                            if (app.voice.holding) app.endVoice(e.position);
                          },
                          onPointerCancel: (_) {
                            if (app.voice.holding) app.cancelVoice();
                          },
                          child: Align(
                            alignment: const Alignment(0, 0.04),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AnimatedScale(
                                  scale: active ? 1 : 0.82,
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOutBack,
                                  child: _buildDot(dotColor, holding),
                                ),
                                const SizedBox(height: 10),
                                if (phase == 'recording')
                                  Text(
                                    '最长 30 秒，届时自动结束',
                                    style: ts(11.5, color: Color(0xB3FFFFFF)),
                                  ),
                                const SizedBox(height: 6),
                                Semantics(
                                  liveRegion: true,
                                  label: status,
                                  child: Text(
                                    status,
                                    style:
                                        ts(
                                          17,
                                          w: FontWeight.w600,
                                          color: const Color(0xF2FFFFFF),
                                        ).copyWith(
                                          shadows: const [
                                            Shadow(
                                              color: Color(0x80000000),
                                              blurRadius: 12,
                                              offset: Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _option(
    String label, {
    required bool selected,
    required double angle,
  }) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Transform.translate(
        offset: Offset(0, selected ? -6 : 0),
        child: Transform.rotate(
          angle: angle,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            height: 92,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? const Color(0xFFEDEDF0)
                  : const Color(0x3DFFFFFF),
              borderRadius: BorderRadius.circular(50),
              boxShadow: selected
                  ? const [
                      BoxShadow(
                        color: Color(0x66000000),
                        blurRadius: 26,
                        offset: Offset(0, 12),
                      ),
                    ]
                  : null,
            ),
            child: Text(
              label,
              style: ts(
                19,
                w: FontWeight.w700,
                color: selected
                    ? const Color(0xFF111113)
                    : const Color(0xD9FFFFFF),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDot(Color color, bool holding) {
    return SizedBox(
      width: 190,
      height: 190,
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (_, __) {
          final t = _pulse.value;
          final t2 = (t + 0.5) % 1.0;
          return Stack(
            alignment: Alignment.center,
            children: [
              if (holding) ...[
                Transform.scale(
                  scale: 0.75 + t * 1.15,
                  child: Opacity(
                    opacity: (1 - t) * 0.42,
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: color, width: 2),
                      ),
                    ),
                  ),
                ),
                Transform.scale(
                  scale: 0.75 + t2 * 1.15,
                  child: Opacity(
                    opacity: (1 - t2) * 0.22,
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: color, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ],
              TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: color),
                duration: const Duration(milliseconds: 140),
                builder: (_, c, __) {
                  final cc = c ?? color;
                  return Container(
                    width: 62,
                    height: 62,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: cc,
                      boxShadow: [
                        BoxShadow(
                          color: cc.withOpacity(0.55),
                          blurRadius: 34,
                          spreadRadius: 6,
                        ),
                      ],
                    ),
                    child: holding
                        ? null
                        : const Icon(
                            LucideIcons.mic,
                            size: 26,
                            color: Color(0xE6111113),
                          ),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
