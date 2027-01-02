import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'plot.dart';

import 'responsive.dart';
import 'state.dart';
import 'theme.dart';

/// 当前 Tab 是否处于激活状态；隐藏 Tab 里的组件只读取状态、不订阅全局通知，
/// 避免流式输出（约 25 次/秒通知）时后台三个 Tab 也跟着整棵树重建。
class ActiveScope extends InheritedWidget {
  final bool active;
  const ActiveScope({Key? key, required this.active, required Widget child})
    : super(key: key, child: child);

  /// 当前组件所在的 Tab 是否激活；不在任何 Tab 内（如全屏路由）时视为激活
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ActiveScope>()?.active ?? true;

  @override
  bool updateShouldNotify(ActiveScope oldWidget) => active != oldWidget.active;
}

/* 全局状态注入：依赖它的组件会在 state.notifyListeners 时重建 */
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({Key? key, required AppState app, required Widget child})
    : super(key: key, notifier: app, child: child);

  static AppState of(BuildContext context) {
    // 隐藏 Tab 只读取不订阅（但仍依赖 ActiveScope，切换 Tab 时会重建并重新订阅）
    final active =
        context.dependOnInheritedWidgetOfExactType<ActiveScope>()?.active ??
        true;
    final w = active
        ? context.dependOnInheritedWidgetOfExactType<AppScope>()
        : context.getInheritedWidgetOfExactType<AppScope>();
    return w!.notifier!;
  }

  /// 读取但**不建立依赖**：供自行监听 AppState 的页面/组件使用，
  /// 避免每次状态通知都触发整棵子树重建。
  static AppState read(BuildContext context) {
    final w = context.getInheritedWidgetOfExactType<AppScope>();
    return w!.notifier!;
  }
}

/// dataUrl 解码结果缓存：按总字节数 + 条目数限制（而不是只留 8 张）。
/// 之前的 8 张 LRU 在长会话里会被聊天图、缩略图、查看器互相挤出缓存，
/// 下一次重建又得重新 base64 解码并产生新的 Uint8List 实例，
/// 导致 Image.memory 缓存键失效、图片反复重新解码（看起来一闪一闪）。
final Map<String, Uint8List?> _dataUrlCache = <String, Uint8List?>{};
int _dataUrlCacheBytes = 0;
// 上限收紧到 48MB / 192 项：长会话内已持久化的图片本身也占内存，
// 解码缓存不宜无界放大，超出后按最久未使用淘汰。
const int _kDataUrlCacheMaxBytes = 48 * 1024 * 1024;
const int _kDataUrlCacheMaxEntries = 192;

Uint8List? decodeDataUrl(String dataUrl) {
  if (_dataUrlCache.containsKey(dataUrl)) {
    final hit = _dataUrlCache.remove(dataUrl);
    _dataUrlCache[dataUrl] = hit;
    return hit;
  }
  Uint8List? out;
  try {
    final i = dataUrl.indexOf(',');
    if (i >= 0) out = base64Decode(dataUrl.substring(i + 1));
  } catch (_) {
    out = null;
  }
  _dataUrlCache[dataUrl] = out;
  if (out != null) _dataUrlCacheBytes += out.length;
  while (_dataUrlCache.length > _kDataUrlCacheMaxEntries ||
      _dataUrlCacheBytes > _kDataUrlCacheMaxBytes) {
    if (_dataUrlCache.length <= 1) break;
    final k = _dataUrlCache.keys.first;
    final v = _dataUrlCache.remove(k);
    if (v != null) _dataUrlCacheBytes -= v.length;
  }
  return out;
}

/// 清除图片解码缓存（「帮助与反馈 → 清除缓存」使用），释放长会话占用的内存。
void clearDataUrlCache() {
  _dataUrlCache.clear();
  _dataUrlCacheBytes = 0;
  imageCache.clear();
  imageCache.clearLiveImages();
}

/// 显示 dataUrl 图片：只在 dataUrl 变化时解码一次，把字节数组保存在 State 里。
/// 父级重建（流式输出时每 40ms 一次、滚动、输入等）不会重新解码，也不会换掉
/// ImageProvider 的缓存键，图片因此不会闪烁或短暂消失。
class DataImage extends StatefulWidget {
  final String dataUrl;
  final double? width;
  final double? height;
  final double? placeholderHeight;
  final BoxFit fit;
  final int? cacheWidth;

  const DataImage(
    this.dataUrl, {
    Key? key,
    this.width,
    this.height,
    this.placeholderHeight,
    this.fit = BoxFit.cover,
    this.cacheWidth,
  }) : super(key: key);

  @override
  State<DataImage> createState() => _DataImageState();
}

class _DataImageState extends State<DataImage> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = decodeDataUrl(widget.dataUrl);
  }

  @override
  void didUpdateWidget(DataImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dataUrl != widget.dataUrl) {
      _bytes = decodeDataUrl(widget.dataUrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null || bytes.isEmpty) {
      return SizedBox(
        width: widget.width,
        height: widget.placeholderHeight ?? widget.height,
      );
    }
    // 占位与真实图片使用同一高度：未指定 height 但给了 placeholderHeight 时，
    // 也按 placeholderHeight 固定高度显示（配合 cover 裁切），避免解码完成后
    // 从占位高度跳成图片原始宽高比的高度，导致消息列表和滚动条反复跳动。
    final h = widget.height ?? widget.placeholderHeight;
    return Image.memory(
      bytes,
      width: widget.width,
      height: h,
      fit: widget.fit,
      gaplessPlayback: true,
      cacheWidth: widget.cacheWidth,
      frameBuilder: (context, child, frame, wasSyncLoaded) {
        if (wasSyncLoaded || frame != null) return child;
        // 首帧解码完成前给一个占位，避免图片高度从 0 突然撑开导致列表跳动
        return SizedBox(
          width: widget.width,
          height: h,
          child: ColoredBox(color: C.field),
        );
      },
    );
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
                Text(
                  '尚未接入 AI 模型',
                  style: ts(13.5, w: FontWeight.w700, color: C.strong),
                ),
                const SizedBox(height: 2),
                Text(
                  app.demoMode
                      ? '当前已开启演示模式，将使用本地示例内容；接入后可使用 AI 批改、讲题与答疑。'
                      : '接入后可使用 AI 批改、讲题与答疑。',
                  style: ts(11.5, color: C.text2, h: 1.55),
                ),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: accent.hex,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '去接入',
                  style: ts(12, w: FontWeight.w700, color: accent.ink),
                ),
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

  const TextBtn(this.text, {Key? key, this.onTap, this.disabled = false})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: disabled ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Text(
          text,
          style: ts(
            13.5,
            w: FontWeight.w600,
            color: disabled ? C.text3 : accent.hex,
          ),
        ),
      ),
    );
  }
}

/// 覆盖「状态栏 + 56px 标题栏」的渐变毛玻璃，供 MHead / SimpleHead 使用。
/// 必须是 Stack 的直接子节点；SafeArea 会移除子树里的 MediaQuery.padding.top，
/// 因此从 View 读取真实状态栏高度。
/// 染色用页面底色 C.bg：二级页内容不滚动到标题栏背后，若用卡片色染色，
/// 状态栏区域会与标题栏、页面底色出现可见色差；用 C.bg 后三处完全同色（沉浸）。
class TopGlassVeil extends StatelessWidget {
  final double height;

  const TopGlassVeil({Key? key, this.height = 56}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final view = View.maybeOf(context);
    final topPad = view != null
        ? view.padding.top / view.devicePixelRatio
        : 0.0;
    return Positioned(
      top: -topPad,
      left: 0,
      right: 0,
      height: topPad + height,
      child: IgnorePointer(
        child: GlassVeil(
          tint: C.bg,
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          opacity: 0.55,
          blur: 3,
          steps: 6,
          opaque: false,
        ),
      ),
    );
  }
}

