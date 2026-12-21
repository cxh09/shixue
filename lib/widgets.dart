import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'responsive.dart';
import 'state.dart';
import 'theme.dart';

/* 全局状态注入：依赖它的组件会在 state.notifyListeners 时重建 */
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({Key? key, required AppState app, required Widget child})
      : super(key: key, notifier: app, child: child);

  static AppState of(BuildContext context) {
    final w = context.dependOnInheritedWidgetOfExactType<AppScope>();
    return w!.notifier!;
  }
}

Uint8List? decodeDataUrl(String dataUrl) {
  try {
    final i = dataUrl.indexOf(',');
    if (i < 0) return null;
    return base64Decode(dataUrl.substring(i + 1));
  } catch (_) {
    return null;
  }
}

class RoundBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final Color? color;
  final Color? bg;
  final String? tooltip;
  final String? semanticLabel;

  const RoundBtn({
    Key? key,
    required this.icon,
    this.onTap,
    this.size = 40,
    this.iconSize = 20,
    this.color,
    this.bg,
    this.tooltip,
    this.semanticLabel,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: bg ?? C.round,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        splashFactory: InkRipple.splashFactory,
        splashColor: C.ripple,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, size: iconSize, color: color ?? C.text),
        ),
      ),
    );
    final labeled = Semantics(
      button: true,
      label: semanticLabel ?? tooltip ?? '操作',
      child: btn,
    );
    if (tooltip == null) return labeled;
    return Tooltip(message: tooltip!, child: labeled);
  }
}

/// 未配置 API 时的常驻引导条：说明当前为本地示例结果，并可一键进入模型接入
class SetupBanner extends StatelessWidget {
  final AppState app;
  const SetupBanner(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = app.accent;
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
      decoration: BoxDecoration(
        color: accent.a(C.dark ? 0.10 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.a(0.35)),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.keyRound, size: 18, color: accent.hex),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('尚未接入 AI 模型', style: ts(13.5, w: FontWeight.w700, color: C.strong)),
                const SizedBox(height: 2),
                Text('当前展示的是本地示例内容，接入后可使用 AI 批改、讲题与答疑。',
                    style: ts(11.5, color: C.text2, h: 1.55)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            button: true,
            label: '去接入 AI 模型',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: app.openSettings,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(color: accent.hex, borderRadius: BorderRadius.circular(10)),
                child: Text('去接入', style: ts(12, w: FontWeight.w700, color: accent.ink)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class TextBtn extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;
  final bool disabled;

  const TextBtn(this.text, {Key? key, this.onTap, this.disabled = false}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: disabled ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Text(text, style: ts(13.5, w: FontWeight.w600, color: disabled ? C.text3 : accent.hex)),
      ),
    );
  }
}

/* 通用头部：左侧按钮 + 居中标题/副标题 + 右侧按钮 */
class MHead extends StatelessWidget {
  final Widget? left;
  final String title;
  final Widget? right;

  /// 传入后标题区域可点击（替代顶部「更多」入口）；不传时标题仅展示、不拦截手势。
  final VoidCallback? onTitleTap;

  const MHead(
      {Key? key, this.left, required this.title, this.right, this.onTitleTap})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final label = FractionallySizedBox(
      widthFactor: 0.56,
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: ts(18, w: FontWeight.w700, color: C.strong, h: 1.2, ls: 0.2),
      ),
    );
    return SizedBox(
      height: 56,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                if (left != null) left!,
                const Spacer(),
                if (right != null) right!,
              ],
            ),
          ),
          if (onTitleTap != null)
            Semantics(
              button: true,
              label: title,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTitleTap,
                child: label,
              ),
            )
          else
            IgnorePointer(child: label),
        ],
      ),
    );
  }
}

class SimpleHead extends StatelessWidget {
  final String title;
  const SimpleHead(this.title, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: Center(child: Text(title, style: ts(18, w: FontWeight.w700, color: C.strong))),
    );
  }
}

/// 通用 Android 风格波纹点击容器。
/// 背景、描边、圆角都画在 Material 上，避免子级不透明 Container 遮住波纹。
class RippleTap extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius borderRadius;
  final Color? color;
  final BorderSide? side;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Color? splashColor;

  const RippleTap({
    Key? key,
    required this.child,
    this.onTap,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.color,
    this.side,
    this.padding,
    this.margin,
    this.splashColor,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final content = padding == null ? child : Padding(padding: padding!, child: child);
    final material = Material(
      color: color ?? Colors.transparent,
      type: color == null ? MaterialType.transparency : MaterialType.canvas,
      shape: RoundedRectangleBorder(borderRadius: borderRadius, side: side ?? BorderSide.none),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? content
          : InkWell(
              onTap: onTap,
              borderRadius: borderRadius,
              splashFactory: InkRipple.splashFactory,
              splashColor: splashColor ?? C.ripple,
              highlightColor: Colors.transparent,
              hoverColor: Colors.transparent,
              child: content,
            ),
    );
    return margin == null ? material : Container(margin: margin, child: material);
  }
}

