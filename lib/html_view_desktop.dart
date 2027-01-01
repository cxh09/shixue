import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart';

import 'html_height_script.dart';
import 'models.dart';

/// 电脑端（Windows）WebView 实现：webview_flutter 没有 Windows 实现，
/// 桌面端改用 flutter_inappwebview_windows（WebView2）渲染 HTML 演示、内嵌网页与小程序。

bool isAllowedHtmlNav(String raw) {
  final u = Uri.tryParse(raw);
  if (u == null) return false;
  return u.scheme == 'about' ||
      u.scheme == 'data' ||
      u.scheme == 'blob' ||
      u.scheme == 'file';
}

bool isAllowedWebNav(String raw) {
  final u = Uri.tryParse(raw);
  if (u == null) return false;
  return u.scheme == 'http' || u.scheme == 'https';
}

bool isMoyuHost(String raw) {
  final u = Uri.tryParse(raw);
  if (u == null) return false;
  if (u.scheme == 'about' || u.scheme == 'data' || u.scheme == 'blob') {
    return true;
  }
  final host = u.host.toLowerCase();
  return host == 'yy2g.cxhhh.cn' || host.endsWith('.yy2g.cxhhh.cn');
}

InAppWebViewSettings _settings({bool js = true}) => InAppWebViewSettings(
  javaScriptEnabled: js,
  transparentBackground: false,
  useShouldOverrideUrlLoading: true,
  supportZoom: false,
  allowsBackForwardNavigationGestures: false,
  verticalScrollBarEnabled: true,
  horizontalScrollBarEnabled: false,
  useOnDownloadStart: false,
);

/// HTML 演示视图：全屏运行页与卡片内嵌共用。
/// 传入 [onHeight] 时轮询页面真实高度回传给宿主（替代 Android 的 JS Channel 探针）。
class _DesktopHtmlView extends StatefulWidget {
  final String html;
  final ValueChanged<double>? onHeight;
  const _DesktopHtmlView(this.html, {Key? key, this.onHeight}) : super(key: key);

  @override
  State<_DesktopHtmlView> createState() => _DesktopHtmlViewState();
}

class _DesktopHtmlViewState extends State<_DesktopHtmlView> {
  WindowsInAppWebViewWidget? _platform;
  WindowsInAppWebViewController? _controller;
  Timer? _heightTimer;
  double _lastH = 0;

  String _src() {
    final clean = injectHideScrollbarCss(widget.html);
    return widget.onHeight == null
        ? clean
        : injectHeightProbeScript(clean, 'win-card');
  }

  @override
  void initState() {
    super.initState();
    _create();
  }

  void _create() {
    _platform = WindowsInAppWebViewWidget(
      WindowsInAppWebViewWidgetCreationParams(
        initialData: InAppWebViewInitialData(
          data: _src(),
          mimeType: 'text/html',
          encoding: 'utf8',
        ),
        initialSettings: _settings(),
        shouldOverrideUrlLoading: (controller, action) async {
          final url = action.request.url?.toString() ?? '';
          return isAllowedHtmlNav(url)
              ? NavigationActionPolicy.ALLOW
              : NavigationActionPolicy.CANCEL;
        },
        onWebViewCreated: (controller) {
          _controller = controller as WindowsInAppWebViewController;
        },
        onLoadStop: (controller, url) {
          if (widget.onHeight != null) _startHeightPolling();
        },
      ),
    );
  }

  void _startHeightPolling() {
    _heightTimer?.cancel();
    _heightTimer = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      if (!mounted) return;
      final c = _controller;
      if (c == null) return;
      try {
        final v = await c.evaluateJavascript(
          source:
              'Math.max(document.body ? document.body.scrollHeight : 0, '
              'document.documentElement ? document.documentElement.scrollHeight : 0)',
        );
        final h = v is num
            ? v.toDouble()
            : double.tryParse(v?.toString() ?? '') ?? 0;
        if (h > 0 && (h - _lastH).abs() > 1) {
          _lastH = h;
          widget.onHeight?.call(h);
        }
      } catch (_) {}
    });
  }

  @override
  void didUpdateWidget(covariant _DesktopHtmlView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html) {
      _lastH = 0;
      _controller
          ?.loadData(data: _src(), mimeType: 'text/html', encoding: 'utf8')
          .catchError((_) {});
    }
  }

  @override
  void dispose() {
    _heightTimer?.cancel();
    _platform?.dispose();
    _platform = null;
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _platform;
    if (p == null) return const SizedBox.shrink();
    return p.build(context);
  }
}

Widget desktopBuildHtmlView(String html, {Key? key, ValueChanged<double>? onHeight}) =>
    _DesktopHtmlView(html, key: key, onHeight: onHeight);

/// 内嵌远程网页（扫一扫识别到的网址、摸鱼网页等）
class _DesktopUrlView extends StatefulWidget {
  final String url;
  final bool Function(String)? allow;
  final void Function(WindowsInAppWebViewController)? onController;
  final VoidCallback? onLoaded;
  const _DesktopUrlView(
    this.url, {
    Key? key,
    this.allow,
    this.onController,
    this.onLoaded,
  }) : super(key: key);

