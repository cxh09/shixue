// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'safe_log.dart';
import 'dart:html' as html;

import 'package:flutter/widgets.dart';

import 'html_height_script.dart';
import 'models.dart';

Widget buildHtmlView(String htmlSource, {Key? key}) =>
    _IframeHtml(htmlSource, key: key);

Widget buildAdaptiveHtmlView(
  String htmlSource, {
  Key? key,
  ValueChanged<double>? onHeight,
}) => _IframeHtml(htmlSource, key: key, onHeight: onHeight);

/// Web：使用 sandbox iframe（srcdoc）运行 HTML，允许脚本但隔离父页面存储与跳转。
///
/// 性能要点：
/// - 每个 iframe 由 Flutter 按需创建与销毁（`HtmlElementView.fromTagName`），
///   不再每次重建都向全局 registry 注册新的 viewFactory，避免长期使用后泄漏；
/// - 用 IntersectionObserver 监听可见性：滚出屏幕的卡片暂停渲染（display:none），
///   避免多张带无限动画的卡片同时在后台跑 rAF，把手机浏览器主线程拖死；
///   滚回可见区域后恢复显示，脚本状态不丢。
///
/// 自适应高度：传入 [onHeight] 时向 HTML 注入探针脚本，iframe 内的页面把
/// 内容真实高度通过 postMessage 回传，宿主据此调整卡片高度。
class _IframeHtml extends StatefulWidget {
  final String htmlSource;
  final ValueChanged<double>? onHeight;
  const _IframeHtml(this.htmlSource, {Key? key, this.onHeight})
    : super(key: key);

  @override
  State<_IframeHtml> createState() => _IframeHtmlState();
}

class _IframeHtmlState extends State<_IframeHtml> {
  static int _seq = 0;
  final String _probeId = 'card-${++_seq}';

  html.IFrameElement? _frame;
  html.IntersectionObserver? _observer;
  StreamSubscription<html.MessageEvent>? _msgSub;
  bool _suspended = false;

  @override
  void initState() {
    super.initState();
    if (widget.onHeight != null) {
      _msgSub = html.window.onMessage.listen(_onMessage);
    }
  }

  void _onMessage(html.MessageEvent e) {
    final data = e.data;
    if (data is! String) return;
    final prefix = 'shixue-card-height:$_probeId:';
    if (!data.startsWith(prefix)) return;
    final h = double.tryParse(data.substring(prefix.length));
    if (h != null && h > 0) widget.onHeight?.call(h);
  }

  void _onCreated(Object element) {
    // 用一层始终参与布局的 div 作为平台视图宿主：iframe 滚出屏幕时只隐藏
    // iframe 本身来暂停动画，宿主仍保持占位，IntersectionObserver 才能在
    // 滚回可视区时重新检测到并恢复显示。若直接观察并隐藏 iframe，它变成
    // display:none 后永远不再触发相交变化，卡片会一直空白。
    final host = element as html.Element;
    host.style.display = 'block';
    host.style.width = '100%';
    host.style.height = '100%';
    host.style.overflow = 'hidden';
    final f = html.IFrameElement();
    f.style.border = 'none';
    f.style.display = 'block';
    f.style.width = '100%';
    f.style.height = '100%';
    f.style.backgroundColor = '#FFFFFF';
    f.setAttribute('sandbox', 'allow-scripts allow-modals allow-forms');
    f.setAttribute('title', 'HTML 演示');
    f.setAttribute('loading', 'eager');
    final clean = injectHideScrollbarCss(widget.htmlSource);
    final src = widget.onHeight == null
        ? clean
        : injectHeightProbeScript(clean, _probeId);
    f.setAttribute('srcdoc', src);
    host.style.borderRadius = '12px';
    host.style.overflow = 'hidden';
    f.style.borderRadius = '12px';
    host.append(f);
    _frame = f;
    WidgetsBinding.instance.addPostFrameCallback((_) => _observe(host));
  }

  void _observe(html.Element host) {
    if (!mounted) return;
    try {
      _observer?.disconnect();
    } catch (e) { logIgnored(e); }
    try {
      final obs = html.IntersectionObserver((
        List entries,
        html.IntersectionObserver observer,
      ) {
        if (entries.isEmpty) return;
        final e = entries.last as html.IntersectionObserverEntry;
        final visible = e.isIntersecting ?? true;
        _setSuspended(!visible);
      }, {'rootMargin': '200px'});
      obs.observe(host);
      _observer = obs;
    } catch (_) {
      // 浏览器不支持 IntersectionObserver 时保持常显
    }
  }

