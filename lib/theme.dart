import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

/* 拾学 AI · 主题 token：深色 / 浅色两套语义色，通过 C.xxx 读取 */
class _Pal {
  final Color bg, card, card2, elev, fill, fill2, field, composer, bubble;
  final Color sheetBg, drawerBg, toastBg, round, ink, onInverse, hero;
  final Color line, lineSoft, hairline, line2, codeText;
  final Color text, strong, body, soft, text2, text3, text4, faint;
  final Color blue, purple, amber, amberSoft, red, redSoft;

  const _Pal({
    required this.bg,
    required this.card,
    required this.card2,
    required this.elev,
    required this.fill,
    required this.fill2,
    required this.field,
    required this.composer,
    required this.bubble,
    required this.sheetBg,
    required this.drawerBg,
    required this.toastBg,
    required this.round,
    required this.ink,
    required this.onInverse,
    required this.hero,
    required this.line,
    required this.lineSoft,
    required this.hairline,
    required this.line2,
    required this.codeText,
    required this.text,
    required this.strong,
    required this.body,
    required this.soft,
    required this.text2,
    required this.text3,
    required this.text4,
    required this.faint,
    required this.blue,
    required this.purple,
    required this.amber,
    required this.amberSoft,
    required this.red,
    required this.redSoft,
  });
}

const _Pal _dark = _Pal(
  bg: Color(0xFF111112),
  card: Color(0xFF1C1C1E),
  card2: Color(0xFF242427),
  elev: Color(0xFF262628),
  fill: Color(0xFF202023),
  fill2: Color(0xFF2C2C30),
  field: Color(0xFF17171A),
  composer: Color(0xFF212124),
  bubble: Color(0xFF2B2B2F),
  sheetBg: Color(0xFF1B1B1D),
  drawerBg: Color(0xFF171719),
  toastBg: Color(0xFF2E2E33),
  round: Color(0xFF232326),
  ink: Color(0xFF04231A),
  onInverse: Color(0xFF111113),
  hero: Color(0xFF1F2320),
  line: Color(0x12FFFFFF),
  lineSoft: Color(0x09FFFFFF),
  hairline: Color(0x1AFFFFFF),
  line2: Color(0xFF333338),
  codeText: Color(0xFFA9C7BD),
  text: Color(0xFFF2F2F4),
  strong: Color(0xFFFFFFFF),
  body: Color(0xFFE6E6EA),
  soft: Color(0xFFC9C9D1),
  text2: Color(0xFF9B9BA3),
  text3: Color(0xFF6E6E77),
  text4: Color(0xFF7E7E87),
  faint: Color(0xFF55555D),
  blue: Color(0xFF4C8DFF),
  purple: Color(0xFF7A5CFF),
  amber: Color(0xFFF5A623),
  amberSoft: Color(0xFFF7B451),
  red: Color(0xFFFF5E57),
  redSoft: Color(0xFFFF7B75),
);

const _Pal _light = _Pal(
  bg: Color(0xFFF2F2F5),
  card: Color(0xFFFFFFFF),
  card2: Color(0xFFFFFFFF),
  elev: Color(0xFFFFFFFF),
  fill: Color(0xFFF2F2F6),
  fill2: Color(0xFFE9E9EE),
  field: Color(0xFFF5F5F8),
  composer: Color(0xFFFFFFFF),
  bubble: Color(0xFFE7E7EC),
  sheetBg: Color(0xFFFFFFFF),
  drawerBg: Color(0xFFF9F9FB),
  toastBg: Color(0xFF2B2B30),
  round: Color(0xFFEDEDF1),
  ink: Color(0xFFFFFFFF),
  onInverse: Color(0xFFFFFFFF),
  hero: Color(0xFFE4F5EC),
  line: Color(0x16000000),
  lineSoft: Color(0x0D000000),
  hairline: Color(0x1F000000),
  line2: Color(0xFFD8D8DF),
  codeText: Color(0xFF2C6C58),
  text: Color(0xFF17171A),
  strong: Color(0xFF0C0C0F),
  body: Color(0xFF2C2C33),
  soft: Color(0xFF44444E),
  text2: Color(0xFF5B5B65),
  text3: Color(0xFF8B8B95),
  text4: Color(0xFF73737C),
  faint: Color(0xFFA8A8B1),
  blue: Color(0xFF2F6FE4),
  purple: Color(0xFF6446E0),
  amber: Color(0xFFD98A0B),
  amberSoft: Color(0xFFB26D00),
  red: Color(0xFFE5483F),
  redSoft: Color(0xFFD63C33),
);

