import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'html_probe.dart';

/// Android / iOS：在应用根部挂一个离屏 WebView，用于无头运行 AI 生成的 HTML
/// 并收集控制台输出。第一次需要自检时才创建，平时不占用资源。
Widget mountHtmlProbe(Widget child) => _HtmlProbeHost(child: child);

class _HtmlProbeHost extends StatefulWidget {
  final Widget child;
  const _HtmlProbeHost({required this.child, Key? key}) : super(key: key);

  @override
  State<_HtmlProbeHost> createState() => _HtmlProbeHostState();
}

class _HtmlProbeHostState extends State<_HtmlProbeHost> {
  WebViewController? _controller;
  Completer<HtmlProbeResult>? _pending;
  Timer? _timer;
  late final HtmlProbeRunner _runner = _probe;

  @override
  void initState() {
    super.initState();
    registerHtmlProbeRunner(_runner);
  }

  @override
  void dispose() {
    _timer?.cancel();
    final p = _pending;
    if (p != null && !p.isCompleted) {
      p.complete(HtmlProbeResult.failed('探测容器已关闭'));
    }
    unregisterHtmlProbeRunner(_runner);
    super.dispose();
  }

  Future<HtmlProbeResult> _probe(String html) async {
    // 单元测试或未注册 WebView 平台实现的平台会在这里抛错，
    // 由 runHtmlProbe 捕获并跳过自检，不影响正常回复。
    var c = _controller;
    if (c == null) {
      c = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0x00000000))
        ..setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              final url = request.url;
              final allowed =
                  url.startsWith('about:') ||
                  url.startsWith('data:') ||
                  url.startsWith('blob:') ||
                  url.startsWith('file:');
              return allowed
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            },
            onPageFinished: (_) => _onPageFinished(),
          ),
        );
      _controller = c;
      if (mounted) setState(() {});
      // 等 WebViewWidget 进入树并完成 platform view 挂载
      await WidgetsBinding.instance.endOfFrame;
    }
    final prev = _pending;
    if (prev != null && !prev.isCompleted) {
      prev.complete(HtmlProbeResult.failed('已被新的自检取代'));
    }
    final completer = Completer<HtmlProbeResult>();
    _pending = completer;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 6), () {
      if (!completer.isCompleted) {
        completer.complete(HtmlProbeResult.failed('页面加载超时'));
      }
    });
    await c.loadHtmlString(injectHtmlProbeScript(html));
    return completer.future;
  }

  Future<void> _onPageFinished() async {
    final completer = _pending;
    if (completer == null || completer.isCompleted) return;
    // 给页面脚本、定时器一点时间跑起来
    await Future<void>.delayed(const Duration(milliseconds: 650));
    final c = _controller;
    if (c == null || completer.isCompleted) return;
    try {
      final raw = await c.runJavaScriptReturningResult(
        'window.__shixueProbeRead ? window.__shixueProbeRead() : ""',
      );
      if (!completer.isCompleted) {
        completer.complete(parseHtmlProbePayload(raw));
      }
    } catch (e) {
      if (!completer.isCompleted) {
        completer.complete(HtmlProbeResult.failed('读取运行结果失败：$e'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Stack(
      children: [
        widget.child,
        if (c != null)
          Positioned(
            left: -10000,
            top: 0,
            width: 390,
            height: 844,
            child: IgnorePointer(
              child: Opacity(
                opacity: 0.01,
                child: WebViewWidget(
                  key: const ValueKey('html-probe-webview'),
                  controller: c,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