  /// 不可见时把 iframe 从渲染树中移除以停止动画与绘制；
  /// 保留元素本身，滚回可视区后直接恢复，不重新加载页面。
  void _setSuspended(bool value) {
    if (value == _suspended) return;
    _suspended = value;
    final f = _frame;
    if (f == null) return;
    try {
      f.style.display = value ? 'none' : 'block';
    } catch (e) { logIgnored(e); }
    if (!value) {
      // 恢复显示后请求 iframe 重新测量高度（隐藏期间可能测不到内容高度）
      try {
        f.contentWindow?.postMessage('shixue-card-measure', '*');
      } catch (e) { logIgnored(e); }
    }
  }

  @override
  void dispose() {
    try {
      _msgSub?.cancel();
    } catch (e) { logIgnored(e); }
    _msgSub = null;
    try {
      _observer?.disconnect();
    } catch (e) { logIgnored(e); }
    _observer = null;
    _frame = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView.fromTagName(
      // 源码变化时换 key，让平台视图重建并加载新的 HTML
      key: ValueKey(
        '${widget.htmlSource.length}-${widget.htmlSource.hashCode}',
      ),
      tagName: 'div',
      onElementCreated: _onCreated,
    );
  }
}

Widget buildUrlView(String url) => _UrlIframe(url);

class _UrlIframe extends StatefulWidget {
  final String url;
  const _UrlIframe(this.url);

  @override
  State<_UrlIframe> createState() => _UrlIframeState();
}

class _UrlIframeState extends State<_UrlIframe> {
  @override
  Widget build(BuildContext context) {
    return HtmlElementView.fromTagName(
      key: ValueKey('url-iframe-${widget.url}'),
      tagName: 'div',
      onElementCreated: (element) {
        final host = element as html.Element;
        host.style.width = '100%';
        host.style.height = '100%';
        host.style.overflow = 'hidden';
        host.style.backgroundColor = '#FFFFFF';
        final f = html.IFrameElement();
        f.style.border = 'none';
        f.style.width = '100%';
        f.style.height = '100%';
        f.style.display = 'block';
        f.setAttribute('src', widget.url);
        f.setAttribute('title', '摸鱼一刻');
        f.setAttribute(
          'allow',
          'autoplay; fullscreen; pointer-lock; encrypted-media',
        );
        f.setAttribute('allowfullscreen', 'true');
        host.append(f);
      },
    );
  }
}

html.IFrameElement? _activeMoyuFrame;

Widget buildMoyuView() => const _MoyuIframe();

class _MoyuIframe extends StatefulWidget {
  const _MoyuIframe();

  @override
  State<_MoyuIframe> createState() => _MoyuIframeState();
}

class _MoyuIframeState extends State<_MoyuIframe> {
  html.IFrameElement? _frame;

  @override
  void dispose() {
    if (identical(_activeMoyuFrame, _frame)) _activeMoyuFrame = null;
    _frame = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView.fromTagName(
      tagName: 'div',
      onElementCreated: (element) {
        final host = element as html.Element;
        host.style.width = '100%';
        host.style.height = '100%';
        host.style.overflow = 'hidden';
        host.style.backgroundColor = '#0C1A2A';
        final f = html.IFrameElement()
          ..style.border = 'none'
          ..style.width = '100%'
          ..style.height = '100%'
          ..style.display = 'block'
          ..src = kMoyuUrl
          ..setAttribute('title', '云游二高')
          ..setAttribute('allow', 'autoplay; fullscreen; encrypted-media')
          ..setAttribute('allowfullscreen', 'true');
        host.append(f);
        _frame = f;
        _activeMoyuFrame = f;
      },
    );
  }
}

Future<void> reloadMoyuView() async {
  final f = _activeMoyuFrame;
  if (f == null) return;
  f.src = kMoyuUrl;
}

/// 退出小程序：把 iframe 指向空白页，页面卸载后音频随之停止。
Future<void> disposeMoyuView() async {
  final f = _activeMoyuFrame;
  _activeMoyuFrame = null;
  if (f == null) return;
  try {
    f.src = 'about:blank';
  } catch (e) { logIgnored(e); }
}

/// 在线站点无需本地预热准备。
Future<void> prewarmMoyuView() async {}

Widget buildMoyuPrewarmView({required VoidCallback onDone}) {
  onDone();
  return const SizedBox.shrink();
}
