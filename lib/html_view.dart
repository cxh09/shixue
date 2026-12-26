import 'package:flutter/widgets.dart';

import 'html_view_stub.dart'
    if (dart.library.io) 'html_view_io.dart'
    if (dart.library.html) 'html_view_web.dart'
    as impl;
import 'models.dart';

/// 在应用内嵌容器中运行一段完整 HTML：
/// - Android / iOS（dart:io）：系统 WebView；
/// - Web（dart:html）：sandbox iframe；
/// - 其它平台：降级为不支持提示。
typedef HtmlViewBuilder = Widget Function(String html, {Key? key});

/// 测试注入点：设置后替代真实平台视图，便于在无插件环境下验证运行页交互
HtmlViewBuilder? debugHtmlViewBuilder;

Widget buildHtmlView(String html, {Key? key}) {
  final override = debugHtmlViewBuilder;
  if (override != null) return override(html, key: key);
  return impl.buildHtmlView(html, key: key);
}

/// 自适应高度视图：内容真实高度变化时通过 [onHeight] 回传宿主，
/// 宿主据此调整容器高度，让卡片随内容自动伸缩而不是由模型指定宽高比。
typedef AdaptiveHtmlViewBuilder =
    Widget Function(String html, {Key? key, ValueChanged<double>? onHeight});

/// 测试注入点：可捕获 [onHeight] 并主动上报高度，验证卡片自适应逻辑。
AdaptiveHtmlViewBuilder? debugAdaptiveHtmlViewBuilder;

Widget buildAdaptiveHtmlView(
  String html, {
  Key? key,
  ValueChanged<double>? onHeight,
}) {
  final adaptive = debugAdaptiveHtmlViewBuilder;
  if (adaptive != null) return adaptive(html, key: key, onHeight: onHeight);
  final override = debugHtmlViewBuilder;
  if (override != null) return override(html, key: key);
  return impl.buildAdaptiveHtmlView(html, key: key, onHeight: onHeight);
}

/// 内嵌远程网页视图（用于「摸鱼一下」等应用内 WebView 页面）
typedef UrlViewBuilder = Widget Function(String url);

/// 测试注入点：替代真实远程 WebView / iframe
UrlViewBuilder? debugUrlViewBuilder;

Widget buildUrlView(String url) {
  final override = debugUrlViewBuilder;
  if (override != null) return override(url);
  return impl.buildUrlView(url);
}

/// 内嵌「云游二高」小程序页面：直接加载在线站点 [kMoyuUrl]，不再内置离线资源。
Widget buildMoyuView() {
  final override = debugUrlViewBuilder;
  if (override != null) return override(kMoyuUrl);
  return impl.buildMoyuView();
}

/// 退出小程序：停止页面里的音视频（BGM）并卸载页面，避免 WebView 残留继续发声。
void Function()? debugMoyuDisposeForTest;

/// 预热小程序：提前热身浏览器缓存与 JS 引擎，进入时加载更快。
void Function()? debugMoyuPrewarmForTest;

/// 测试注入点：替代真实的预热视图（真实实现是隐藏 WebView）
Widget Function(VoidCallback onDone)? debugMoyuPrewarmViewBuilder;

Future<void> disposeMoyuView() {
  final hook = debugMoyuDisposeForTest;
  if (hook != null) {
    hook();
    return Future.value();
  }
  return impl.disposeMoyuView();
}

Future<void> prewarmMoyuView() {
  final hook = debugMoyuPrewarmForTest;
  if (hook != null) {
    hook();
    return Future.value();
  }
  return impl.prewarmMoyuView();
}

/// 隐藏的预热视图：在屏幕外加载小程序入口页，提前热身浏览器缓存与 JS 引擎；
/// 加载完成（或超时）后自动卸载并回调 [onDone]。
Widget buildMoyuPrewarmView({required VoidCallback onDone}) {
  final override = debugMoyuPrewarmViewBuilder;
  if (override != null) return override(onDone);
  return impl.buildMoyuPrewarmView(onDone: onDone);
}

/// 测试钩子：拦截 Flutter 原生小程序菜单派发给网页侧的动作（settings / reload）
void Function(String action)? debugMoyuBridgeForTest;

/// 小程序菜单「重新进入小程序」：重新加载在线校园首页
Future<void> reloadMoyuView() async {
  final hook = debugMoyuBridgeForTest;
  if (hook != null) {
    hook('reload');
    return;
  }
  return impl.reloadMoyuView();
}