/// 顶部悬浮胶囊栏几何：胶囊距状态栏安全区下沿 6，
/// 占位高度为胶囊 56 + 顶部 6 + 底部 4 间距 = 66（内容列表按此让位）。
const double kTabTopBarCapsuleTop = 6;
const double kTabTopBarHeight = 66;

/// 状态栏区域顶部淡出遮罩：主 Tab 内容穿透到状态栏背后（沉浸式），
/// 但纯穿透会让滚动内容压在状态栏图标下面，影响时间/电量等信息的可读性。
/// 此遮罩用页面底色自上而下快速淡出（浅色模式≈白色渐变、深色模式为深色渐变），
/// 只覆盖状态栏高度 + 12px 过渡带，不拦截任何手势、不影响滚动穿透。
class TopFadeScrim extends StatelessWidget {
  const TopFadeScrim({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final base = C.bg;
    return IgnorePointer(
      child: Container(
        height: top + 12,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            // 三段淡出：状态栏内较实（保证图标可读），过渡带迅速归于透明
            colors: [
              base.withValues(alpha: 0.88),
              base.withValues(alpha: 0.55),
              base.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.62, 1.0],
          ),
        ),
      ),
    );
  }
}

/// 四个主 Tab 统一的顶部栏：与答疑（对话）页同款的悬浮毛玻璃胶囊。
/// - 毛玻璃区域仅限胶囊本体，不再铺满整条顶栏（状态栏、胶囊四周保持页面底色/内容，
///   不做任何遮罩或模糊）；
/// - 胶囊是顶部专用 `GlassCapsule`：左右 24 边距、高 56、圆角 28、
///   半透明磨砂底 + 高斯模糊（与底栏/输入框同一套参数，跟随「外观效果」开关）；
///   [blur] 传 false 时改用 WebView 安全不透明底（浮在 WebView 内容之上时用）；
/// - 内部固定「左按钮 + 居中标题 + 右按钮」，标题不拦截手势。
/// 竖直方向只需占用 [kTabTopBarHeight]，水平方向自动跟随安全区与宽屏限宽。
class TabTopBar extends StatelessWidget {
  final String title;
  final Widget? leading;
  final Widget? trailing;
  final Key? capsuleKey;

  /// true（默认）：半透明磨砂底 + GlassBlur；false：WebView 安全不透明底。
  final bool blur;

  const TabTopBar({
    Key? key,
    required this.title,
    this.leading,
    this.trailing,
    this.capsuleKey,
    this.blur = true,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: kTabTopBarHeight,
      child: MaxWidthFrame(
        maxWidth: kSheetMaxWidth,
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: kTabTopBarCapsuleTop),
            child: GlassCapsule(
              key: capsuleKey,
              blur: blur,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        if (leading != null) leading!,
                        const Spacer(),
                        if (trailing != null) trailing!,
                      ],
                    ),
                  ),
                  IgnorePointer(
                    child: FractionallySizedBox(
                      widthFactor: 0.56,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: ts(
                          18,
                          w: FontWeight.w700,
                          color: C.strong,
                          h: 1.2,
                          ls: 0.2,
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
    );
  }
}

/* 通用头部：左侧按钮 + 居中标题（仅展示、不拦截手势）+ 右侧按钮 */
class MHead extends StatelessWidget {
  final Widget? left;
  final String title;
  final Widget? right;
  final bool glass;

  const MHead({
    Key? key,
    this.left,
    required this.title,
    this.right,
    this.glass = true,
  }) : super(key: key);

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
    return Stack(
      children: [
        if (glass) const TopGlassVeil(),
        SizedBox(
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
              IgnorePointer(child: label),
            ],
          ),
        ),
      ],
    );
  }
}

class SimpleHead extends StatelessWidget {
  final String title;
  final bool glass;
  const SimpleHead(this.title, {Key? key, this.glass = true}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        if (glass) const TopGlassVeil(),
        SizedBox(
          height: 56,
          child: Center(
            child: Text(
              title,
              style: ts(18, w: FontWeight.w700, color: C.strong),
            ),
          ),
        ),
      ],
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
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);
    final material = Material(
      color: color ?? Colors.transparent,
      type: color == null ? MaterialType.transparency : MaterialType.canvas,
      shape: RoundedRectangleBorder(
        borderRadius: borderRadius,
        side: side ?? BorderSide.none,
      ),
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
    return margin == null
        ? material
        : Container(margin: margin, child: material);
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
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: box,
    );
  }
}

class BadgeTag extends StatelessWidget {
  final String text;
  final String tone; // green | amber
  const BadgeTag(this.text, {Key? key, this.tone = 'green'}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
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
        style: ts(
          11,
          w: FontWeight.w600,
          color: green ? accent.soft : C.amberSoft,
          ls: 0.2,
        ),
      ),
    );
  }
}

/* 主按钮（绿色胶囊） */
/// 圆形头像：有图片时显示裁剪后的图片，否则显示姓名首字；可叠加载态。
/// 「我的」资料卡、抽屉底部用户条与「个人资料」页共用。
class ProfileAvatar extends StatelessWidget {
  final String avatar;
  final String initial;
  final double size;
  final bool busy;
  final VoidCallback? onTap;

  const ProfileAvatar({
    Key? key,
    required this.avatar,
    required this.initial,
    required this.size,
    this.busy = false,
    this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
    final bytes = _decodeAvatar(avatar);
    // 图片铺满整个圆形并由 ClipOval 裁剪，外层不再叠加主题色底，
    // 避免图片边缘/透明处露出背景色块；仅无头像显示首字时才用主题色圆底
    final child = SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipOval(
            child: bytes != null
                ? Image.memory(
                    bytes,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth:
                        (size *
                                (MediaQuery.maybeDevicePixelRatioOf(context) ??
                                    2.0))
                            .round()
                            .clamp(1, 512),
                    errorBuilder: (_, __, ___) =>
                        ColoredBox(color: accent.hex, child: _initialText()),
                  )
                : ColoredBox(color: accent.hex, child: _initialText()),
          ),
          if (busy)
            ClipOval(
              child: ColoredBox(
                color: const Color(0x66000000),
                child: const Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: C.line, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null && !busy) return child;
    return Semantics(
      button: true,
      label: '更换头像',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: child,
      ),
    );
  }

  Widget _initialText() => Center(
    child: Text(
      initial,
      style: ts(
        size * 0.42,
        w: FontWeight.w700,
        color: Colors.white,
      ).copyWith(fontFamily: 'serif'),
    ),
  );
}

/// 把头像 data URL 解成字节交给 Image.memory 渲染；非法数据返回 null。
Uint8List? _decodeAvatar(String dataUrl) {
  final raw = dataUrl.trim();
  if (raw.isEmpty) return null;
  try {
    final comma = raw.indexOf(',');
    final payload = comma >= 0 ? raw.substring(comma + 1) : raw;
    return base64Decode(payload);
  } catch (_) {
    return null;
  }
}

class CtaBtn extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;
  final bool ghost;
  final bool busy;