class CardBox extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double radius;
  final Gradient? gradient;
  final Color? color;
  final VoidCallback? onTap;
  final bool ripple;

  const CardBox({
    Key? key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin = const EdgeInsets.only(bottom: 12),
    this.radius = 18,
    this.gradient,
    this.color,
    this.onTap,
    this.ripple = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final radiusGeometry = BorderRadius.circular(radius);
    if (onTap != null && ripple && gradient == null) {
      return Container(
        margin: margin,
        child: Material(
          color: color ?? C.card,
          shape: RoundedRectangleBorder(
            borderRadius: radiusGeometry,
            side: BorderSide(color: C.lineSoft),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            splashFactory: InkRipple.splashFactory,
            splashColor: C.ripple,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            borderRadius: radiusGeometry,
            child: Padding(
              padding: padding,
              child: IgnorePointer(child: child),
            ),
          ),
        ),
      );
    }
    final box = Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: gradient == null ? (color ?? C.card) : null,
        gradient: gradient,
        borderRadius: radiusGeometry,
        border: Border.all(color: C.lineSoft),
      ),
      child: child,
    );
    if (onTap == null) return box;
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: box);
  }
}

class BadgeTag extends StatelessWidget {
  final String text;
  final String tone; // green | amber
  const BadgeTag(this.text, {Key? key, this.tone = 'green'}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    final green = tone == 'green';
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: green ? accent.a(0.13) : const Color(0x24F5A623),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: ts(11, w: FontWeight.w600, color: green ? accent.soft : C.amberSoft, ls: 0.2),
      ),
    );
  }
}

/* 主按钮（绿色胶囊） */
class CtaBtn extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;
  final bool ghost;
  final bool busy;

  const CtaBtn(this.text, {Key? key, this.onTap, this.ghost = false, this.busy = false}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    final child = Container(
      height: ghost ? 40 : 50,
      alignment: Alignment.center,
      child: busy
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation<Color>(accent.ink)),
            )
          : Text(
              text,
              style: ts(ghost ? 13 : 16, w: FontWeight.w700, color: ghost ? C.body : accent.ink),
            ),
    );
    return RippleTap(
      onTap: busy ? null : onTap,
      borderRadius: BorderRadius.circular(ghost ? 20 : 26),
      color: ghost ? null : accent.hex,
      side: ghost ? BorderSide(color: C.hairline) : null,
      splashColor: ghost ? C.ripple : accent.ink.withValues(alpha: 0.24),
      child: child,
    );
  }
}

/* 分段文字切换（单题答疑 / 整卷批改 等） */
class SwitchText extends StatelessWidget {
  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;
  final double fontSize;
  final double gap;
  final List<String>? values;

  const SwitchText({
    Key? key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.fontSize = 17,
    this.gap = 24,
    this.values,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List<Widget>.generate(options.length, (i) {
        final v = values != null ? values![i] : options[i];
        final on = v == value;
        return Padding(
          padding: EdgeInsets.only(right: i == options.length - 1 ? 0 : gap),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(v),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
              child: Text(
                options[i],
                style: ts(fontSize, w: on ? FontWeight.w700 : FontWeight.w600, color: on ? C.strong : C.text3),
              ),
            ),
          ),
        );
      }),
    );
  }
}

/* ------------------------------------------------------------------
 * 分段按钮条（Button Strip）：一排等宽按钮，选中项高亮。
 * 供底部选择面板使用；点击某个选项后由外部决定何时关闭/生效。
 * ------------------------------------------------------------------ */
class ButtonStrip extends StatelessWidget {
  /// 切换动画时长：高亮块滑动 + 面板延迟关闭都用它，保证动画看得见。
  static const Duration kAnim = Duration(milliseconds: 240);
  final bool ripple;

  /// 每个选项：显示文案 + 取值
  final List<MapEntry<String, String>> options;
  final String value;
  final ValueChanged<String> onChanged;
  final IconData? Function(String)? iconOf;

