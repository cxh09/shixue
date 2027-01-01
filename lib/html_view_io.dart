import 'dart:io';

import 'safe_log.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'html_height_script.dart';
import 'html_view_desktop.dart';
import 'models.dart';

/// 测试环境：预热涉及真实 socket 与大文件读取，单元测试里必须跳过
final bool _isTestEnv = Platform.environment.containsKey('FLUTTER_TEST');

Widget buildHtmlView(String html, {Key? key}) =>
    Platform.isWindows ? desktopBuildHtmlView(html, key: key) : _WebViewHtml(html, key: key);

Widget buildAdaptiveHtmlView(
  String html, {
  Key? key,
  ValueChanged<double>? onHeight,
}) => Platform.isWindows
    ? desktopBuildHtmlView(html, key: key, onHeight: onHeight)
    : _WebViewHtml(html, key: key, onHeight: onHeight);

/// Android / iOS：系统 WebView 加载 AI 输出的单文件 HTML。
/// 脚本可执行，但禁止页面跳转到外部地址，运行内容完全离线。
///
/// 自适应高度：传入 [onHeight] 时注入探针脚本，页面把内容真实高度通过
/// JavaScriptChannel（`ShixueCard`）回传，宿主据此调整卡片高度。
class _WebViewHtml extends StatefulWidget {
  final String html;
  final ValueChanged<double>? onHeight;
  const _WebViewHtml(this.html, {Key? key, this.onHeight}) : super(key: key);

  @override
  State<_WebViewHtml> createState() => _WebViewHtmlState();
}

class _WebViewHtmlState extends State<_WebViewHtml> {
  static int _seq = 0;
  final String _probeId = 'card-${++_seq}';
  late final WebViewController _controller;

  String _src() {
    final clean = injectHideScrollbarCss(widget.html);
    return widget.onHeight == null
        ? clean
        : injectHeightProbeScript(clean, _probeId);
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFFFFFFF))
      ..addJavaScriptChannel(
        'ShixueCard',
        onMessageReceived: (msg) {
          final h = double.tryParse(msg.message.trim());
          if (h != null && h > 0) widget.onHeight?.call(h);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final url = request.url;
            // 仅允许初始加载与页内 data/blob 资源，阻止跳转到外部网页
            final allowed =
                url.startsWith('about:') ||
                url.startsWith('data:') ||
                url.startsWith('blob:') ||
                url.startsWith('file://');
            return allowed
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
        ),
      )
      ..loadHtmlString(_src());
    if (_controller.platform is AndroidWebViewController) {
      (_controller.platform as AndroidWebViewController)
          .setVerticalScrollBarEnabled(false);
    }
  }

  @override
  void didUpdateWidget(_WebViewHtml oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html) {
      _controller.loadHtmlString(_src());
    }
  }

  @override
  Widget build(BuildContext context) {
    // Android 默认使用 SurfaceView 独立窗口层渲染，Flutter 的圆角裁剪（ClipRRect）
    // 裁不到 SurfaceView 的四个角，导致圆角卡片四角露出直角网页底色。
    // 改为混合合成（hybrid composition）后平台视图走普通图层，可被 ClipRRect 圆角裁剪。
    // WebView 自身也加一层圆角裁剪兜底（iOS / 其它平台同理）。
    Widget view;
    if (defaultTargetPlatform == TargetPlatform.android) {
      final base = PlatformWebViewWidgetCreationParams(
        controller: _controller.platform,
        layoutDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      );
      final params =
          AndroidWebViewWidgetCreationParams.fromPlatformWebViewWidgetCreationParams(
            base,
            displayWithHybridComposition: true,
          );
      view = WebViewWidget.fromPlatformCreationParams(params: params);
    } else {
      view = WebViewWidget(controller: _controller);
    }
    return ClipRRect(
      key: const ValueKey('html-webview'),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: view,
    );
  }
}

Widget buildUrlView(String url) =>
    Platform.isWindows ? desktopBuildUrlView(url) : _UrlWebView(url);

class _UrlWebView extends StatefulWidget {
  final String url;
  const _UrlWebView(this.url);

  @override
  State<_UrlWebView> createState() => _UrlWebViewState();
}

class _UrlWebViewState extends State<_UrlWebView> {
  late final WebViewController _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    final uri = Uri.parse(widget.url);
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFFFFFFF))
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            final u = Uri.tryParse(req.url);
            if (u == null) return NavigationDecision.prevent;
            // http/https 页面内继续跳转，外部协议交给系统或拦截
            return (u.scheme == 'http' || u.scheme == 'https')
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onWebResourceError: (err) {
            if (err.isForMainFrame ?? false) {
              if (mounted) setState(() => _failed = true);
            }
          },
        ),
      )
      ..loadRequest(uri);
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const ValueKey('moyu-webview-host'),
      color: const Color(0xFFFFFFFF),
      child: Stack(
        children: [
          Positioned.fill(child: WebViewWidget(controller: _controller)),
          if (_failed)
            Positioned.fill(
              child: Container(
                color: Colors.white,
                alignment: Alignment.center,
                child: const Text('网页加载失败，请检查网络后点右上角刷新'),
              ),
            ),
        ],
      ),
    );
  }
}