  const CtaBtn(
    this.text, {
    Key? key,
    this.onTap,
    this.ghost = false,
    this.busy = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
    final child = Container(
      height: ghost ? 40 : 50,
      alignment: Alignment.center,
      child: busy
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(accent.ink),
              ),
            )
          : Text(
              text,
              style: ts(
                ghost ? 13 : 16,
                w: FontWeight.w700,
                color: ghost ? C.body : accent.ink,
              ),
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
                style: ts(
                  fontSize,
                  w: on ? FontWeight.w700 : FontWeight.w600,
                  color: on ? C.strong : C.text3,
                ),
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
    return LayoutBuilder(
      builder: (context, box) {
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
                      Expanded(
                        child: _item(
                          context,
                          accent,
                          opt.key,
                          opt.value,
                          ripple,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _item(
    BuildContext context,
    Accent accent,
    String label,
    String val,
    bool ripple,
  ) {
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
                style: ts(
                  14,
                  w: on ? FontWeight.w700 : FontWeight.w600,
                  color: on ? accent.ink : C.text2,
                ),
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

class _OpenModalRecord {
  _OpenModalRecord(this.nav, this.token);
  final NavigatorState nav;
  final Object token;
}

final List<_OpenModalRecord> _openModals = <_OpenModalRecord>[];

/// 统一登记原生弹窗（bottom sheet / dialog / generalDialog）路由：
/// 应用内嵌套了子 Navigator（Shell 的 pages 栈），系统返回键只会到达外层
/// Shell 的 WillPopScope；登记后由 Shell 按记录精确 pop 弹窗所在的 Navigator，
/// 避免返回穿透导致直接关掉底层页面（如摸鱼小程序）。
Future<T> trackModalRoute<T>(NavigatorState nav, Future<T> future) {
  final token = Object();
  openSheetCount++;
  _openModals.add(_OpenModalRecord(nav, token));
  return future.whenComplete(() {
    openSheetCount--;
    _openModals.removeWhere((r) => identical(r.token, token));
  });
}

/// 系统返回键调用：关闭当前最上层的原生弹窗。成功找到并派发 pop 返回 true。
bool closeTopOpenModal() {
  for (var i = _openModals.length - 1; i >= 0; i--) {
    final nav = _openModals[i].nav;
    if (!nav.mounted) continue;
    if (nav.canPop()) {
      nav.maybePop();
      return true;
    }
  }
  return false;
}

/// 轻量确认弹窗：用于「清空对话」「移除收藏」等不可撤销操作，避免误触。
/// 返回 true 表示用户确认，取消 / 点空白 / 返回键均为 false。
Future<bool> showAppConfirm(
  BuildContext context, {
  required String title,
  String message = '',
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool danger = true,
}) async {
  // AppScope 位于 MaterialApp 的 home 内部，弹窗路由拿不到它，先在这里取主题色
  final accent = AppScope.read(context).accent;
  final r = await trackModalRoute(
    Navigator.of(context),
    showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: cancelLabel,
      barrierColor: const Color(0x80000000),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, a1, a2) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Material(
              color: C.card,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: ts(17, w: FontWeight.w700, color: C.strong),
                    ),
                    if (message.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(message, style: ts(13.5, color: C.text2, h: 1.6)),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Semantics(
                          button: true,
                          label: cancelLabel,
                          child: GestureDetector(
                            key: const ValueKey('confirm-cancel'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.of(ctx).pop(false),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              child: Text(
                                cancelLabel,
                                style: ts(
                                  14,
                                  w: FontWeight.w600,
                                  color: C.text2,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Semantics(
                          button: true,
                          label: confirmLabel,
                          child: GestureDetector(
                            key: const ValueKey('confirm-ok'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.of(ctx).pop(true),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: danger ? C.red : accent.hex,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                confirmLabel,
                                style: ts(
                                  14,
                                  w: FontWeight.w600,
                                  color: danger ? Colors.white : accent.ink,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      transitionBuilder: (ctx, a1, a2, child) {
        final t = CurvedAnimation(parent: a1, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: t,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1).animate(t),
            child: child,
          ),
        );
      },
    ),
  );
  return r ?? false;
}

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
  final wide = AppLayout.of(context).isLandscape;
  return trackModalRoute(
    Navigator.of(context),
    showModalBottomSheet<String>(
      context: context,
      backgroundColor: C.sheetBg,
      barrierColor: const Color(0x80000000),
      elevation: 0,
      isScrollControlled: true,
      constraints: wide ? const BoxConstraints(maxWidth: kFormMaxWidth) : null,
      shape: wide
          ? const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            )
          : null,
      clipBehavior: wide ? Clip.antiAlias : null,
      // 底部弹层内部保持夹紧滚动，不使用全局的 iOS 回弹
      builder: (ctx) => ScrollConfiguration(
        behavior: const SheetScrollBehavior(),
        child: _ChoiceSheet(
          title: title,
          subtitle: subtitle,
          previewOf: previewOf,
          options: options,
          initialValue: value,
          iconOf: iconOf,
        ),
      ),
    ),
  );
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

  const ChoicePill(
    this.label, {
    Key? key,
    required this.onTap,
    this.fontSize = 16,
  }) : super(key: key);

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
            Text(
              label,
              style: ts(fontSize, w: FontWeight.w700, color: C.strong),
            ),
            const SizedBox(width: 5),
            Icon(LucideIcons.chevronsUpDown, size: 15, color: C.text2),
          ],
        ),
      ),
    );
  }
}

/// 带「正在拼写」下划线的输入框控制器：
/// 内置输入法把拼音临时写入输入框并标记 composing 区间；只读输入框默认会忽略
/// composing 区间，这里显式渲染下划线，让拼音与已上屏文字区分开。
class ImeTextController extends TextEditingController {
  ImeTextController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final v = value;
    if (v.composing.isValid &&
        !v.composing.isCollapsed &&
        v.isComposingRangeValid) {
      final composingStyle =
          style?.merge(
            TextStyle(
              decoration: TextDecoration.underline,
              decorationColor: style.color,
              decorationThickness: 1.4,
            ),
          ) ??
          const TextStyle(decoration: TextDecoration.underline);
      return TextSpan(
        style: style,
        children: [
          TextSpan(text: v.composing.textBefore(v.text)),
          TextSpan(style: composingStyle, text: v.composing.textInside(v.text)),
          TextSpan(text: v.composing.textAfter(v.text)),
        ],
      );
    }
    return super.buildTextSpan(
      context: context,
      style: style,
      withComposing: withComposing,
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
    _controller = widget.controller ?? ImeTextController();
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
              contextMenuBuilder: imeOn
                  ? (context, state) => const SizedBox.shrink()
                  : null,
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
    _controller = widget.controller ?? ImeTextController();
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
        contextMenuBuilder: imeOn
            ? (context, state) => const SizedBox.shrink()
            : null,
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
    final app = AppScope.read(context);
    final accent = app.accent;
    final imeOn = app.settings.imeEnabled;
    return TextField(
      controller: widget.controller,
      focusNode: _focus,
      readOnly: imeOn,
      keyboardType: imeOn ? TextInputType.none : null,
      showCursor: imeOn ? true : null,
      contextMenuBuilder: imeOn
          ? (context, state) => const SizedBox.shrink()
          : null,
      minLines: 1,
      maxLines: 3,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      onTapOutside: (_) => _focus.unfocus(),
      textInputAction: TextInputAction.send,
      textAlignVertical: TextAlignVertical.top,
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
  const FieldLabel(this.text, {Key? key, this.badge, this.optional = false})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 7),
      child: Row(
        children: [
          Text(
            text,
            style: ts(12.5, w: FontWeight.w600, color: C.soft),
          ),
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
                style: ts(
                  10,
                  w: FontWeight.w600,
                  color: optional ? C.soft : accent.hex,
                ),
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

/// 通用分区标题：标题 + 可选说明。
/// - [sub] 紧跟标题右侧（左对齐说明，如设置页分区）
/// - [trailing] 右对齐到容器末端（如报告卡分区的计数/提示）
/// 两者按视觉需要择一使用，字号、内边距与颜色可按页面微调。
class SectionTitle extends StatelessWidget {
  final String title;
  final String? sub;
  final String? trailing;
  final EdgeInsetsGeometry padding;
  final double fontSize;
  final double subFontSize;
  final double trailingFontSize;
  final Color? titleColor;
  final Color? subColor;
  final Color? trailingColor;

  const SectionTitle(
    this.title, {
    Key? key,
    this.sub,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(2, 6, 2, 10),
    this.fontSize = 14,
    this.subFontSize = 11.5,
    this.trailingFontSize = 11,
    this.titleColor,
    this.subColor,
    this.trailingColor,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            title,
            style: ts(
              fontSize,
              w: FontWeight.w700,
              color: titleColor ?? C.strong,
            ),
          ),
          if (sub != null && sub!.isNotEmpty) ...[
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                sub!,
                style: ts(subFontSize, color: subColor ?? C.text3),
              ),
            ),
          ],
          if (trailing != null && trailing!.isNotEmpty) ...[
            const Spacer(),
            Text(
              trailing!,
              style: ts(trailingFontSize, color: trailingColor ?? C.text4),
            ),
          ],
        ],
      ),
    );
  }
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
              style: ts(
                15.5,
                w: boldTitle ? FontWeight.w600 : FontWeight.w500,
                color: danger ? C.redSoft : C.text,
              ),
            ),
          ),
          if (value != null) ...[
            const SizedBox(width: 8),
            // 值区域正常时按内容宽度紧贴右侧；同时限制最大宽度（屏宽 45%），
            // 避免窄屏或长值（如包名）把左侧标题与 trailing 挤出屏幕。
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.45,
              ),
              child: Row(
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
        shape: RoundedRectangleBorder(
          borderRadius: rippleRadius ?? BorderRadius.circular(12),
        ),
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
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: content,
    );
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
    final accent = AppScope.read(context).accent;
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
  const RadioDot({
    Key? key,
    required this.selected,
    required this.label,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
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
              border: Border.all(
                color: selected ? accent.hex : C.faint,
                width: 1.5,
              ),
            ),
            child: selected
                ? Center(
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.hex,
                      ),
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 7),
          Text(
            label,
            style: ts(
              13.5,
              color: selected ? C.strong : C.text2,
              w: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

/* 分数环 */
class ScoreRing extends StatelessWidget {
  final double score;
  final double fullScore;
  const ScoreRing({Key? key, required this.score, required this.fullScore})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
    final ratio = fullScore <= 0
        ? 0.0
        : (score / fullScore).clamp(0.0, 1.0).toDouble();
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
          CustomPaint(
            size: const Size(92, 92),
            painter: _RingPainter(ratio, color),
          ),
          Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(color: C.card, shape: BoxShape.circle),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  fmtScoreShort(score),
                  style: ts(26, w: FontWeight.w700, color: C.strong, h: 1.1),
                ),
                const SizedBox(height: 2),
                Text(
                  '/ ${fmtScoreShort(fullScore)}',
                  style: ts(10.5, color: C.text2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String fmtScoreShort(num v) =>
    v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);

/// 三档判定配色：全对=主题色（青绿）/ 半对=琥珀 / 全错=红
Color verdictColorOf(String label, Color accent) {
  if (label == '全对') return accent;
  if (label == '半对') return C.amber;
  return C.red;
}

/// 无评分细则时的三档判定环（全对 / 半对 / 全错），替代数字分数环
class VerdictRing extends StatelessWidget {
  final String label;
  final double size;
  const VerdictRing({Key? key, required this.label, this.size = 92})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent.hex;
    final color = verdictColorOf(label, accent);
    final ratio = label == '全对' ? 1.0 : (label == '半对' ? 0.5 : 0.0);
    final inner = size - 18;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size, size),
            painter: _RingPainter(ratio, color),
          ),
          Container(
            width: inner,
            height: inner,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: C.card, shape: BoxShape.circle),
            child: Text(
              label,
              style: ts(
                size >= 80 ? 21 : 15.5,
                w: FontWeight.w800,
                color: color,
                h: 1.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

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
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        -math.pi / 2,
        2 * math.pi * ratio,
        false,
        fg,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.ratio != ratio || old.color != color;
}

/* 提示徽标（标签） */
class ChipTag extends StatelessWidget {
  final String text;
  final bool amber;
  final bool green;
  const ChipTag(this.text, {Key? key, this.amber = false, this.green = false})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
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
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(text, style: ts(11, color: color)),
    );
  }
}

/* 数学函数图像：AI 输出的 PlotSpec → 原生 CustomPaint 直角坐标系 / 网格 / 曲线
   + math_expressions 求值 + flutter_math_fork 排版公式；不依赖第三方图表库 */
/// 函数图像纯文本说明（右上角角标兜底 / 无障碍标签）
String plotInfo(String kind) => PlotSpec.tryParse(kind)?.info ?? '函数图像';

/// 数学公式排版（flutter_math_fork）：解析失败时回退为纯文本说明
class PlotFormula extends StatelessWidget {
  final PlotSpec spec;
  final double fontSize;
  final Color color;
  const PlotFormula(
    this.spec, {
    Key? key,
    this.fontSize = 10.5,
    this.color = Colors.white,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Math.tex(
      spec.latex,
      mathStyle: MathStyle.text,
      textStyle: TextStyle(
        fontSize: fontSize,
        color: color,
        fontWeight: FontWeight.w500,
        height: 1.25,
      ),
      onErrorFallback: (_) => Text(
        spec.info,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w500,
          color: color,
          height: 1.25,
        ),
      ),
    );
  }
}

class PlotView extends StatelessWidget {
  /// ChatMsg.plot：旧版 'quad'/'cubic' 或 AI 生成的 PlotSpec JSON
  final String kind;

  /// 未处于 AppScope 下时（如全屏查看器）显式传入强调色
  final Color? accentColor;

  /// 全屏查看模式：不绘制卡片底与圆角，坐标轴和网格延伸铺满整个画布
  final bool fullscreen;

  /// 全屏动态视口：当前可见的世界坐标范围（平移/缩放时由查看器实时更新）
  final double? viewXmin, viewXmax, viewYmin, viewYmax;
  const PlotView(
    this.kind, {
    Key? key,
    this.accentColor,
    this.fullscreen = false,
    this.viewXmin,
    this.viewXmax,
    this.viewYmin,
    this.viewYmax,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final spec = PlotSpec.tryParse(kind);
    if (spec == null || spec.curves.isEmpty) return const SizedBox.shrink();
    final accent = accentColor ?? AppScope.read(context).accent.hex;
    var xmin = fullscreen ? (viewXmin ?? spec.xmin) : spec.xmin;
    var xmax = fullscreen ? (viewXmax ?? spec.xmax) : spec.xmax;
    var ymin = fullscreen ? (viewYmin ?? spec.ymin) : spec.ymin;
    var ymax = fullscreen ? (viewYmax ?? spec.ymax) : spec.ymax;
    // 视口退化保护
    if (!xmin.isFinite || !xmax.isFinite || xmax <= xmin) {
      xmin = spec.xmin;
      xmax = spec.xmax;
    }
    if (!ymin.isFinite || !ymax.isFinite || ymax <= ymin) {
      ymin = spec.ymin;
      ymax = spec.ymax;
    }
    Widget buildChart(double w, double h, bool full) {
      var vxmin = xmin, vxmax = xmax, vymin = ymin, vymax = ymax;
      // 卡片缩略图：x、y 必须使用相同的像素/世界单位比例，否则函数会被横向或纵向拉伸。
      // 先按 x 范围铺满宽度，再确保关键点所在高度完整可见；只有高度不够时才缩小比例。
      if (!full && w.isFinite && h.isFinite && w > 0 && h > 0) {
        final cx = (xmin + xmax) / 2;
        // 先按 x 范围铺满宽度；卡片宽高比随函数范围自适应，因此通常恰好完整展示 y 范围
        var sc = w / (xmax - xmin);
        var cy = (ymin + ymax) / 2;
        final ys = spec.marks.map((m) => m.y).where((y) => y.isFinite).toList()
          ..sort();
        if (ys.isNotEmpty) {
          var lo = ys.first, hi = ys.last;
          final ySpan = ymax - ymin;
          final pad = math.max((hi - lo) * 0.12, ySpan * 0.03);
          lo -= pad;
          hi += pad;
          final visible = h / sc;
          if (hi - lo > visible) {
            // 范围过高、卡片被限制高度时：缩小比例保证关键点完整可见
            sc = h / (hi - lo);
            cy = (lo + hi) / 2;
          } else {
            final half = visible / 2;
            final minCy = hi - half, maxCy = lo + half;
            cy = cy.clamp(minCy, maxCy).toDouble();
          }
        }
        final halfX = w / (2 * sc);
        final halfY = h / (2 * sc);
        vxmin = cx - halfX;
        vxmax = cx + halfX;
        vymin = cy - halfY;
        vymax = cy + halfY;
      }
      return _PlotChart(
        spec: spec,
        accent: accent,
        xmin: vxmin,
        xmax: vxmax,
        ymin: vymin,
        ymax: vymax,
        fullscreen: full,
      );
    }

    if (fullscreen) {
      return SizedBox.expand(
        child: LayoutBuilder(
          builder: (context, c) => buildChart(c.maxWidth, c.maxHeight, true),
        ),
      );
    }
    return AspectRatio(
      aspectRatio: cardAspect(spec),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: LayoutBuilder(
          builder: (context, c) => buildChart(c.maxWidth, c.maxHeight, false),
        ),
      ),
    );
  }

  /// 卡片宽高比跟随函数坐标范围，等比例绘制时不至于把图形挤成一小条；
  /// 限制在 0.85~1.6 之间，避免过高或过扁影响聊天布局。
  static double cardAspect(PlotSpec spec) {
    final dx = spec.xmax - spec.xmin;
    final dy = spec.ymax - spec.ymin;
    if (!dx.isFinite || !dy.isFinite || dx <= 0 || dy <= 0) return 360 / 264;
    return (dx / dy).clamp(0.85, 1.6).toDouble();
  }
}

class _PlotChart extends StatelessWidget {
  final PlotSpec spec;
  final Color accent;
  final double xmin, xmax, ymin, ymax;
  final bool fullscreen;
  const _PlotChart({
    Key? key,
    required this.spec,
    required this.accent,
    required this.xmin,
    required this.xmax,
    required this.ymin,
    required this.ymax,
    required this.fullscreen,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final bg = fullscreen ? const Color(0xFF0A0A0C) : C.field;
    return ColoredBox(
      key: const ValueKey('plot-canvas'),
      color: bg,
      // 函数图像单独成层：Impeller 无光栅缓存，滚动时整棵绘制列表逐帧重放；
      // RepaintBoundary 让这块静态图像只在内容/视口变化时重绘，
      // 不会每帧重新采样求值（220~420 次 math_expressions 求值 + 刻度 TextPainter.layout）。
      child: RepaintBoundary(
        child: CustomPaint(
          painter: PlotPainter(
            spec: spec,
            accent: accent,
            xmin: xmin,
            xmax: xmax,
            ymin: ymin,
            ymax: ymax,
            fullscreen: fullscreen,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// 原生函数图像画笔（CustomPaint + CustomPainter 零第三方依赖方案）：
/// 坐标系、网格、坐标轴、函数曲线、关键点与标签全部由 Canvas / Path 直接绘制。
/// 映射采用统一的「像素/世界单位」比例，x 与 y 严格 1:1，图像不会被拉伸。
class PlotPainter extends CustomPainter {
  final PlotSpec spec;
  final Color accent;
  final double xmin, xmax, ymin, ymax;
  final bool fullscreen;
  PlotPainter({
    required this.spec,
    required this.accent,
    required this.xmin,
    required this.xmax,
    required this.ymin,
    required this.ymax,
    required this.fullscreen,
  });

  /// 采样求值缓存：滚动时 Impeller 会反复重放绘制指令、paint 被重复调用，
  /// 而 220~420 次 math_expressions 解释求值是纯 CPU 开销。
  /// 同一曲线在同一采样范围与步数下结果恒定，缓存命中的帧直接复用（含断点）。
  static String? _plotCacheKey;
  static List<List<double?>>? _plotCacheVals;

  static List<List<double?>> _sampleCurves(
    PlotSpec spec,
    double vxmin,
    double vxmax,
    int steps,
    double yLimit,
  ) {
    final key = '${spec.hashCode}|$vxmin|$vxmax|$steps|$yLimit';
    if (key == _plotCacheKey && _plotCacheVals != null) {
      return _plotCacheVals!;
    }
    final out = <List<double?>>[];
    for (final curve in spec.curves) {
      final vals = <double?>[];
      if (!curve.valid) {
        out.add(vals);
        continue;
      }
      for (var i = 0; i <= steps; i++) {
        final x = vxmin + (vxmax - vxmin) * i / steps;
        final y = curve.eval(x);
        vals.add(y == null || y.abs() > yLimit ? null : y);
      }
      out.add(vals);
    }
    _plotCacheKey = key;
    _plotCacheVals = out;
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    if (!xmin.isFinite || !xmax.isFinite || !ymin.isFinite || !ymax.isFinite)
      return;
    if (xmax <= xmin || ymax <= ymin) return;

    // 等比坐标：取 x、y 两个方向中较小的比例作为统一缩放，居中映射。
    // 视口与画布宽高比一致时恰好铺满；不一致时也不会让函数变形。
    final cx = (xmin + xmax) / 2;
    final cy = (ymin + ymax) / 2;
    final scale = math.min(w / (xmax - xmin), h / (ymax - ymin));
    if (!scale.isFinite || scale <= 0) return;
    double px(double x) => w / 2 + (x - cx) * scale;
    double py(double y) => h / 2 - (y - cy) * scale;
    double wx(double sx) => cx + (sx - w / 2) / scale;
    double wy(double sy) => cy - (sy - h / 2) / scale;
    final vxmin = wx(0), vxmax = wx(w), vymin = wy(h), vymax = wy(0);

    final gridColor = fullscreen ? const Color(0x14FFFFFF) : C.fill2;
    final axisColor = fullscreen ? const Color(0x66FFFFFF) : C.faint;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    // 1. 网格：横纵共用同一世界步长，既保证每格在屏幕上是正方形，
    //    也保证 x 轴、y 轴每一格代表相同的数值（放大时按 1 → 0.5 → 0.2 … 切换）
    final step = gridStepFor(scale, fullscreen: fullscreen);
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1
      ..isAntiAlias = false;
    _drawGrid(
      canvas,
      size,
      vertical: true,
      lo: vxmin,
      hi: vxmax,
      step: step,
      at: px,
      paint: gridPaint,
    );
    _drawGrid(
      canvas,
      size,
      vertical: false,
      lo: vymin,
      hi: vymax,
      step: step,
      at: py,
      paint: gridPaint,
    );

    // 2. 坐标轴（x 轴 / y 轴位于视口内时绘制）
    final axisPaint = Paint()
      ..color = axisColor
      ..strokeWidth = fullscreen ? 1.5 : 1.4;
    final hasXAxis = vymin <= 0 && vymax >= 0;
    final hasYAxis = vxmin <= 0 && vxmax >= 0;
    if (hasXAxis) {
      final y0 = py(0);
      canvas.drawLine(Offset(0, y0), Offset(w, y0), axisPaint);
    }
    if (hasYAxis) {
      final x0 = px(0);
      canvas.drawLine(Offset(x0, 0), Offset(x0, h), axisPaint);
    }

    // 3. 函数曲线：等距采样求值，渐近线 / 间断点 / 未定义处自动断开
    final palette = [accent, C.amber, C.blue];
    final steps = fullscreen ? 420 : 220;
    final ySpan = vymax - vymin;
    final jumpLimit = ySpan * 4;
    final yLimit = math.max(vymin.abs(), vymax.abs()) * 50 + 100;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = fullscreen ? 2.8 : 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    // 采样求值走缓存：同一视口/步数下滚动重放 paint 时不再重复解释求值
    final sampled = _sampleCurves(spec, vxmin, vxmax, steps, yLimit);
    for (var ci = 0; ci < spec.curves.length; ci++) {
      final curve = spec.curves[ci];
      if (!curve.valid) continue;
      stroke.color = palette[ci % palette.length];
      final path = Path();
      var started = false;
      double? prevY;
      final vals = ci < sampled.length ? sampled[ci] : const <double?>[];
      for (var i = 0; i < vals.length; i++) {
        final y = vals[i];
        if (y == null) {
          started = false;
          prevY = null;
          continue;
        }
        if (prevY != null && (y - prevY).abs() > jumpLimit) {
          started = false; // 跳变过大视为渐近线/间断点，另起一段
        }
        // 超出画布的 y 坐标夹紧，避免极端数值产生超大路径坐标
        final dy = py(y).clamp(-2 * h, 3 * h).toDouble();
        final dx = px(vxmin + (vxmax - vxmin) * i / steps);
        if (!started) {
          path.moveTo(dx, dy);
          started = true;
        } else {
          path.lineTo(dx, dy);
        }
        prevY = y;
      }
      canvas.drawPath(path, stroke);
    }

    // 4. 坐标轴字母与关键点标注
    final axisTextColor = fullscreen ? const Color(0xFFB8B8C0) : C.text4;
    final labelColor = fullscreen ? const Color(0xFFC9C9D1) : C.soft;
    final dotFill = fullscreen ? const Color(0xFF0A0A0C) : C.field;
    final axisFont = fullscreen ? 13.0 : 10.0;
    final markFont = fullscreen ? 13.0 : 10.0;
    final labelScale = fullscreen ? 1.5 : 1.0;
    final dotRadius = fullscreen ? 4.2 : 3.4;

    if (hasXAxis) {
      final y0 = py(0);
      final tp = TextPainter(
        text: TextSpan(
          text: spec.xlabel,
          style: TextStyle(fontSize: axisFont, color: axisTextColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(w - tp.width - 8, y0 - tp.height - 4));
    }
    if (hasYAxis) {
      final x0 = px(0);
      final tp = TextPainter(
        text: TextSpan(
          text: spec.ylabel,
          style: TextStyle(fontSize: axisFont, color: axisTextColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final x = (x0 + 6).clamp(0.0, math.max(0.0, w - tp.width)).toDouble();
      tp.paint(canvas, Offset(x, fullscreen ? 10 : 6));
    }

    // 4.5 坐标轴刻度值：每格标注一个数值，缩放时步长自动在 1 / 0.5 / 0.2 / 0.1 间切换
    final tickColor = fullscreen ? const Color(0xFF8E8E99) : C.text3;
    final tickFont = fullscreen ? 11.0 : 8.5;
    final hasOriginMark = spec.marks.any(
      (m) => m.label == 'O' && m.x.abs() < 1e-9 && m.y.abs() < 1e-9,
    );
    TextPainter tickLabel(String text) => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: tickFont,
          color: tickColor,
          fontWeight: FontWeight.w500,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    // x 轴刻度：贴在 x 轴下方（靠近底边时改到上方），跳过 0，由原点标记或单独的 0 表示
    if (hasXAxis) {
      final y0 = py(0);
      final below = y0 + 5 + tickFont <= h - 2;
      final start = (vxmin / step).ceil();
      final end = (vxmax / step).floor();
      if (end - start <= 200) {
        for (var i = start; i <= end; i++) {
          if (i == 0) continue;
          final tp = tickLabel(formatTick(i * step));
          final left = px(i * step) - tp.width / 2;
          final top = below ? y0 + 5 : y0 - 5 - tp.height;
          if (left < 2 ||
              left + tp.width > w - 2 ||
              top < 2 ||
              top + tp.height > h - 2) {
            continue;
          }
          tp.paint(canvas, Offset(left, top));
        }
      }
    }

    // y 轴刻度：贴在 y 轴左侧右对齐（左侧放不下时改到轴右侧）
    if (hasYAxis) {
      final x0 = px(0);
      final start = (vymin / step).ceil();
      final end = (vymax / step).floor();
      if (end - start <= 200) {
        for (var j = start; j <= end; j++) {
          if (j == 0) continue;
          final tp = tickLabel(formatTick(j * step));
          var left = x0 - 6 - tp.width;
          if (left < 2) left = x0 + 6;
          final top = py(j * step) - tp.height / 2;
          if (left < 2 ||
              left + tp.width > w - 2 ||
              top < 2 ||
              top + tp.height > h - 2) {
            continue;
          }
          tp.paint(canvas, Offset(left, top));
        }
      }
    }

    // 原点数值：没有 O 标记时才补一个 0，避免与关键点标签重叠
    if (hasXAxis && hasYAxis && !hasOriginMark) {
      final tp = tickLabel('0');
      final x = (px(0) - tp.width - 4)
          .clamp(2.0, math.max(2.0, w - tp.width - 2))
          .toDouble();
      final y = (py(0) + 4)
          .clamp(2.0, math.max(2.0, h - tp.height - 2))
          .toDouble();
      tp.paint(canvas, Offset(x, y));
    }

    final dotFillPaint = Paint()..color = dotFill;
    final dotStrokePaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final m in spec.marks) {
      final mx = px(m.x), my = py(m.y);
      if (mx < -dotRadius ||
          mx > w + dotRadius ||
          my < -dotRadius ||
          my > h + dotRadius) {
        continue;
      }
      canvas.drawCircle(Offset(mx, my), dotRadius, dotFillPaint);
      canvas.drawCircle(Offset(mx, my), dotRadius, dotStrokePaint);
      if (m.label.isEmpty) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: m.label,
          style: TextStyle(
            fontSize: markFont,
            color: labelColor,
            fontWeight: FontWeight.w600,
            height: 1.1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      Offset at;
      if (m.label == 'O') {
        at = Offset(mx + 6 * labelScale, my + 6 * labelScale);
      } else {
        at = Offset(mx - tp.width / 2, my - 6 * labelScale - tp.height);
      }
      tp.paint(canvas, at);
    }

    canvas.restore();
  }

  /// 在世界坐标 [lo, hi] 内按步长画网格线；线数过多时跳过，避免极端缩放卡顿
  void _drawGrid(
    Canvas canvas,
    Size size, {
    required bool vertical,
    required double lo,
    required double hi,
    required double step,
    required double Function(double) at,
    required Paint paint,
  }) {
    if (!step.isFinite || step <= 0 || !lo.isFinite || !hi.isFinite) return;
    var start = (lo / step).ceil();
    var end = (hi / step).floor();
    if (end - start > 200) return;
    for (var i = start; i <= end; i++) {
      final p = at(i * step);
      if (!p.isFinite) continue;
      if (vertical) {
        canvas.drawLine(Offset(p, 0), Offset(p, size.height), paint);
      } else {
        canvas.drawLine(Offset(0, p), Offset(size.width, p), paint);
      }
    }
  }

  /// 依据「每世界单位的像素数」挑选统一网格步长（1 / 2 / 5 × 10ⁿ），
  /// 让每格在屏幕上的边长落在目标像素附近；放大一倍时步长会逐级减半（1 → 0.5 → 0.2 …）。
  static double gridStepFor(double scale, {required bool fullscreen}) {
    if (!scale.isFinite || scale <= 0) return 1;
    final targetPx = fullscreen ? 48.0 : 44.0;
    final raw = targetPx / scale;
    if (!raw.isFinite || raw <= 0) return 1;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final norm = raw / mag;
    final nice = norm <= 1
        ? 1
        : norm <= 2
        ? 2
        : norm <= 5
        ? 5
        : 10;
    return nice * mag;
  }

  /// 刻度数字格式化：去掉多余的尾随 0，极大 / 极小数用科学计数法
  static String formatTick(double v) {
    if (!v.isFinite) return '';
    if (v == 0) return '0';
    final a = v.abs();
    if (a >= 1e7 || a < 1e-4) {
      return v.toStringAsExponential(1).replaceFirst('.0e', 'e');
    }
    String s;
    if (a >= 100) {
      s = v.toStringAsFixed(0);
    } else if (a >= 10) {
      s = v.toStringAsFixed(2);
    } else if (a >= 1) {
      s = v.toStringAsFixed(3);
    } else {
      s = v.toStringAsFixed(5);
    }
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '');
      s = s.replaceFirst(RegExp(r'\.$'), '');
    }
    return s;
  }

  @override
  bool shouldRepaint(covariant PlotPainter old) =>
      old.spec != spec ||
      old.accent != accent ||
      old.xmin != xmin ||
      old.xmax != xmax ||
      old.ymin != ymin ||
      old.ymax != ymax ||
      old.fullscreen != fullscreen;
}

/* 空状态插画：猫耳机器人 */
class CatBotArt extends StatelessWidget {
  final double size;
  const CatBotArt({Key? key, this.size = 128}) : super(key: key);
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _CatBotPainter()),
    );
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
      dark,
    );
    canvas.drawPath(
      Path()
        ..moveTo(88, 54)
        ..lineTo(88, 24)
        ..lineTo(68, 38)
        ..close(),
      dark,
    );
    // 头
    canvas.drawCircle(
      const Offset(64, 72),
      34,
      Paint()..color = const Color(0xFF26262A),
    );
    canvas.drawCircle(
      const Offset(64, 72),
      22,
      Paint()..color = const Color(0xFF36363C),
    );
    // 眼睛
    final eye = Paint()..color = const Color(0xFF101012);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(52, 64, 6.5, 14),
        const Radius.circular(3.25),
      ),
      eye,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(69.5, 64, 6.5, 14),
        const Radius.circular(3.25),
      ),
      eye,
    );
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
      ant,
    );
    canvas.drawCircle(const Offset(64, 14), 5, dark);
    final tp = TextPainter(
      text: const TextSpan(
        text: '?',
        style: TextStyle(
          fontSize: 8,
          fontWeight: FontWeight.w700,
          color: Color(0xFF7C7C85),
        ),
      ),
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
    this.title = '无法辨认上传内容',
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
                Text(
                  title,
                  style: ts(13, w: FontWeight.w700, color: C.redSoft),
                ),
                const SizedBox(height: 3),
                Text(
                  msg.isEmpty ? '请重新上传清晰图片后重试。' : msg,
                  style: ts(11.5, color: C.text2, h: 1.55),
                ),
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

/// 浮动操作菜单项数据
class FloatingMenuItem {
  final String id;
  final Key? key;
  final String label;
  final IconData icon;
  final bool danger;

  const FloatingMenuItem({
    required this.id,
    required this.label,
    required this.icon,
    this.key,
    this.danger = false,
  });
}

/// 长按弹出的浮动操作菜单：出现在触点附近，超出屏幕时自动收拢到可见范围内。
/// 返回选中的菜单项 id；点击遮罩/取消返回 null。
/// 消息长按菜单与侧边栏会话长按菜单共用此实现，避免两处重复维护。
Future<String?> showFloatingMenu(
  BuildContext context,
  Offset globalPos,
  List<FloatingMenuItem> items, {
  Key? menuKey,
  String barrierLabel = '操作菜单',
}) {
  final mq = MediaQuery.of(context);
  const menuW = 186.0;
  const itemH = 48.0;
  final menuH = items.length * itemH + 12.0;
  final safeTop = mq.padding.top;
  final safeBottom = mq.padding.bottom;
  final left = (globalPos.dx - menuW + 26)
      .clamp(10.0, math.max(10.0, mq.size.width - menuW - 10))
      .toDouble();
  var top = globalPos.dy + 10;
  if (top + menuH > mq.size.height - safeBottom - 10) {
    top = globalPos.dy - menuH - 10;
  }
  top = top
      .clamp(
        safeTop + 8,
        math.max(safeTop + 8, mq.size.height - safeBottom - menuH - 10),
      )
      .toDouble();
  return trackModalRoute(
    Navigator.of(context),
    showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: barrierLabel,
      barrierColor: const Color(0x1A000000),
      transitionDuration: const Duration(milliseconds: 140),
      pageBuilder: (ctx, a1, a2) {
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: menuW,
              child: Material(
                key: menuKey,
                color: C.card,
                elevation: 12,
                shadowColor: const Color(0x40000000),
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final it in items)
                        InkWell(
                          key: it.key,
                          onTap: () => Navigator.of(ctx).pop(it.id),
                          child: SizedBox(
                            height: itemH,
                            child: Row(
                              children: [
                                const SizedBox(width: 18),
                                Icon(
                                  it.icon,
                                  size: 20,
                                  color: it.danger ? C.red : C.strong,
                                ),
                                const SizedBox(width: 15),
                                Expanded(
                                  child: Text(
                                    it.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ts(
                                      15.5,
                                      w: FontWeight.w500,
                                      color: it.danger ? C.red : C.strong,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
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
        );
      },
      transitionBuilder: (ctx, a1, a2, child) {
        final t = CurvedAnimation(parent: a1, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: t,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1).animate(t),
            alignment: Alignment.topRight,
            child: child,
          ),
        );
      },
    ),
  );
}

/// 渐变毛玻璃边缘遮罩：靠近 [begin] 一侧对背后内容做高斯模糊并叠一层主题色磨砂，
/// 向 [end] 方向模糊强度与染色强度同步平滑衰减到完全透明，
/// 使滚动内容在屏幕顶/底边缘自然渐隐，而不是被硬生生截断。
///
/// 用 ShaderMask 对 BackdropFilter 的输出做 dstIn 渐变蒙版，
/// 因此不是「整块均匀模糊 + 一层渐变纯色」，而是真正的渐变模糊。
/// 渐变毛玻璃：把指定区域切成若干互不重叠的窄带，每条带独立做高斯模糊并配
/// 递减的磨砂染色，形成真正可见的「模糊强度 + 灰底」由强到弱平滑衰减。
///
/// 注意：不能用 ShaderMask 遮罩 BackdropFilter——ShaderMask 只作用于子树绘制，
/// 不会让背后内容的模糊渐隐，且高不透明纯色会把模糊完全盖掉。
class GlassVeil extends StatelessWidget {
  /// 强端（模糊最强、染色最浓），如顶部用 Alignment.topCenter
  final AlignmentGeometry begin;

  /// 弱端（完全清晰透明），如顶部用 Alignment.bottomCenter
  final AlignmentGeometry end;

  /// 磨砂染色，取略亮于页面背景的灰，让静止时也能看到柔和的磨砂层次
  final Color tint;

  /// 强端染色不透明度
  final double opacity;

  /// 强端高斯模糊半径
  final double blur;

  /// 渐变停靠点（保留以兼容既有调用）
  final List<double> stops;

  /// 分段数：越多越平滑（默认 6 段，兼顾观感与性能）
  final int steps;

  /// 可选圆角（用于包裹悬浮胶囊时）
  final BorderRadius? borderRadius;

  /// 顶部栏专用：近乎不透明的底色遮罩。
  /// Android WebView 等平台视图无法参与 Flutter 的 BackdropFilter 模糊采样，
  /// 若保持通透会在标题栏后透出刺眼的白色卡片块；改用主题底色几乎完全遮住，
  /// 仅在最下沿柔和渐隐，避免 WebView 透出导致的「假毛玻璃」违和感。
  final bool opaque;

  const GlassVeil({
    Key? key,
    required this.tint,
    this.begin = Alignment.topCenter,
    this.end = Alignment.bottomCenter,
    this.opacity = 0.28,
    this.blur = 8,
    this.stops = const [0.0, 0.58, 1.0],
    this.steps = 6,
    this.borderRadius,
    this.opaque = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final strongAtTop =
        begin == Alignment.topCenter ||
        begin == Alignment.topLeft ||
        begin == Alignment.topRight;
    // 性能优化：不再切成多段 BackdropFilter 逐段模糊（原实现每处 6 层离屏合成），
    // 改为「单层模糊 + 渐变染色」；性能模式下完全跳过高斯模糊，只保留渐变遮罩。
    final strong = opaque
        ? opacity.clamp(0.0, 1.0)
        : (opacity * (C.perfMode ? 1.25 : 1.0)).clamp(0.0, 1.0);
    final mid = opaque
        ? (opacity * 0.9).clamp(0.0, 1.0)
        : (opacity * 0.32).clamp(0.0, 1.0);
    final veil = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: strongAtTop ? Alignment.topCenter : Alignment.bottomCenter,
          end: strongAtTop ? Alignment.bottomCenter : Alignment.topCenter,
          stops: opaque ? const [0.0, 0.82, 1.0] : const [0.0, 0.62, 1.0],
          colors: [
            tint.withOpacity(strong),
            tint.withOpacity(mid),
            tint.withOpacity(0),
          ],
        ),
      ),
    );
    // 滚动时保留真模糊，但把核宽收敛到 1~3.5：Impeller 离屏高斯代价随核宽
    // 线性增长，3.5 在 440dpi 下仍有清晰磨砂感，却比原来的 22 便宜一个量级；
    // blur <= 0 表示该遮罩只做渐变染色，由同区域唯一的模糊层负责。
    final doBlur = !C.perfMode && blur > 0;
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: borderRadius ?? BorderRadius.zero,
        child: doBlur
            ? BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: blur.clamp(1.0, 3.5),
                  sigmaY: blur.clamp(1.0, 3.5),
                ),
                child: veil,
              )
            : veil,
      ),
    );
  }
}

/// 按需高斯模糊：性能模式（C.perfMode）开启时直接返回子节点，
/// 跳过 BackdropFilter 离屏模糊；sigma 收敛到 1~3.5 以控制滚动时的 GPU 开销。
class GlassBlur extends StatelessWidget {
  final double sigma;
  final Widget child;
  const GlassBlur({Key? key, this.sigma = 3, required this.child})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (C.perfMode || sigma <= 0) return child;
    final s = sigma.clamp(1.0, 3.5);
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: s, sigmaY: s),
      child: child,
    );
  }
}

/// 悬浮毛玻璃胶囊底色：底部 Tab 栏与输入框共用同一套半透明磨砂底色，
/// 性能模式下提高不透明度以补偿跳过的 BackdropFilter。
Color glassCapsuleFill() => C.dark
    ? (C.perfMode ? const Color(0xE61D1E23) : const Color(0xA81D1E23))
    : (C.perfMode ? const Color(0xF0FFFFFF) : const Color(0xC6FFFFFF));

/// WebView 安全底色：磨砂底 [glassCapsuleFill] 叠在页面底色上的等效不透明色。
/// Android 上 WebView 是平台视图，无法参与 BackdropFilter 模糊，悬浮其上的
/// 半透明底会让网页内容原样透出（只透明不模糊，观感破绽大），因此答疑页
/// 浮在 WebView 内容之上的顶栏胶囊与输入框统一改用此不透明底。
Color webviewGlassFill() {
  // 与 glassCapsuleFill 同色调：把磨砂底按 alpha 混合进 C.bg 的结果取整
  return C.dark ? const Color(0xFF191A1D) : const Color(0xFFFCFCFD);
}

/// 顶部悬浮毛玻璃胶囊（高 56、圆角 28、左右 24 边距）：
/// 半透明磨砂底 + GlassBlur 高斯模糊，与底部 Tab 栏 / 输入框同一套参数，
/// 跟随「外观效果」开关。毛玻璃仅作用于胶囊本身，胶囊之外不铺任何玻璃遮罩。
/// [blur] 传 false 时（浮在 WebView 之上）改用不透明 [webviewGlassFill]，
/// 跳过模糊——平台视图无法参与 BackdropFilter，半透明只会让网页内容原样透出。
class GlassCapsule extends StatelessWidget {
  final Widget child;
  final double height;

  /// true（默认）：半透明磨砂底 + 真毛玻璃；false：WebView 安全不透明底。
  final bool blur;

  const GlassCapsule({
    Key? key,
    required this.child,
    this.height = 56,
    this.blur = true,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Container(
          height: height,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: blur ? glassCapsuleFill() : webviewGlassFill(),
            borderRadius: BorderRadius.circular(28),
            border: C.dark ? Border.all(color: C.line) : null,
          ),
          child: blur ? GlassBlur(sigma: 3, child: child) : child,
        ),
      ),
    );
  }
}

/// 悬浮胶囊的包裹式毛玻璃：同心圆角由外向内逐层增强模糊与磨砂染色，
/// 让玻璃「包住」底部栏，而不是在屏幕底部延伸出一条灰带。
class GlassHalo extends StatelessWidget {
  final Color tint;
  final double radius;
  final double spread;
  final double spreadTop;
  final int steps;

  /// 镜像渐变方向：默认自上（透明）向下（染色）包裹底部胶囊，
  /// 顶部胶囊传 true 改为自下（透明）向上（染色）。
  final bool fromBottom;

  const GlassHalo({
    Key? key,
    required this.tint,
    this.radius = 28,
    this.spread = 9,
    this.spreadTop = 4,
    this.steps = 3,
    this.fromBottom = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // 外圈光晕改为纯渐变染色：原来这里再叠一层全宽 BackdropFilter(5)，
    // 与胶囊自身的模糊重叠，滚动时每帧多做一次全宽离屏高斯模糊。
    // 保留同心圆角 + 淡染色，观感接近而不再消耗 GPU。
    if (C.perfMode) return const SizedBox.shrink();
    return IgnorePointer(
      child: RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius + spread * 0.35),
            gradient: LinearGradient(
              begin: fromBottom ? Alignment.bottomCenter : Alignment.topCenter,
              end: fromBottom ? Alignment.topCenter : Alignment.bottomCenter,
              stops: const [0.0, 0.35, 1.0],
              colors: [
                tint.withOpacity(0.0),
                tint.withOpacity(0.055),
                tint.withOpacity(0.055),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部悬浮 Tab 栏为滚动内容预留的空间。
///
/// 内容区铺满整屏并穿透到底栏背后，使底栏的渐变毛玻璃能真实模糊其后滚动的内容；
/// 各主 ListView 在自身 bottom padding 上追加本值，保证滚到底时最后一项不被遮挡。
/// 平板宽屏没有悬浮底栏，默认返回 0。
class BottomBarSpace extends InheritedWidget {
  final double inset;

  const BottomBarSpace({Key? key, required this.inset, required Widget child})
    : super(key: key, child: child);

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BottomBarSpace>()?.inset ?? 0;

  @override
  bool updateShouldNotify(BottomBarSpace old) => old.inset != inset;
}

/// 当前底部 Tab 栏的实时可见高度（随键盘 / 内置 IME / 加号面板收起动画连续变化）。
/// 答疑页的消息列表与底部悬浮输入区据此定位：输入区贴在底栏上方、键盘弹出时
/// 随底栏一起下移贴到键盘顶；列表内容则可以穿透到底栏和输入区背后被毛玻璃模糊。
class TabBarInset extends InheritedWidget {
  final double inset;

  const TabBarInset({Key? key, required this.inset, required Widget child})
    : super(key: key, child: child);

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabBarInset>()?.inset ?? 0;

  @override
  bool updateShouldNotify(TabBarInset old) => old.inset != inset;
}