  const ButtonStrip({
    Key? key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.iconOf,
    this.ripple = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = Accent.byKey('green');
    return LayoutBuilder(builder: (context, box) {
      if (options.isEmpty) return const SizedBox.shrink();
      const pad = 4.0;
      final itemW = (box.maxWidth - pad * 2) / options.length;
      var idx = options.indexWhere((e) => e.value == value);
      if (idx < 0) idx = 0;
      return Container(
        padding: const EdgeInsets.all(pad),
        decoration: BoxDecoration(
          color: C.fill2,
          borderRadius: BorderRadius.circular(14),
        ),
        child: SizedBox(
          height: 46,
          child: Stack(
            clipBehavior: Clip.antiAlias,
            children: [
              // 整条只有一个高亮块：切换时从旧选项平滑滑到新选项，
              // 而不是每一项各自瞬间变色。
              AnimatedPositioned(
                key: const ValueKey('button-strip-indicator'),
                duration: kAnim,
                curve: Curves.easeOutCubic,
                left: idx * itemW,
                top: 0,
                bottom: 0,
                width: itemW,
                child: Container(
                  decoration: BoxDecoration(
                    color: accent.hex,
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final opt in options)
                    Expanded(child: _item(context, accent, opt.key, opt.value, ripple)),
                ],
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget _item(BuildContext context, Accent accent, String label, String val, bool ripple) {
    final on = val == value;
    final icon = iconOf?.call(val);
    final content = Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        // 三项及以上面板里长文案可能超出分段宽度：整体等比缩小而非溢出
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 17, color: on ? accent.ink : C.text2),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: ts(14,
                    w: on ? FontWeight.w700 : FontWeight.w600,
                    color: on ? accent.ink : C.text2),
              ),
            ],
          ),
        ),
      ),
    );
    final tap = Semantics(
      button: true,
      selected: on,
      label: label,
      child: ripple
          ? RippleTap(
              onTap: () => onChanged(val),
              borderRadius: BorderRadius.circular(11),
              splashColor: on ? accent.ink.withValues(alpha: 0.24) : C.ripple,
              child: content,
            )
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(val),
              child: content,
            ),
    );
    return tap;
  }
}

/// 当前打开的底部面板（Button Sheet）数量。
/// 面板路由挂在 shell 的内层 Navigator 上，系统返回键不会自动派发给它，
/// shell 的 WillPopScope 依据本计数优先关闭最上层面板，避免返回穿透到面板后面的页面。
int openSheetCount = 0;

/// 通用「选择面板」（Button Sheet）：从底部弹起，标题 + 说明 + 一排分段按钮。
/// 左上角「收起」取消返回 null；选择选项后点右上角「确认」返回选中值；
/// 点空白处/返回键关闭返回 null。
/// 用法：final v = await showChoiceSheet(context, title:…, options:…, value:…);
Future<String?> showChoiceSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  Widget Function(String value)? previewOf,
  required List<MapEntry<String, String>> options,
  required String value,
  IconData? Function(String)? iconOf,
}) {
  final wide = AppLayout.of(context).isTablet;
  openSheetCount++;
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: C.sheetBg,
    barrierColor: const Color(0x80000000),
    elevation: 0,
    isScrollControlled: true,
    constraints: wide ? const BoxConstraints(maxWidth: kFormMaxWidth) : null,
    shape: wide
        ? const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)))
        : null,
    clipBehavior: wide ? Clip.antiAlias : null,
    builder: (ctx) => _ChoiceSheet(
      title: title,
      subtitle: subtitle,
      previewOf: previewOf,
      options: options,
      initialValue: value,
      iconOf: iconOf,
    ),
  ).whenComplete(() => openSheetCount--);
}

/// 选择面板的内容。选中状态必须存在 State 里：
/// 若写在 showModalBottomSheet 的 builder 局部变量中，路由重建（如关闭动画开始）时
/// 会被重新赋回初始值，导致高亮块瞬间弹回第一个选项。
class _ChoiceSheet extends StatefulWidget {
  final String title;
  final String? subtitle;
  final Widget Function(String value)? previewOf;
  final List<MapEntry<String, String>> options;
  final String initialValue;
  final IconData? Function(String)? iconOf;

  const _ChoiceSheet({
    Key? key,
    required this.title,
    this.subtitle,
    this.previewOf,
    required this.options,
    required this.initialValue,
    required this.iconOf,
  }) : super(key: key);

  @override
  State<_ChoiceSheet> createState() => _ChoiceSheetState();
}

class _ChoiceSheetState extends State<_ChoiceSheet> {
  late String _current;

  @override
  void initState() {
    super.initState();
    _current = widget.initialValue;
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    final accent = Accent.byKey('green');
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 顶部小横条，提示可下拉关闭
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: C.line2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // 左上角「收起」取消，右上角「确认」提交当前选中项
            Row(
              children: [
                RoundBtn(
                  key: const ValueKey('choice-sheet-close'),
                  icon: LucideIcons.chevronDown,
                  tooltip: '收起',
                  size: 36,
                  iconSize: 20,
                  onTap: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ts(17, w: FontWeight.w700, color: C.strong),
                  ),
                ),
                RoundBtn(
                  key: const ValueKey('choice-sheet-confirm'),
                  icon: LucideIcons.check,
                  tooltip: '确认',
                  size: 36,
                  iconSize: 20,
                  bg: accent.hex,
                  color: accent.ink,
                  onTap: () => Navigator.of(context).pop(_current),
                ),
              ],
            ),
            if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                widget.subtitle!,
                textAlign: TextAlign.center,
                style: ts(12.5, color: C.text3, h: 1.5),
              ),
            ],
            if (widget.previewOf != null) ...[
              const SizedBox(height: 14),
              widget.previewOf!(_current),
            ],
            const SizedBox(height: 18),
            ButtonStrip(
              options: widget.options,
              value: _current,
              iconOf: widget.iconOf,
              ripple: true,
              // 只更新选中态，由右上角「确认」按钮提交并关闭
              onChanged: (v) {
                if (v != _current) setState(() => _current = v);
              },
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}