WebViewController? _activeMoyuController;

/// 是否允许在小程序 WebView 内导航：仅限在线小程序域名（含子域）与页内协议。
bool _isMoyuHost(Uri? u) {
  if (u == null) return false;
  if (u.scheme == 'about' || u.scheme == 'data' || u.scheme == 'blob') {
    return true;
  }
  final host = u.host.toLowerCase();
  return host == 'yy2g.cxhhh.cn' || host.endsWith('.yy2g.cxhhh.cn');
}

Widget buildMoyuView() =>
    Platform.isWindows ? desktopBuildMoyuView() : const _MoyuWebView();

/// 停止小程序页面里的所有音视频（BGM / 音效）并卸载页面。
///
/// webview_flutter_android 没有暴露 WebView.destroy()，直接返回时旧页面仍留在
/// WebView 里继续发声。这里显式停掉媒体并加载空白页卸载 JS 上下文，
/// 确保退出小程序后彻底安静、不残留声音。
const String _stopMediaScript = r'''
(function () {
  try {
    var list = document.querySelectorAll('audio,video');
    for (var i = 0; i < list.length; i++) {
      var el = list[i];
      try { el.pause(); } catch (e) { logIgnored(e); }
      try { el.currentTime = 0; } catch (e) { logIgnored(e); }
      try { el.removeAttribute('src'); } catch (e) { logIgnored(e); }
      try { el.load(); } catch (e) { logIgnored(e); }
    }
    try { if (window.sound && window.sound.stop) window.sound.stop(); } catch (e) { logIgnored(e); }
    try { if (window.__shixueAudio && window.__shixueAudio.stop) window.__shixueAudio.stop(); } catch (e) { logIgnored(e); }
  } catch (e) { logIgnored(e); }
  return 1;
})();
''';

Future<void> disposeMoyuView() async {
  if (Platform.isWindows) return desktopDisposeMoyuView();
  final c = _activeMoyuController;
  _activeMoyuController = null;
  if (c == null) return;
  try {
    await c.runJavaScript(_stopMediaScript);
  } catch (e) { logIgnored(e); }
  try {
    // 换成空白页：浏览器导航会结束旧文档，WebAudio / 定时器随之失效
    await c.loadHtmlString(
      '<html><body style="background:#0C1A2A"></body></html>',
    );
  } catch (e) { logIgnored(e); }
}

/// 预热小程序：在线站点无需本地准备，真正的热身由隐藏 WebView 视图完成。
Future<void> prewarmMoyuView() async {}

/// 隐藏的预热 WebView：放在屏幕外加载小程序入口页，让浏览器缓存与 JS 引擎
/// 提前热身；加载完成（或超时）后立即卸载页面并回调 onDone，界面无任何感知。
Widget buildMoyuPrewarmView({required VoidCallback onDone}) =>
    Platform.isWindows
        ? desktopBuildMoyuPrewarmView(onDone: onDone)
        : _MoyuPrewarmView(onDone: onDone);

class _MoyuPrewarmView extends StatefulWidget {
  final VoidCallback onDone;
  const _MoyuPrewarmView({required this.onDone});

  @override
  State<_MoyuPrewarmView> createState() => _MoyuPrewarmViewState();
}

class _MoyuPrewarmViewState extends State<_MoyuPrewarmView> {
  WebViewController? _controller;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _warm();
  }

  @override
  void dispose() {
    // 卸载时不回调父级：dispose 期间触发父级 setState 会报错
    _finish(notify: false);
    super.dispose();
  }

  Future<void> _warm() async {
    if (_isTestEnv) {
      _finish();
      return;
    }
    try {
      if (!mounted) return;
      final c = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF0C1A2A))
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (req) {
              return _isMoyuHost(Uri.tryParse(req.url))
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            },
            onPageFinished: (_) => _finish(),
          ),
        );
      final platform = c.platform;
      if (platform is AndroidWebViewController) {
        // 预热期间保持「需要用户手势才能播放媒体」：预热绝不能把 BGM 放出来
        await platform.setMediaPlaybackRequiresUserGesture(true);
        await platform.setVerticalScrollBarEnabled(false);
        await platform.setHorizontalScrollBarEnabled(false);
        await platform.setOverScrollMode(WebViewOverScrollMode.never);
      }
      _controller = c;
      await c.loadRequest(Uri.parse(kMoyuUrl));
      // 兜底：页面迟迟不回调时也要收尾，避免预热视图一直挂着
      Future<void>.delayed(const Duration(seconds: 10), _finish);
    } catch (_) {
      _finish();
    }
  }

  void _finish({bool notify = true}) {
    if (_done) return;
    _done = true;
    final c = _controller;
    _controller = null;
    if (c != null) {
      // 卸载页面：停止媒体、释放 JS 上下文，避免预热用的 WebView 残留发声
      c.runJavaScript(_stopMediaScript).catchError((_) {});
      c.loadHtmlString('<html><body></body></html>').catchError((_) {});
    }
    if (!notify || !mounted) return;
    // 回调会让父级移除本视图，必须避开 build 阶段
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onDone();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (c == null) return const SizedBox.shrink();
    return WebViewWidget.fromPlatformCreationParams(
      params: AndroidWebViewWidgetCreationParams.fromPlatformWebViewWidgetCreationParams(
        PlatformWebViewWidgetCreationParams(
          controller: c.platform,
          layoutDirection:
              Directionality.maybeOf(context) ?? TextDirection.ltr,
        ),
        displayWithHybridComposition: false,
      ),
    );
  }
}

