import 'dart:convert';

import 'safe_log.dart';
import 'app_nav.dart';
import 'transitions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'html_probe.dart';
import 'ime/ime_host.dart';
import 'native.dart';
import 'shell.dart';
import 'store.dart';
import 'state.dart';
import 'web_font.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 仅保留实际使用的 Lucide 图标字形，避免把 7 套字重字库整体打进包体
  LucideIcons.forceCompileTimeTreeShaking();
  if (kIsWeb) {
    // Web 端常驻开启语义树：读屏可用，同时便于无障碍与自动化访问
    SemanticsBinding.instance.ensureSemantics();
    // 本地字体先就位：避免 CanvasKit 运行时去 fonts.gstatic.com 拉取大量字体分片
    await loadWebFonts();
  }
  // 方向策略由保存的设置决定（默认跟随传感器旋转；强制竖屏 / 强制横屏在
  // 开发者选项中二选一开启），app.init() 会按设置同步屏幕方向。
  final app = AppState();
  // Web 端同步预读已保存的数据：首帧就套用浅色/深色偏好，避免浅色用户启动时先闪一下深色
  if (kIsWeb) {
    try {
      final raw = AppStore.readDataSync();
      if (raw != null && raw.isNotEmpty) {
        app.preloadFromJson(jsonDecode(raw));
      }
    } catch (e) { logIgnored(e); }
  }
  app.init();
  runApp(ShixueApp(app));
}

class ShixueApp extends StatefulWidget {
  final AppState app;
  const ShixueApp(this.app, {Key? key}) : super(key: key);

  @override
  State<ShixueApp> createState() => _ShixueAppState();
}

/// 只在明暗主题真正变化时重建 MaterialApp：
/// 流式输出时 AppState 每 40ms 通知一次，若整棵 MaterialApp 都跟着重建，
/// 主题、路由、页面全部反复构建，Web/低端机会明显卡顿。
/// 页面数据由 AppScope（InheritedNotifier）按需局部刷新。
class _ShixueAppState extends State<ShixueApp> {
  late bool _dark;
  late String _fontFamily;
  late double _scale;

  @override
  void initState() {
    super.initState();
    _dark = widget.app.isDark;
    _fontFamily = fontFamilyFor(useBuiltin: widget.app.settings.useBuiltinFont);
    _scale = normalizeFontScale(widget.app.settings.fontScale);
    setAppFontFamily(_fontFamily);
    if (defaultTargetPlatform == TargetPlatform.windows) {
      Native.setWindowTheme(_dark);
    }
    widget.app.addListener(_onApp);
  }