/// 分段/开关值的一键入口：显示当前选项文字 + 上下切换箭头，
/// 点击后由外部弹出选择面板（showChoiceSheet），不在原地直接切换。
class ChoicePill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final double fontSize;

  const ChoicePill(this.label, {Key? key, required this.onTap, this.fontSize = 16}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: ts(fontSize, w: FontWeight.w700, color: C.strong)),
            const SizedBox(width: 5),
            Icon(LucideIcons.chevronsUpDown, size: 15, color: C.text2),
          ],
        ),
      ),
    );
  }
}

/* 表单输入框（单行） */
class MInput extends StatefulWidget {
  final TextEditingController? controller;
  final String hint;
  final bool password;
  final int maxLength;
  final ValueChanged<String>? onChanged;
  final Widget? suffix;

  const MInput({
    Key? key,
    this.controller,
    this.hint = '',
    this.password = false,
    this.maxLength = 0,
    this.onChanged,
    this.suffix,
  }) : super(key: key);

  @override
  State<MInput> createState() => _MInputState();
}

class _MInputState extends State<MInput> {
  late final TextEditingController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? TextEditingController();
  }

  @override
  void dispose() {
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    final imeOn = app.settings.imeEnabled;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: C.field,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              readOnly: imeOn,
              keyboardType: imeOn ? TextInputType.none : null,
              // 只读接管模式下默认不画光标，需显式开启才有聚焦反馈
              showCursor: imeOn ? true : null,
              // 内置输入法接管时屏蔽选择工具栏：只读框上它只有无意义的「Select all」，
              // 且敲键盘不会让它消失
              contextMenuBuilder:
                  imeOn ? (context, state) => const SizedBox.shrink() : null,
              obscureText: widget.password,
              maxLength: widget.maxLength > 0 ? widget.maxLength : null,
              onChanged: widget.onChanged,
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
              textAlignVertical: TextAlignVertical.center,
              style: ts(14, color: C.text),
              cursorColor: accent.hex,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                hintText: widget.hint,
                hintStyle: ts(14, color: C.text3),
              ),
            ),
          ),
          if (widget.suffix != null) widget.suffix!,
        ],
      ),
    );
  }
}

/* 表单输入框（多行） */
class MTextArea extends StatefulWidget {
  final TextEditingController? controller;
  final String hint;
  final int minLines;
  final int maxLines;
  final ValueChanged<String>? onChanged;

  const MTextArea({
    Key? key,
    this.controller,
    this.hint = '',
    this.minLines = 3,
    this.maxLines = 6,
    this.onChanged,
  }) : super(key: key);

  @override
  State<MTextArea> createState() => _MTextAreaState();
}

class _MTextAreaState extends State<MTextArea> {
  late final TextEditingController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? TextEditingController();
  }

  @override
  void dispose() {
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    final imeOn = app.settings.imeEnabled;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: C.field,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.line),
      ),
      child: TextField(
        controller: _controller,
        readOnly: imeOn,
        keyboardType: imeOn ? TextInputType.none : null,
        showCursor: imeOn ? true : null,
        contextMenuBuilder:
            imeOn ? (context, state) => const SizedBox.shrink() : null,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        onChanged: widget.onChanged,
        onTapOutside: (_) => FocusScope.of(context).unfocus(),
        style: ts(14.5, color: C.text, h: 1.65),
        cursorColor: accent.hex,
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          hintText: widget.hint,
          // 与 style 行高一致，避免占位符与输入文字首行垂直错位。
          hintStyle: ts(14.5, color: C.faint, h: 1.65),
        ),
      ),
    );
  }
}

/* 输入条内无边框输入框 */
class PlainInput extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;

  const PlainInput({
    Key? key,
    required this.controller,
    this.hint = '',
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
  }) : super(key: key);

  @override
  State<PlainInput> createState() => _PlainInputState();
}

class _PlainInputState extends State<PlainInput> {
  late final FocusNode _focus;
  late final bool _ownsFocus;

  @override
  void initState() {
    super.initState();
    _ownsFocus = widget.focusNode == null;
    _focus = widget.focusNode ?? FocusNode();
  }