class _MoyuWebView extends StatefulWidget {
  const _MoyuWebView();

  @override
  State<_MoyuWebView> createState() => _MoyuWebViewState();
}

class _MoyuWebViewState extends State<_MoyuWebView> {
  WebViewController? _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    if (identical(_activeMoyuController, _controller)) {
      _activeMoyuController = null;
    }
    // 兜底：页面被移除时也要停掉媒体并卸载页面，避免 BGM 继续播放
    disposeMoyuView();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      if (!mounted) return;
      final c = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF0C1A2A))
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (req) {
              // 仅允许在线小程序域名内的导航，禁止跳转到外部网页
              return _isMoyuHost(Uri.tryParse(req.url))
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            },
            onWebResourceError: (err) {
              if (err.isForMainFrame ?? false) {
                if (mounted) setState(() => _failed = true);
              }
            },
          ),
        );
      final platform = c.platform;
      if (platform is AndroidWebViewController) {
        // 游戏全屏画布：禁止系统字号缩放破坏布局、关闭滚动条与回弹，允许视频自动播放。
        await platform.setMediaPlaybackRequiresUserGesture(false);
        await platform.setTextZoom(100);
        await platform.setVerticalScrollBarEnabled(false);
        await platform.setHorizontalScrollBarEnabled(false);
        await platform.setOverScrollMode(WebViewOverScrollMode.never);
      }
      _controller = c;
      _activeMoyuController = c;
      await c.loadRequest(Uri.parse(kMoyuUrl));
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// 全屏横屏下没有右上角刷新按钮，加载失败时由页内重试按钮触发重载
  Future<void> _retry() async {
    final c = _controller;
    setState(() => _failed = false);
    if (c == null) {
      await _init();
      return;
    }
    try {
      await c.loadRequest(Uri.parse(kMoyuUrl));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return ColoredBox(
      key: const ValueKey('moyu-webview-host'),
      color: const Color(0xFF0C1A2A),
      child: Stack(
        children: [
          if (c != null)
            Positioned.fill(
              child: defaultTargetPlatform == TargetPlatform.android
                  // 3D 全屏漫游使用 SurfaceView 直出合成（非混合合成），避免每帧 WebGL 画面
                  // 再拷贝进 Flutter 纹理层；顶部原生「⋯」按钮仍由平台视图覆盖层正常显示。
                  ? WebViewWidget.fromPlatformCreationParams(
                      params:
                          AndroidWebViewWidgetCreationParams.fromPlatformWebViewWidgetCreationParams(
                            PlatformWebViewWidgetCreationParams(
                              controller: c.platform,
                              layoutDirection:
                                  Directionality.maybeOf(context) ??
                                  TextDirection.ltr,
                            ),
                            displayWithHybridComposition: false,
                          ),
                    )
                  : WebViewWidget(controller: c),
            ),
          if (c == null && !_failed)
            const Positioned.fill(
              child: Center(
                child: CircularProgressIndicator(color: Color(0xFFEE7D1F)),
              ),
            ),
          if (_failed)
            Positioned.fill(
              child: ColoredBox(
                color: const Color(0xFF0C1A2A),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        '校园加载失败，请检查网络',
                        style: TextStyle(color: Colors.white70),
                      ),
                      const SizedBox(height: 12),
                      Material(
                        color: const Color(0xFFEE7D1F),
                        borderRadius: BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('moyu-offline-retry'),
                          onTap: _retry,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 9,
                            ),
                            child: Text(
                              '点击重试',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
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
    );
  }
}

/// Flutter 原生「重新进入小程序」菜单项：重新加载在线入口页
Future<void> reloadMoyuView() async {
  if (Platform.isWindows) return desktopReloadMoyuView();
  final c = _activeMoyuController;
  if (c == null) return;
  await c.loadRequest(Uri.parse(kMoyuUrl));
}
