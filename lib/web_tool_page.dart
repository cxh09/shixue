import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'html_view.dart';
import 'theme.dart';
import 'transitions.dart';
import 'widgets.dart';

/// 打开应用内 WebView 工具页（开发者选项 → 设备检测 → 常用工具）。
/// [url] 打开远程网页（如网络测速 https://m.speedtest.cn/）；
/// [asset] / [html] 打开内置单文件 HTML（如 WebView 检测 webview_info.html）。
Future<void> showWebToolPage(
  BuildContext context, {
  required String title,
  String? url,
  String? asset,
  String? html,
}) {
  final app = AppScope.read(context);
  final nav = Navigator.of(context);
  // 转场与其他二级页一致：ParallaxBackPage（右侧滑入 + 底层视差 + 左缘侧滑返回）。
  final route = ParallaxBackPage<void>(
    key: ValueKey('web-tool-$title'),
    swipeBackBlocked: () => app.drawerOpen || app.voice.active,
    child: AppScope(
      app: app,
      child: WebToolPage(title: title, url: url, asset: asset, html: html),
    ),
  ).createRoute(context);
  return trackModalRoute(nav, nav.push(route));
}

/// 全屏 WebView 工具页：顶部返回 + 标题，下方网页内容。
class WebToolPage extends StatefulWidget {
  final String title;
  final String? url;
  final String? asset;
  final String? html;

  const WebToolPage({
    Key? key,
    required this.title,
    this.url,
    this.asset,
    this.html,
  }) : super(key: key);

  @override
  State<WebToolPage> createState() => _WebToolPageState();
}

class _WebToolPageState extends State<WebToolPage> {
  String? _html;
  String? _error;

  /// 内置 HTML 页面默认跟随系统 prefers-color-scheme，而 app 主题是独立
  /// 设置的，会导致页面深浅与 app 不一致。在其自带主题脚本之后追加一段
  /// 覆盖脚本，强制与 app 当前主题同步。
  String _themeHtml(String html) => html.replaceFirst(
    '</head>',
    "<script>document.documentElement.dataset.theme="
    "'${C.dark ? 'dark' : 'light'}';</script></head>",
  );

  @override
  void initState() {
    super.initState();
    if (widget.html != null) {
      _html = _themeHtml(widget.html!);
    } else if (widget.asset != null) {
      _loadAsset(widget.asset!);
    }
  }

  Future<void> _loadAsset(String path) async {
    try {
      final s = await rootBundle.loadString(path);
      if (!mounted) return;
      setState(() => _html = _themeHtml(s));
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '页面加载失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('web-tool-page'),
      color: C.bg,
      child: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              color: C.bg,
              child: Row(
                children: [
                  RoundBtn(
                    key: const ValueKey('web-tool-back'),
                    icon: LucideIcons.chevronLeft,
                    tooltip: '返回',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(15, w: FontWeight.w700, color: C.strong),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(key: const ValueKey('web-tool-body'), child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    final url = widget.url;
    if (url != null) {
      return ColoredBox(color: Colors.white, child: buildUrlView(url));
    }
    if (_error != null) {
      return Center(
        child: Text(
          _error!,
          key: const ValueKey('web-tool-error'),
          style: ts(14, color: C.text3),
        ),
      );
    }
    final html = _html;
    if (html == null) {
      return ColoredBox(
        color: C.bg,
        child: const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.2),
          ),
        ),
      );
    }
    return ColoredBox(
      color: C.bg,
      child: buildHtmlView(html, key: const ValueKey('web-tool-html')),
    );
  }
}