  @override
  void dispose() {
    if (_ownsFocus) _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    final imeOn = app.settings.imeEnabled;
    return TextField(
      controller: widget.controller,
      focusNode: _focus,
      readOnly: imeOn,
      keyboardType: imeOn ? TextInputType.none : null,
      showCursor: imeOn ? true : null,
      contextMenuBuilder:
          imeOn ? (context, state) => const SizedBox.shrink() : null,
      minLines: 1,
      maxLines: 3,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      onTapOutside: (_) => _focus.unfocus(),
      textInputAction: TextInputAction.send,
      textAlignVertical: TextAlignVertical.center,
      // 与 hintStyle 使用完全相同的行高：任一处带 height 都会让输入文字与占位符
      // 在 textAlignVertical.center 下垂直错位（输入文字偏上）。
      style: ts(15, color: C.text),
      cursorColor: accent.hex,
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        hintText: widget.hint,
        hintStyle: ts(15, color: C.text3),
      ),
    );
  }
}

class FieldLabel extends StatelessWidget {
  final String text;
  final String? badge;
  final bool optional;
  const FieldLabel(this.text, {Key? key, this.badge, this.optional = false}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 7),
      child: Row(
        children: [
          Text(text, style: ts(12.5, w: FontWeight.w600, color: C.soft)),
          if (badge != null) ...[
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: optional ? C.line : accent.a(0.12),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                badge!,
                style: ts(10, w: FontWeight.w600, color: optional ? C.soft : accent.hex),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class HintText extends StatelessWidget {
  final String text;
  const HintText(this.text, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 7, 2, 0),
      child: Text(text, style: ts(11.5, color: C.text3, h: 1.65)),
    );
  }
}

class Divider1 extends StatelessWidget {
  const Divider1({Key? key}) : super(key: key);
  @override
  Widget build(BuildContext context) => Container(height: 1, color: C.line);
}

/* 列表行 */
class ListRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? value;
  final IconData? trailing;
  final VoidCallback? onTap;
  final bool danger;
  final Color? valueColor;
  final IconData? valueIcon;
  final bool boldTitle;
  final Widget? trailingWidget;
  final bool ripple;
  final EdgeInsetsGeometry padding;
  final BorderRadius? rippleRadius;

  const ListRow({
    Key? key,
    required this.icon,
    required this.title,
    this.value,
    this.trailing,
    this.onTap,
    this.danger = false,
    this.valueColor,
    this.valueIcon,
    this.boldTitle = false,
    this.trailingWidget,
    this.ripple = false,
    this.padding = const EdgeInsets.symmetric(vertical: 16),
    this.rippleRadius,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final vc = valueColor ?? (danger ? C.redSoft : C.text4);
    final content = Padding(
      padding: padding,
      child: Row(
        children: [
          Icon(icon, size: 21, color: danger ? C.redSoft : C.body),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ts(15.5, w: boldTitle ? FontWeight.w600 : FontWeight.w500, color: danger ? C.redSoft : C.text),
            ),
          ),
          if (value != null) ...[
            const SizedBox(width: 8),
            // 值区域不参与 flex 分配（不加 Flexible），由左侧标题的 Expanded
            // 独占剩余空间，从而把所有 value 推到最右、紧贴 trailing 图标。
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (valueIcon != null) ...[
                  Icon(valueIcon, size: 18, color: vc),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: ts(13, color: vc),
                  ),
                ),
              ],
            ),
          ],
          if (trailingWidget != null) ...[
            const SizedBox(width: 8),
            trailingWidget!,
          ] else if (trailing != null) ...[
            const SizedBox(width: 4),
            Icon(trailing, size: 18, color: C.text3),
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    if (ripple) {
      return Material(
        type: MaterialType.transparency,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: rippleRadius ?? BorderRadius.circular(12)),
        child: InkWell(
          onTap: onTap,
          splashFactory: InkRipple.splashFactory,
          splashColor: C.ripple,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          child: content,
        ),
      );
    }
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: content);
  }
}

/* 开关（设置列表行使用，跟随主题与强调色） */
class ToggleSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final double width;
  final double height;
  final String? label;

  const ToggleSwitch({
    Key? key,
    required this.value,
    this.onChanged,
    this.width = 46,
    this.height = 27,
    this.label,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    final enabled = onChanged != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      value: value ? '已开启' : '已关闭',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          width: width,
          height: height,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: value ? accent.hex : C.line2,
            borderRadius: BorderRadius.circular(height / 2),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: height - 6,
              height: height - 6,
              decoration: BoxDecoration(
                color: value ? accent.ink : C.card,
                shape: BoxShape.circle,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 3,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/* 单选圆点 */
class RadioDot extends StatelessWidget {
  final bool selected;
  final String label;
  final VoidCallback onTap;
  const RadioDot({Key? key, required this.selected, required this.label, required this.onTap}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: selected ? accent.hex : C.faint, width: 1.5),
            ),
            child: selected
                ? Center(
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: accent.hex),
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 7),
          Text(label, style: ts(13.5, color: selected ? C.strong : C.text2, w: selected ? FontWeight.w600 : FontWeight.w400)),
        ],
      ),
    );
  }
}