  @override
  void didUpdateWidget(ShixueApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.app, widget.app)) {
      oldWidget.app.removeListener(_onApp);
      _dark = widget.app.isDark;
      _fontFamily = fontFamilyFor(
        useBuiltin: widget.app.settings.useBuiltinFont,
      );
      _scale = normalizeFontScale(widget.app.settings.fontScale);
      setAppFontFamily(_fontFamily);
      widget.app.addListener(_onApp);
    }
  }

  @override
  void dispose() {
    widget.app.removeListener(_onApp);
    super.dispose();
  }

  void _onApp() {
    final d = widget.app.isDark;
    final f = fontFamilyFor(useBuiltin: widget.app.settings.useBuiltinFont);
    final s = normalizeFontScale(widget.app.settings.fontScale);
    if ((d != _dark || f != _fontFamily || s != _scale) && mounted) {
      if (d != _dark && defaultTargetPlatform == TargetPlatform.windows) {
        Native.setWindowTheme(d);
      }
      setState(() {
        _dark = d;
        _fontFamily = f;
        _scale = s;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final dark = _dark;
    setAppFontFamily(_fontFamily);
    C.setDark(dark);
    final accent = app.accent;
    final bg = C.bg;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(appSystemUiStyle(dark: dark, bg: bg));
    return MaterialApp(
      title: '拾学 AI',
      navigatorKey: rootNavKey,
      debugShowCheckedModeBanner: false,
      // 除底部弹层外，所有滚动区域统一使用 iOS 回弹效果
      scrollBehavior: const AppScrollBehavior(),
      theme: applyTDesignTheme(
        ThemeData(
          fontFamily: _fontFamily,
          brightness: dark ? Brightness.dark : Brightness.light,
          scaffoldBackgroundColor: bg,
          canvasColor: C.card,
          primaryColor: accent.hex,
          colorScheme: ColorScheme(
            brightness: dark ? Brightness.dark : Brightness.light,
            primary: accent.hex,
            onPrimary: accent.ink,
            secondary: accent.hex,
            onSecondary: accent.ink,
            surface: C.card,
            onSurface: C.text,
            background: bg,
            onBackground: C.text,
            error: C.red,
            onError: Colors.white,
          ),
          textSelectionTheme: TextSelectionThemeData(
            cursorColor: accent.hex,
            selectionColor: accent.a(0.35),
            selectionHandleColor: accent.hex,
          ),
          splashColor: Colors.transparent,
          highlightColor: accent.a(0.08),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          // 视差侧滑返回：左边缘右滑当前页 1:1 跟手、底层旧页 0.3× 视差从暗变亮；
          // 应用内页面路由由 ParallaxBackPage 直接绑定，此处同步覆盖主题默认路由。
          // 底部 Tab 切换动画由 RootTabs 独立实现，不受此配置影响。
          pageTransitionsTheme: const PageTransitionsTheme(
            builders: {
              TargetPlatform.android: ParallaxBackPageTransitionsBuilder(),
              TargetPlatform.fuchsia: ParallaxBackPageTransitionsBuilder(),
              TargetPlatform.linux: ParallaxBackPageTransitionsBuilder(),
              TargetPlatform.windows: ParallaxBackPageTransitionsBuilder(),
              TargetPlatform.iOS: ParallaxBackPageTransitionsBuilder(),
              TargetPlatform.macOS: ParallaxBackPageTransitionsBuilder(),
            },
          ),
        ),
        dark: dark,
      ),
      // 全局消除 half-leading：TextStyle.height 会把额外行高推到首行 ascent 上方，
      // 使单行文字在居中容器（标题、按钮、键盘按键、统计数字等）里视觉偏上。
      // 用 merge 继承 MaterialApp 已有的文字样式，只覆盖 textHeightBehavior，
      // 让 height 仅影响行间距、不再推挤字形——一处配置覆盖全应用所有文字。
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        // 全局 UI 字号按「外观选项 → 字体大小」倍率缩放（默认标准 1.1）：
        // 只放大文字本身，不放大容器尺寸、内边距与间距。系统字体缩放比例仍生效。
        final scaledMq = mq.copyWith(
          textScaler: TextScaler.linear(mq.textScaler.scale(1) * _scale),
        );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: appSystemUiStyle(dark: dark, bg: bg),
          child: DefaultTextStyle.merge(
            textHeightBehavior: const TextHeightBehavior(
              applyHeightToFirstAscent: false,
              applyHeightToLastDescent: false,
            ),
            child: MediaQuery(
              data: scaledMq,
              child: mountHtmlProbe(
                ImeHost(app: app, child: child ?? const SizedBox.shrink()),
              ),
            ),
          ),
        );
      },
      home: AppScope(
        app: app,
        child: DesktopShortcuts(
          app: app,
          child: _WebFrame(child: Shell(key: ValueKey('$dark-$_fontFamily'))),
        ),
      ),
    );
  }
}

/// 桌面端键盘快捷键：Ctrl/Cmd+Enter 发送、Alt+← 返回、Ctrl+N 新会话、Ctrl+D 侧边栏。
/// 放在根 Focus 上全局生效；内置输入法只拦截无修饰键，因此不会与这些组合键冲突。
class DesktopShortcuts extends StatelessWidget {
  final AppState app;
  final Widget child;
  const DesktopShortcuts({
    Key? key,
    required this.app,
    required this.child,
  }) : super(key: key);

  void _sendAsk() {
    if (app.tab == 'ask' && !app.ask.asking) app.sendAsk();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _sendAsk,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _sendAsk,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
            app.goBack,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () {
          if (app.tab == 'ask') app.newAskSession();
        },
        const SingleActivator(LogicalKeyboardKey.keyD, control: true): () {
          app.drawerOpen = !app.drawerOpen;
          app.touch();
        },
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}

/// Web 端在宽屏浏览器中把界面收敛为居中的手机画幅，避免平板/桌面被横向拉散
class _WebFrame extends StatelessWidget {
  final Widget child;
  const _WebFrame({Key? key, required this.child}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    if (!kIsWeb || mq.size.width <= 520) return child;
    const w = 430.0;
    return ColoredBox(
      color: C.dark ? const Color(0xFF09090A) : const Color(0xFFE6E6EB),
      child: Center(
        child: Container(
          width: w,
          height: mq.size.height,
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: C.hairline),
              right: BorderSide(color: C.hairline),
            ),
          ),
          child: MediaQuery(
            data: mq.copyWith(size: Size(w, mq.size.height)),
            child: child,
          ),
        ),
      ),
    );
  }
}