class C {
  static bool dark = true;

  /// 性能模式：开启后跳过高斯模糊背景滤镜（BackdropFilter），改用纯渐变遮罩
  static bool perfMode = true;

  /// 强制横屏：默认关闭；开启后退出沉浸页也按此恢复横屏方向
  static bool forceLandscape = false;

  /// 强制竖屏：默认关闭；与强制横屏互斥，开启后退出沉浸页也按此恢复竖屏方向
  static bool forcePortrait = false;

  static _Pal get _p => dark ? _dark : _light;

  static void setDark(bool v) => dark = v;
  static void setPerfMode(bool v) => perfMode = v;

  static Color get bg => _p.bg;
  static Color get card => _p.card;
  static Color get card2 => _p.card2;
  static Color get elev => _p.elev;
  static Color get fill => _p.fill;
  static Color get fill2 => _p.fill2;
  static Color get field => _p.field;
  static Color get composer => _p.composer;
  static Color get bubble => _p.bubble;
  static Color get sheetBg => _p.sheetBg;
  static Color get drawerBg => _p.drawerBg;
  static Color get toastBg => _p.toastBg;
  static Color get round => _p.round;
  static Color get ink => _p.ink;
  static Color get onInverse => _p.onInverse;
  static Color get hero => _p.hero;
  static Color get line => _p.line;
  static Color get lineSoft => _p.lineSoft;
  static Color get hairline => _p.hairline;
  static Color get line2 => _p.line2;
  static Color get codeText => _p.codeText;
  static Color get text => _p.text;
  static Color get strong => _p.strong;
  static Color get body => _p.body;
  static Color get soft => _p.soft;
  static Color get text2 => _p.text2;
  static Color get text3 => _p.text3;
  static Color get text4 => _p.text4;
  static Color get faint => _p.faint;
  static Color get blue => _p.blue;
  static Color get purple => _p.purple;
  static Color get amber => _p.amber;
  static Color get amberSoft => _p.amberSoft;
  static Color get red => _p.red;
  static Color get redSoft => _p.redSoft;

  /// Android 风格按压波纹：浅色黑 12%，深色白 16%
  static Color get ripple =>
      dark ? const Color(0x29FFFFFF) : const Color(0x1F000000);

  /* 兼容旧名 */
  static Color get lineTint => _p.line;
}

/// 全局系统栏样式：状态栏/导航栏全部透明沉浸（小白条由页面内容延伸绘制，
/// 颜色随页面自然延续，不出现独立色带），关闭系统对比度蒙层，
/// 状态栏/导航栏图标随明暗主题切换。
/// 通过根节点 AnnotatedRegion 每帧生效，避免 MaterialApp 默认样式或页面退出后
/// 残留的旧样式把状态栏图标/底色改回去。
SystemUiOverlayStyle appSystemUiStyle({bool? dark, Color? bg}) {
  final d = dark ?? C.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: d ? Brightness.light : Brightness.dark,
    statusBarBrightness: d ? Brightness.dark : Brightness.light,
    systemStatusBarContrastEnforced: false,
    // 导航栏（小白条）必须透明：实色会导致小白条区域出现一条与页面内容
    // 脱节的色带（相机页、查看器、深浅主题切换时尤其明显）。
    // 页面背景由各页面的 Material/SafeArea 自行延伸绘制到小白条后面。
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: d ? Brightness.light : Brightness.dark,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
  );
}

/// 固定深色全屏页（HTML 运行页、图片/函数图像查看器、语音浮层）的系统栏样式：
/// 背景恒为深色，状态栏图标必须为浅色，不受全局浅色主题影响；
/// 导航栏同样透明，深色底由页面自身延伸到小白条后面。
const SystemUiOverlayStyle kDarkSystemUiStyle = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarContrastEnforced: false,
);

class Accent {
  final String key;
  final String name;
  final Color _darkHex, _darkInk, _darkHover, _darkActive, _darkSoft;
  final Color _lightHex, _lightInk, _lightHover, _lightActive, _lightSoft;