  @override
  State<_DesktopUrlView> createState() => _DesktopUrlViewState();
}

class _DesktopUrlViewState extends State<_DesktopUrlView> {
  WindowsInAppWebViewWidget? _platform;
  WindowsInAppWebViewController? _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _create();
  }

  void _create() {
    _platform = WindowsInAppWebViewWidget(
      WindowsInAppWebViewWidgetCreationParams(
        initialUrlRequest: URLRequest(url: WebUri(widget.url)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          transparentBackground: false,
          useShouldOverrideUrlLoading: true,
          supportZoom: false,
          allowsBackForwardNavigationGestures: false,
          verticalScrollBarEnabled: true,
          horizontalScrollBarEnabled: false,
          mediaPlaybackRequiresUserGesture: false,
        ),
        shouldOverrideUrlLoading: (controller, action) async {
          final url = action.request.url?.toString() ?? '';
          final ok = widget.allow != null
              ? widget.allow!(url)
              : isAllowedWebNav(url);
          return ok ? NavigationActionPolicy.ALLOW : NavigationActionPolicy.CANCEL;
        },
        onWebViewCreated: (controller) {
          _controller = controller as WindowsInAppWebViewController;
          widget.onController?.call(_controller!);
        },
        onLoadStop: (controller, url) {
          widget.onLoaded?.call();
        },
        onReceivedError: (controller, request, error) {
          final isMain = request.isForMainFrame ?? true;
          if (isMain && mounted) {
            setState(() => _failed = true);
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    _platform?.dispose();
    _platform = null;
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _platform;
    return Stack(
      children: [
        if (p != null) Positioned.fill(child: p.build(context)),
        if (_failed)
          Positioned.fill(
            child: Container(
              color: Colors.white,
              alignment: Alignment.center,
              child: const Text('网页加载失败，请检查网络'),
            ),
          ),
      ],
    );
  }
}

Widget desktopBuildUrlView(String url) => _DesktopUrlView(
  url,
  allow: isAllowedWebNav,
  onLoaded: null,
);

/* ---------- 云游二高（小程序）WebView ---------- */

WindowsInAppWebViewController? _activeMoyuWindows;

const String _stopMediaScriptWin = r'''
(function () {
  try {
    var list = document.querySelectorAll('audio,video');
    for (var i = 0; i < list.length; i++) {
      var el = list[i];
      try { el.pause(); } catch (e) {}
      try { el.currentTime = 0; } catch (e) {}
      try { el.removeAttribute('src'); } catch (e) {}
      try { el.load(); } catch (e) {}
    }
    try { if (window.sound && window.sound.stop) window.sound.stop(); } catch (e) {}
    try { if (window.__shixueAudio && window.__shixueAudio.stop) window.__shixueAudio.stop(); } catch (e) {}
  } catch (e) {}
  return 1;
})();
''';

Widget desktopBuildMoyuView() => const _DesktopMoyuView();

class _DesktopMoyuView extends StatefulWidget {
  const _DesktopMoyuView();

  @override
  State<_DesktopMoyuView> createState() => _DesktopMoyuViewState();
}

class _DesktopMoyuViewState extends State<_DesktopMoyuView> {
  WindowsInAppWebViewController? _controller;
  bool _failed = false;

  @override
  void dispose() {
    if (identical(_activeMoyuWindows, _controller)) {
      _activeMoyuWindows = null;
    }
    desktopDisposeMoyuView();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const ValueKey('moyu-webview-host'),
      color: const Color(0xFF0C1A2A),
      child: Stack(
        children: [
          Positioned.fill(
            child: _DesktopUrlView(
              kMoyuUrl,
              allow: isMoyuHost,
              onController: (c) {
                _controller = c;
                _activeMoyuWindows = c;
              },
            ),
          ),
          if (_failed)
            const Positioned.fill(
              child: ColoredBox(
                color: Color(0xFF0C1A2A),
                child: Center(
                  child: Text(
                    '校园加载失败，请检查网络',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> desktopDisposeMoyuView() async {
  final c = _activeMoyuWindows;
  _activeMoyuWindows = null;
  if (c == null) return;
  try {
    await c.evaluateJavascript(source: _stopMediaScriptWin);
  } catch (_) {}
  try {
    await c.loadData(data: '<html><body style="background:#0C1A2A"></body></html>');
  } catch (_) {}
}

Future<void> desktopReloadMoyuView() async {
  final c = _activeMoyuWindows;
  if (c == null) return;
  try {
    await c.loadUrl(urlRequest: URLRequest(url: WebUri(kMoyuUrl)));
  } catch (_) {}
}

/// Windows 不做隐藏预热：WebView2 首次启动成本不值得用隐藏窗口换。
Widget desktopBuildMoyuPrewarmView({required VoidCallback onDone}) {
  WidgetsBinding.instance.addPostFrameCallback((_) => onDone());
  return const SizedBox.shrink();
}
