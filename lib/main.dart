import 'dart:convert';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'ime/ime_host.dart';
import 'responsive.dart';
import 'shell.dart';
import 'store.dart';
import 'state.dart';
import 'theme.dart';
import 'widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 仅保留实际使用的 Lucide 图标字形，避免把 7 套字重字库整体打进包体
  LucideIcons.forceCompileTimeTreeShaking();
  if (kIsWeb) {
    // Web 端常驻开启语义树：读屏可用，同时便于无障碍与自动化访问
    SemanticsBinding.instance.ensureSemantics();
  }
  // 方向策略在首帧拿到真实窗口尺寸后由 _OrientationGate 设置
  // （启动早期 platformDispatcher.views 的尺寸可能尚未就绪）。
  final app = AppState();
  // Web 端同步预读已保存的数据：首帧就套用浅色/深色偏好，避免浅色用户启动时先闪一下深色
  if (kIsWeb) {
    try {
      final raw = AppStore.readDataSync();
      if (raw != null && raw.isNotEmpty) {
        app.preloadFromJson(jsonDecode(raw));
      }
    } catch (_) {}
  }
  app.init();
  runApp(ShixueApp(app));
}

class ShixueApp extends StatelessWidget {
  final AppState app;
  const ShixueApp(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: app,
      builder: (_, __) {
        final dark = app.isDark;
        C.setDark(dark);
        final accent = app.accent;
        final bg = C.bg;
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          statusBarBrightness: dark ? Brightness.dark : Brightness.light,
          // 关闭系统状态栏/导航栏的对比度蒙层，避免顶部出现灰色底色，保持沉浸式
          systemStatusBarContrastEnforced: false,
          systemNavigationBarColor: bg,
          systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          systemNavigationBarContrastEnforced: false,
        ));
        return MaterialApp(
          title: '拾学 AI',
          debugShowCheckedModeBanner: false,
          theme: applyTDesignTheme(ThemeData(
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
            // 新版 Flutter 内置的 Fade Forwards 页面转场（替代旧版 Zoom 缩放）；
            // 底部 Tab 切换动画由 RootTabs 独立实现，不受此配置影响。
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
                TargetPlatform.fuchsia: FadeForwardsPageTransitionsBuilder(),
                TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
                TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
                TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
              },
            ),
          ), dark: dark),
          // 全局消除 half-leading：TextStyle.height 会把额外行高推到首行 ascent 上方，
          // 使单行文字在居中容器（标题、按钮、键盘按键、统计数字等）里视觉偏上。
          // 用 merge 继承 MaterialApp 已有的文字样式，只覆盖 textHeightBehavior，
          // 让 height 仅影响行间距、不再推挤字形——一处配置覆盖全应用所有文字。
          builder: (context, child) => DefaultTextStyle.merge(
            textHeightBehavior: const TextHeightBehavior(
              applyHeightToFirstAscent: false,
              applyHeightToLastDescent: false,
            ),
            child: ImeHost(
              app: app,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: AppScope(
            app: app,
            child: _OrientationGate(
              child: _WebFrame(child: Shell(key: ValueKey(dark))),
            ),
          ),
        );
      },
    );
  }
}


/// 首帧拿到真实 MediaQuery 尺寸后再锁定方向：
/// 手机维持竖屏；平板锁定横屏（左右横屏均可），以启用宽屏布局。
class _OrientationGate extends StatefulWidget {
  final Widget child;
  const _OrientationGate({Key? key, required this.child}) : super(key: key);

  @override
  State<_OrientationGate> createState() => _OrientationGateState();
}

class _OrientationGateState extends State<_OrientationGate> {
  bool? _tablet;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (kIsWeb) return;
    final size = MediaQuery.sizeOf(context);
    final tablet = size.shortestSide >= kTabletMinShortestSide;
    if (tablet == _tablet) return;
    _tablet = tablet;
    SystemChrome.setPreferredOrientations(tablet
        ? const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]
        : const [DeviceOrientation.portraitUp]);
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
            border: Border(left: BorderSide(color: C.hairline), right: BorderSide(color: C.hairline)),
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