  const Accent(
    this.key,
    this.name,
    this._darkHex,
    this._darkInk,
    this._darkHover,
    this._darkActive,
    this._darkSoft,
    this._lightHex,
    this._lightInk,
    this._lightHover,
    this._lightActive,
    this._lightSoft,
  );

  static Accent byKey(String k) {
    for (final a in kAccents) {
      if (a.key == k) return a;
    }
    return kAccents.first;
  }

  Color get hex => C.dark ? _darkHex : _lightHex;
  Color get ink => C.dark ? _darkInk : _lightInk;
  Color get hover => C.dark ? _darkHover : _lightHover;
  Color get active => C.dark ? _darkActive : _lightActive;
  Color get soft => C.dark ? _darkSoft : _lightSoft;

  Color a(double alpha) => hex.withOpacity(alpha);
}

/// 主题色固定为青绿，不再提供其它颜色切换
final List<Accent> kAccents = [
  const Accent(
    'green',
    '青绿',
    Color(0xFF04D99A),
    Color(0xFF04231A),
    Color(0xFF1FE4AC),
    Color(0xFF03C08A),
    Color(0xFF2BE3AE),
    Color(0xFF05A97E),
    Color(0xFFFFFFFF),
    Color(0xFF04BD8B),
    Color(0xFF049673),
    Color(0xFF059E78),
  ),
];

/// 外观模式选择面板里的简易对话预览：
/// 按选中模式（跟随系统 / 浅色 / 深色）实时渲染对应用色，确认前即可预览效果。
class ThemePreview extends StatelessWidget {
  /// 'system' | 'light' | 'dark'
  final String mode;
  final Accent accent;

  const ThemePreview(this.mode, {Key? key, required this.accent})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    final sysDark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final dark = mode == 'dark' || (mode == 'system' && sysDark);
    final pal = dark ? _dark : _light;
    final hex = dark ? accent._darkHex : accent._lightHex;
    final ink = dark ? accent._darkInk : accent._lightInk;