/* 分数环 */
class ScoreRing extends StatelessWidget {
  final double score;
  final double fullScore;
  const ScoreRing({Key? key, required this.score, required this.fullScore}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    final ratio = fullScore <= 0 ? 0.0 : (score / fullScore).clamp(0.0, 1.0).toDouble();
    final color = ratio >= 0.8
        ? accent.hex
        : ratio >= 0.6
            ? C.blue
            : ratio >= 0.4
                ? C.amber
                : C.red;
    return SizedBox(
      width: 92,
      height: 92,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(size: const Size(92, 92), painter: _RingPainter(ratio, color)),
          Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(color: C.card, shape: BoxShape.circle),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(fmtScoreShort(score), style: ts(26, w: FontWeight.w700, color: C.strong, h: 1.1)),
                const SizedBox(height: 2),
                Text('/ ${fmtScoreShort(fullScore)}', style: ts(10.5, color: C.text2)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String fmtScoreShort(num v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);

class _RingPainter extends CustomPainter {
  final double ratio;
  final Color color;
  _RingPainter(this.ratio, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    const stroke = 9.0;
    final r = (size.width - stroke) / 2;
    final bg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = C.fill2;
    canvas.drawCircle(c, r, bg);
    if (ratio > 0) {
      final fg = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt
        ..color = color;
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, 2 * math.pi * ratio, false, fg);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.ratio != ratio || old.color != color;
}

/* 提示徽标（标签） */
class ChipTag extends StatelessWidget {
  final String text;
  final bool amber;
  final bool green;
  const ChipTag(this.text, {Key? key, this.amber = false, this.green = false}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    final Color color;
    final Color bg;
    if (green) {
      color = accent.soft;
      bg = accent.a(0.13);
    } else if (amber) {
      color = C.amberSoft;
      bg = const Color(0x1FF5A623);
    } else {
      color = C.soft;
      bg = C.lineSoft;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(7)),
      child: Text(text, style: ts(11, color: color)),
    );
  }
}

/* 数学函数图像（模拟 Python 绘图） */
class PlotSpec {
  final double Function(double) fn;
  final double xmin, xmax, ymin, ymax;
  final List<List<dynamic>> marks;
  const PlotSpec(this.fn, this.xmin, this.xmax, this.ymin, this.ymax, this.marks);
}

final Map<String, PlotSpec> kPlots = {
  'quad': PlotSpec((x) => x * x - 2 * x - 3, -2, 4, -5.2, 5.4, [
    [-1.0, 0.0, '−1'],
    [3.0, 0.0, '3'],
    [1.0, -4.0, ''],
  ]),
  'cubic': PlotSpec((x) => x * x * x - 3 * x * x, -1.2, 3.5, -5.8, 5.8, [
    [0.0, 0.0, 'O'],
    [3.0, 0.0, '3'],
    [2.0, -4.0, ''],
  ]),
};

/// 函数图像信息（右上角角标 / 全屏查看器标题）
String plotInfo(String kind) {
  const caps = {
    'cubic': 'Python 绘图 · y = x³ − 3x²',
    'quad': 'Python 绘图 · y = x² − 2x − 3',
  };
  return caps[kind] ?? '函数图像';
}

class PlotView extends StatelessWidget {
  final String kind;
  /// 未处于 AppScope 下时（如全屏查看器）显式传入强调色
  final Color? accentColor;
  /// 全屏查看模式：不绘制卡片底与圆角，坐标轴和网格延伸铺满整个画布
  final bool fullscreen;
  const PlotView(this.kind, {Key? key, this.accentColor, this.fullscreen = false}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final spec = kPlots[kind];
    if (spec == null) return const SizedBox.shrink();
    final accent = accentColor ?? AppScope.of(context).accent.hex;
    final painter = _PlotPainter(spec, accent, fullscreen: fullscreen);
    if (fullscreen) {
      return SizedBox.expand(child: CustomPaint(painter: painter, size: Size.infinite));
    }
    return AspectRatio(
      aspectRatio: 360 / 264,
      child: CustomPaint(painter: painter, size: Size.infinite),
    );
  }
}

class _PlotPainter extends CustomPainter {
  final PlotSpec spec;
  final Color accent;
  final bool fullscreen;
  final bool dark;
  _PlotPainter(this.spec, this.accent, {this.fullscreen = false}) : dark = C.dark;

  double _x(double x) => 18 + ((x - spec.xmin) / (spec.xmax - spec.xmin)) * (360 - 36);
  double _y(double y) => 264 - 18 - ((y - spec.ymin) / (spec.ymax - spec.ymin)) * (264 - 36);

  void _txt(Canvas canvas, String s, double x, double y, {double size = 10, Color? color, bool bold = false, bool end = false}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontSize: size, color: color ?? C.text4, fontWeight: bold ? FontWeight.w600 : FontWeight.w400)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(end ? x - tp.width : x, y - tp.height * 0.85));
  }

  /// 绘制函数曲线与关键点标记（坐标映射由调用方传入，卡片与全屏共用）
  void _drawGraph(
    Canvas canvas,
    double Function(double) px,
    double Function(double) py,
    double xmin,
    double xmax,
    double ymin,
    double ymax, {
    int steps = 180,
    Color dotFillColor = const Color(0xFF000000),
    Color markLabelColor = const Color(0xFFC9C9D1),
    double dotRadius = 3.4,
    double labelScale = 1,
    double labelSize = 10,
  }) {
    final path = Path();
    var started = false;
    for (var i = 0; i <= steps; i++) {
      final x = xmin + (xmax - xmin) * i / steps;
      final y = spec.fn(x);
      if (y < ymin || y > ymax) {
        started = false;
        continue;
      }
      if (!started) {
        path.moveTo(px(x), py(y));
        started = true;
      } else {
        path.lineTo(px(x), py(y));
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = fullscreen ? 2.8 : 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final dotFill = Paint()..color = dotFillColor;
    final dotStroke = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final m in spec.marks) {
      final mx = px((m[0] as num).toDouble()), my = py((m[1] as num).toDouble());
      canvas.drawCircle(Offset(mx, my), dotRadius, dotFill);
      canvas.drawCircle(Offset(mx, my), dotRadius, dotStroke);
      final label = (m.length > 2 ? m[2] : '').toString();
      if (label.isNotEmpty) {
        final dx = (label == 'O' ? 6.0 : -3.0) * labelScale;
        final dy = (label == 'O' ? 6.0 : -6.0) * labelScale;
        _txt(canvas, label, mx + dx, my + dy, size: labelSize, color: markLabelColor, bold: true);
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (fullscreen) {
      _paintFullscreen(canvas, size);
      return;
    }
    final sx = size.width / 360, sy = size.height / 264;
    canvas.save();
    canvas.scale(sx, sy);
    final bg = RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 360, 264), const Radius.circular(12));
    canvas.drawRRect(bg, Paint()..color = C.field);

    final grid = Paint()
      ..color = C.fill2
      ..strokeWidth = 1;
    for (var gx = spec.xmin.ceil(); gx <= spec.xmax.floor(); gx++) {
      canvas.drawLine(Offset(_x(gx.toDouble()), _y(spec.ymin)), Offset(_x(gx.toDouble()), _y(spec.ymax)), grid);
    }
    for (var gy = spec.ymin.ceil(); gy <= spec.ymax.floor(); gy++) {
      canvas.drawLine(Offset(_x(spec.xmin), _y(gy.toDouble())), Offset(_x(spec.xmax), _y(gy.toDouble())), grid);
    }
    final axis = Paint()
      ..color = C.faint
      ..strokeWidth = 1.4;
    final y0 = _y(0), x0 = _x(0);
    canvas.drawLine(Offset(_x(spec.xmin), y0), Offset(_x(spec.xmax), y0), axis);
    canvas.drawLine(Offset(x0, _y(spec.ymin)), Offset(x0, _y(spec.ymax)), axis);
    _txt(canvas, 'x', _x(spec.xmax) - 4, y0 - 6, end: true);
    _txt(canvas, 'y', x0 + 6, _y(spec.ymax) + 4);

    _drawGraph(
      canvas,
      _x,
      _y,
      spec.xmin,
      spec.xmax,
      spec.ymin,
      spec.ymax,
      dotFillColor: C.field,
      markLabelColor: C.soft,
    );
    canvas.restore();
  }

  /// 全屏查看：深色底上铺满坐标平面，原卡片范围居中并向外延伸出更多网格与坐标轴
  void _paintFullscreen(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final dx = spec.xmax - spec.xmin;
    final dy = spec.ymax - spec.ymin;
    // 保持横纵等比例，原卡片范围约占 65%，其余为卡片之外延伸出的坐标平面
    final scale = math.min(w * 0.65 / dx, h * 0.65 / dy);
    final cx = (spec.xmin + spec.xmax) / 2;
    final cy = (spec.ymin + spec.ymax) / 2;
    final xmin = cx - (w / scale) / 2;
    final xmax = cx + (w / scale) / 2;
    final ymin = cy - (h / scale) / 2;
    final ymax = cy + (h / scale) / 2;
    double mx(double x) => (x - xmin) * scale;
    double my(double y) => h - (y - ymin) * scale;

    final grid = Paint()
      ..color = const Color(0x14FFFFFF)
      ..strokeWidth = 1;
    for (var gx = xmin.ceil(); gx <= xmax.floor(); gx++) {
      canvas.drawLine(Offset(mx(gx.toDouble()), 0), Offset(mx(gx.toDouble()), h), grid);
    }
    for (var gy = ymin.ceil(); gy <= ymax.floor(); gy++) {
      canvas.drawLine(Offset(0, my(gy.toDouble())), Offset(w, my(gy.toDouble())), grid);
    }
    final axis = Paint()
      ..color = const Color(0x66FFFFFF)
      ..strokeWidth = 1.5;
    final y0 = my(0), x0 = mx(0);
    canvas.drawLine(Offset(0, y0), Offset(w, y0), axis);
    canvas.drawLine(Offset(x0, 0), Offset(x0, h), axis);
    _txt(canvas, 'x', w - 16, y0 - 8, size: 13, color: const Color(0xFFB8B8C0), end: true);
    _txt(canvas, 'y', x0 + 8, 14, size: 13, color: const Color(0xFFB8B8C0));

    _drawGraph(
      canvas,
      mx,
      my,
      xmin,
      xmax,
      ymin,
      ymax,
      steps: 320,
      dotFillColor: const Color(0xFF0A0A0C),
      markLabelColor: const Color(0xFFC9C9D1),
      dotRadius: 4.2,
      labelScale: 1.5,
      labelSize: 13,
    );
  }

  @override
  bool shouldRepaint(covariant _PlotPainter old) =>
      old.spec != spec || old.accent != accent || old.dark != dark || old.fullscreen != fullscreen;
}

/* 空状态插画：猫耳机器人 */
class CatBotArt extends StatelessWidget {
  final double size;
  const CatBotArt({Key? key, this.size = 128}) : super(key: key);
  @override
  Widget build(BuildContext context) {
    return SizedBox(width: size, height: size, child: CustomPaint(painter: _CatBotPainter()));
  }
}

class _CatBotPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 128, size.height / 128);
    final dark = Paint()..color = const Color(0xFF2C2C31);
    // 耳朵
    canvas.drawPath(
        Path()
          ..moveTo(40, 54)
          ..lineTo(40, 24)
          ..lineTo(60, 38)
          ..close(),
        dark);
    canvas.drawPath(
        Path()
          ..moveTo(88, 54)
          ..lineTo(88, 24)
          ..lineTo(68, 38)
          ..close(),
        dark);
    // 头
    canvas.drawCircle(const Offset(64, 72), 34, Paint()..color = const Color(0xFF26262A));
    canvas.drawCircle(const Offset(64, 72), 22, Paint()..color = const Color(0xFF36363C));
    // 眼睛
    final eye = Paint()..color = const Color(0xFF101012);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(52, 64, 6.5, 14), const Radius.circular(3.25)), eye);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(69.5, 64, 6.5, 14), const Radius.circular(3.25)), eye);
    // 天线
    final ant = Paint()
      ..color = const Color(0xFF2C2C31)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
        Path()
          ..moveTo(38, 44)
          ..quadraticBezierTo(46, 22, 58, 18),
        ant);
    canvas.drawCircle(const Offset(64, 14), 5, dark);
    final tp = TextPainter(
      text: const TextSpan(text: '?', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w700, color: Color(0xFF7C7C85))),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(64 - tp.width / 2, 14 - tp.height / 2));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// AI 明确反馈「上传内容无法识别」时的提示卡片。
/// msg 为 AI 给出的具体说明，onDismiss 用于关闭提示。
class InputErrorNote extends StatelessWidget {
  final String msg;
  final VoidCallback? onDismiss;
  final String title;
  const InputErrorNote(
    this.msg, {
    Key? key,
    this.onDismiss,
    this.title = '无法辨认你上传的内容',
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
      decoration: BoxDecoration(
        color: const Color(0x1AFF6B5E),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: C.redSoft.withOpacity(0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(LucideIcons.circleAlert, size: 18, color: C.redSoft),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: ts(13, w: FontWeight.w700, color: C.redSoft)),
                const SizedBox(height: 3),
                Text(msg.isEmpty ? '请重新上传清晰的图片后再试。' : msg,
                    style: ts(11.5, color: C.text2, h: 1.55)),
              ],
            ),
          ),
          if (onDismiss != null)
            Semantics(
              label: '关闭提示',
              child: InkWell(
                key: const ValueKey('input-error-dismiss'),
                onTap: onDismiss,
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(LucideIcons.x, size: 15, color: C.text4),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