    return Semantics(
      label: '外观预览',
      child: Container(
        key: const ValueKey('theme-preview'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: pal.bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: pal.line2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 右侧用户气泡
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: hex,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                    bottomRight: Radius.circular(4),
                  ),
                ),
                child: Text(
                  '预览当前样式',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                    height: 1.3,
                    fontFamily: appFontFamily,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            // 左侧气泡：外观说明与反馈提示
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: pal.card,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(4),
                    topRight: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                    bottomRight: Radius.circular(12),
                  ),
                  border: Border.all(color: pal.line),
                ),
                child: Text(
                  '切换下方选项即可预览外观，确认后应用到全部界面。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: pal.text,
                    height: 1.4,
                    fontFamily: appFontFamily,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: pal.card,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                    bottomRight: Radius.circular(4),
                  ),
                  border: Border.all(color: pal.line),
                ),
                child: Text(
                  '如果使用过程中遇到什么问题，可以向我们反馈。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: pal.text,
                    height: 1.4,
                    fontFamily: appFontFamily,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/* 文字样式快捷方法 */
const String kSystemFont = 'sans-serif';
const String kBuiltinFont = 'HarmonyOS Sans SC';
const String kFont = kSystemFont;

/// 当前全局字体：默认系统字体，可在设置中切换为应用内置的 HarmonyOS Sans SC。
String appFontFamily = kSystemFont;

String fontFamilyFor({required bool useBuiltin}) =>
    useBuiltin ? kBuiltinFont : kSystemFont;

void setAppFontFamily(String family) {
  appFontFamily = family == kBuiltinFont ? kBuiltinFont : kSystemFont;
}

/// 界面字号档位（倍率）：标准 1.1 与此前全局固定放大倍数保持一致，升级后观感不变。
const double kFontScaleDefault = 1.1;
const List<MapEntry<String, double>> kFontScaleOptions = [
  MapEntry('小', 1.0),
  MapEntry('标准', 1.1),
  MapEntry('大', 1.2),
  MapEntry('特大', 1.35),
];

/// 把任意倍率吸附到最近的约定档位，避免历史数据/异常值把界面撑坏。
double normalizeFontScale(double scale) {
  if (!scale.isFinite || scale <= 0) return kFontScaleDefault;
  var best = kFontScaleDefault;
  var diff = double.infinity;
  for (final e in kFontScaleOptions) {
    final d = (e.value - scale).abs();
    if (d < diff) {
      diff = d;
      best = e.value;
    }
  }
  return best;
}

String fontScaleLabel(double scale) {
  final v = normalizeFontScale(scale);
  for (final e in kFontScaleOptions) {
    if (e.value == v) return e.key;
  }
  return '标准';
}

TextStyle ts(
  double size, {
  FontWeight w = FontWeight.w400,
  Color? color,
  double? h,
  double ls = 0,
}) {
  return TextStyle(
    fontSize: size,
    fontWeight: w,
    color: color ?? C.text,
    height: h,
    letterSpacing: ls,
    fontFamily: appFontFamily,
  );
}

/* 拾学 AI · TDesign 全局主题：把现有 C / Accent 映射为 TDesign Token（AARRGGBB 十六进制） */
String _tdHex(Color c) =>
    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';

Map<String, String> _tdColors(
  _Pal pal, {
  required Color brand,
  required Color hover,
  required Color active,
  required Color ink,
}) {
  return {
    'brandColor': _tdHex(brand),
    'brandColorLight': _tdHex(brand.withValues(alpha: 0.15)),
    'brandColorFocus': _tdHex(hover),
    'brandColorActive': _tdHex(active),
    'brandColorDisabled': _tdHex(Color.lerp(brand, pal.bg, 0.5)!),
    'bgColorPage': _tdHex(pal.bg),
    'bgColorContainer': _tdHex(pal.card),
    'bgColorComponent': _tdHex(pal.fill),
    'textColorPrimary': _tdHex(pal.text),
    'textColorSecondary': _tdHex(pal.text2),
    'textColorAnti': _tdHex(ink),
    'componentBorder': _tdHex(pal.line2),
    'componentStroke': _tdHex(pal.line),
    'errorColor': _tdHex(pal.red),
    'warningColor': _tdHex(pal.amber),
  };
}

TThemeData? _tdTokensCache;

/// 浅色 `shixue` 与深色 `shixueDark` 两套 TDesign token；
/// 颜色直接取自对应模式的 _Pal 与 Accent 常量，不依赖当前 C.dark 状态。
TThemeData get _tdTokens {
  final cached = _tdTokensCache;
  if (cached != null) return cached;
  final accent = kAccents.first;
  final json = {
    'shixue': {
      'color': _tdColors(
        _light,
        brand: accent._lightHex,
        hover: accent._lightHover,
        active: accent._lightActive,
        ink: accent._lightInk,
      ),
    },
    'shixueDark': {
      'color': _tdColors(
        _dark,
        brand: accent._darkHex,
        hover: accent._darkHover,
        active: accent._darkActive,
        ink: accent._darkInk,
      ),
    },
  };
  final parsed = TThemeData.fromJson(
    'shixue',
    jsonEncode(json),
    darkName: 'shixueDark',
  );
  final tokens = parsed ?? TThemeData.defaultData();
  _tdTokensCache = tokens;
  return tokens;
}

/// 仅以 ThemeExtension 形式把当前模式的 TThemeData 附加到现有 ThemeData，
/// 不改动 base 的其余 Material 主题字段。
ThemeData applyTDesignTheme(ThemeData base, {required bool dark}) {
  final tokens = _tdTokens;
  final TThemeData token = dark ? (tokens.dark ?? tokens) : tokens.light;
  return base.mergeExtension<TThemeData>(token);
}

/// 全局滚动行为：移动端使用 iOS 风格回弹（bounce），桌面端使用边界夹紧滚动；
/// 同时去掉 Android 默认的拉伸/荧光边缘提示，避免两种反馈叠加。
///
/// 桌面端（Windows / macOS / Linux）的触控板与滚轮滚动不应产生越界橡皮筋：
/// 回弹物理在贴近边界时会被小幅滑动拉出边界再弹回，表现为「滑一点又直接卡回
/// 底部/顶部」。桌面端改用夹紧滚动，与 Flutter 各桌面平台默认行为一致。
bool isDesktopPlatform(TargetPlatform platform) =>
    platform == TargetPlatform.windows ||
    platform == TargetPlatform.macOS ||
    platform == TargetPlatform.linux;

class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (isDesktopPlatform(getPlatform(context))) {
      return const ClampingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      );
    }
    return const BouncingScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    );
  }

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}

/// 底部弹层（bottom sheet）内部滚动行为：保持边界夹紧，不启用回弹。
class SheetScrollBehavior extends MaterialScrollBehavior {
  const SheetScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}
