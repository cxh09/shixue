import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'html_height_script.dart';
import 'html_view.dart';
import 'lan_share.dart';
import 'models.dart';
import 'state.dart';
import 'theme.dart';
import 'transitions.dart';
import 'widgets.dart';

/// 卡片与运行页的冷白色背景（偏冷调的浅白，配深色正文清晰不刺眼）
const Color kCardColdWhite = Color(0xFFF7F9FC);

/// 将 AI 输出的 HTML 片段或文档整理为可直接运行的完整文档：
/// - 片段自动包裹 doctype / html / head / body；
/// - 完整文档补齐 charset 与 viewport，避免中文乱码与移动端缩放异常。
String normalizeHtmlDocument(String code) {
  var raw = code.trim();
  if (raw.isEmpty) return '';
  final hasHtmlTag = RegExp(r'<html[\s>]', caseSensitive: false).hasMatch(raw);
  if (!hasHtmlTag) {
    // 仅带有 doctype 的片段：去掉原 doctype 后重新包裹，避免嵌套文档
    raw = raw.replaceFirst(
      RegExp(r'^\s*<!doctype[^>]*>\s*', caseSensitive: false),
      '',
    );
    return '<!DOCTYPE html>\n'
        '<html lang="zh-CN">\n'
        '<head>\n'
        '<meta charset="utf-8">\n'
        '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
        '</head>\n'
        '<body>\n'
        '$raw\n'
        '</body>\n'
        '</html>';
  }
  var out = raw;
  if (!RegExp(r'<meta[^>]+charset', caseSensitive: false).hasMatch(out)) {
    out = _injectIntoHead(out, '<meta charset="utf-8">');
  }
  if (!RegExp(
    r'''<meta[^>]+name\s*=\s*["']viewport["']''',
    caseSensitive: false,
  ).hasMatch(out)) {
    out = _injectIntoHead(
      out,
      '<meta name="viewport" '
      'content="width=device-width, initial-scale=1">',
    );
  }
  return out;
}

String _injectIntoHead(String html, String tag) {
  final head = RegExp(
    r'<head(\s[^>]*)?>',
    caseSensitive: false,
  ).firstMatch(html);
  if (head != null) {
    return '${html.substring(0, head.end)}\n$tag${html.substring(head.end)}';
  }
  final htmlTag = RegExp(
    r'<html(\s[^>]*)?>',
    caseSensitive: false,
  ).firstMatch(html);
  if (htmlTag != null) {
    return '${html.substring(0, htmlTag.end)}\n<head>\n$tag\n</head>'
        '${html.substring(htmlTag.end)}';
  }
  return '$tag\n$html';
}

/// 把完整 HTML 文档包装成与应用内全屏运行页一致的观感：
/// 深色页面背景（#0A0A0C）+ 深色圆形按钮标题栏 + 8px 边距的 12px 圆角内容区。
///
/// 原 HTML 放在同源 iframe 的 srcdoc 中独立渲染（仅注入与应用内 WebView 相同的
/// 隐藏滚动条样式），避免外壳 CSS 覆盖原页面的 body 背景/卡片布局，
/// 从而保证扫码打开的网页与 App 内看到的排版一模一样。
String wrapLanSharePage(String html, String title) {
  // 幂等：已包装过的文档不重复注入
  if (html.contains('lan-share-chrome')) return html;
  final label = title.trim();
  final display = label.isEmpty ? '运行 HTML' : label;
  final escapedTitle = _escapeHtmlAttr(display);
  final escapedDoc = _escapeHtmlAttr(
    injectHideScrollbarCss(normalizeHtmlDocument(html)),
  );
  return '''<!DOCTYPE html>
<html lang="zh-CN" id="lan-share-chrome">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
<title>$escapedTitle</title>
<style>
*{box-sizing:border-box;}
html,body{margin:0;padding:0;height:100%;background:#0A0A0C;overflow:hidden;
  font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,"PingFang SC","Microsoft YaHei",sans-serif;}
.shixue-bar{height:56px;display:flex;align-items:center;gap:8px;padding:0 12px;background:#0A0A0C;}
.shixue-btn{width:40px;height:40px;flex:0 0 40px;border:0;border-radius:20px;background:#1D1E23;
  color:#FFFFFF;display:flex;align-items:center;justify-content:center;cursor:pointer;padding:0;}
.shixue-btn:active{background:#2C2E36;}
.shixue-btn.active{color:#FBBF24;}
.shixue-btn svg{width:20px;height:20px;stroke:currentColor;fill:none;stroke-width:1.8;
  stroke-linecap:round;stroke-linejoin:round;}
.shixue-title{flex:1;min-width:0;color:#FFFFFF;font-size:15px;font-weight:600;
  white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}
.shixue-frame-wrap{height:calc(100% - 56px);padding:0 8px 8px;}
#shixue-frame{display:block;width:100%;height:100%;border:0;border-radius:12px;background:#FFFFFF;}
#shixue-src{display:none;position:fixed;left:0;right:0;top:56px;bottom:0;margin:0;padding:14px;
  background:#1D1E23;color:#E6E8EE;font:12px/1.6 ui-monospace,Menlo,Consolas,monospace;
  overflow:auto;white-space:pre-wrap;word-break:break-all;}
.shixue-toast{position:fixed;left:50%;bottom:24px;transform:translateX(-50%);padding:8px 16px;
  border-radius:18px;background:#2C2E36;color:#FFFFFF;font-size:13px;opacity:0;pointer-events:none;
  transition:opacity .2s;}
.shixue-toast.show{opacity:1;}
</style>
</head>
<body data-app-title="$escapedTitle">
<div class="shixue-bar">
  <button class="shixue-btn" title="关闭" onclick="if(history.length>1){history.back();}else{window.close();}"><svg viewBox="0 0 24 24"><path d="M18 6 6 18M6 6l12 12"/></svg></button>
  <div class="shixue-title">$escapedTitle</div>
  <button class="shixue-btn" title="查看源代码" onclick="shixueToggleSrc()"><svg viewBox="0 0 24 24"><path d="m18 16 4-4-4-4M6 8l-4 4 4 4M14.5 4l-5 16"/></svg></button>
  <button class="shixue-btn" id="shixue-qr-btn" title="复制链接" onclick="shixueCopyLink()"><svg viewBox="0 0 24 24"><rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><path d="M14 14h3v3h-3zM18 14h3v3h-3zM14 18h3v3h-3zM19 19h2v2h-2z"/></svg></button>
  <button class="shixue-btn" id="shixue-fav-btn" title="收藏" onclick="shixueToggleFav(this)"><svg viewBox="0 0 24 24"><path d="M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z"/></svg></button>
  <button class="shixue-btn" title="重新运行" onclick="shixueReload()"><svg viewBox="0 0 24 24"><path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8M21 3v5h-5M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16M8 16H3v5"/></svg></button>
</div>
<div class="shixue-frame-wrap" id="shixue-frame-wrap">
  <iframe id="shixue-frame" title="$escapedTitle" srcdoc="$escapedDoc"></iframe>
</div>
<pre id="shixue-src">$escapedDoc</pre>
<div class="shixue-toast" id="shixue-toast"></div>
<script>
function shixueToast(msg){
  var t=document.getElementById('shixue-toast');
  t.textContent=msg;t.classList.add('show');
  setTimeout(function(){t.classList.remove('show');},1400);
}
function shixueToggleSrc(){
  var p=document.getElementById('shixue-src');
  var w=document.getElementById('shixue-frame-wrap');
  var show=p.style.display!=='block';
  p.style.display=show?'block':'none';
  w.style.display=show?'none':'block';
}
function shixueReload(){
  var f=document.getElementById('shixue-frame');
  f.srcdoc=f.getAttribute('srcdoc');
  shixueToast('已重新运行');
}
function shixueCopyLink(){
  var u=location.href;
  function done(){shixueToast('链接已复制');}
  if(navigator.clipboard&&navigator.clipboard.writeText){
    navigator.clipboard.writeText(u).then(done,function(){shixueToast(u);});
  }else{
    var i=document.createElement('textarea');i.value=u;document.body.appendChild(i);i.select();
    try{document.execCommand('copy');done();}catch(e){shixueToast(u);}
    i.remove();
  }
}
function shixueToggleFav(btn){
  var on=btn.classList.toggle('active');
  try{localStorage.setItem('shixue_lan_fav',on?'1':'0');}catch(e){}
  shixueToast(on?'已收藏':'已取消收藏');
}
try{if(localStorage.getItem('shixue_lan_fav')==='1'){
  document.getElementById('shixue-fav-btn').classList.add('active');
}}catch(e){}
</script>
</body>
</html>''';
}

/// HTML 属性值转义（引号与实体字符）
String _escapeHtmlAttr(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// 全屏运行 AI 输出的 HTML 项目（WebView / sandbox iframe），支持收藏与重新运行。
Future<void> showHtmlRunner(
  BuildContext context,
  String code, {
  String title = '',
  AppState? app,
}) {
  final html = normalizeHtmlDocument(code);
  if (html.isEmpty) return Future.value();
  final state = app ?? AppScope.read(context);
  final name = state.favoriteLabel(title);
  return trackModalRoute(
    Navigator.of(context),
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: '运行 HTML',
      barrierColor: const Color(0xF20A0A0C),
      // 恢复原先的淡入 + 缩放弹出动画，不再使用整屏侧滑位移。
      // 动画期间仅显示 loading 转圈，待动画结束后再加载网页，避免动画与网页渲染同时进行造成卡顿。
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, a1, a2) => HtmlRunnerPage(
        html: html,
        title: name,
        app: state,
        openAnimation: a1,
      ),
      transitionBuilder: popupFadeScaleTransition,
    ),
  );
}

class HtmlRunnerPage extends StatefulWidget {
  final String html;

  /// 演示标题（render_html 工具传入），为空时显示「运行 HTML」
  final String title;

  /// 用于收藏 / 取消收藏；为空时不显示收藏按钮（如独立预览场景）
  final AppState? app;

  /// 打开动画：动画期间只显示 loading，结束后再加载网页，避免与渲染同时进行。
  /// 独立构造（如测试）时不传，直接加载网页。
  final Animation<double>? openAnimation;

  const HtmlRunnerPage({
    Key? key,
    required this.html,
    this.title = '',
    this.app,
    this.openAnimation,
  }) : super(key: key);

  @override
  State<HtmlRunnerPage> createState() => _HtmlRunnerPageState();
}

class _HtmlRunnerPageState extends State<HtmlRunnerPage> {
  int _runId = 0;
  bool _ready = false;

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_ready) {
      setState(() => _ready = true);
    }
  }

  @override
  void initState() {
    super.initState();
    final anim = widget.openAnimation;
    if (anim == null || anim.status == AnimationStatus.completed) {
      _ready = true;
    } else {
      anim.addStatusListener(_onAnimationStatus);
    }
  }

  @override
  void dispose() {
    widget.openAnimation?.removeStatusListener(_onAnimationStatus);
    super.dispose();
  }

  /// 右上角「局域网分享」：把当前页面挂在本机 HTTP 服务器上，
  /// 弹层展示二维码，同 WiFi 下扫码即可查看；关闭弹层即停服务器。
  Future<void> _showLanShare() async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (_) =>
          LanShareSheet(html: widget.html, title: widget.title),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final label = widget.title.trim().isEmpty ? '运行 HTML' : widget.title.trim();
    // 运行页固定为深色底，状态栏图标需强制浅色（不受应用浅色主题影响），
    // 关闭后 AnnotatedRegion 自动恢复全局主题样式。
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: kDarkSystemUiStyle,
      child: Material(
        key: const ValueKey('html-runner'),
        color: const Color(0xFF0A0A0C),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    _RunnerIconButton(
                      key: const ValueKey('html-runner-close'),
                      icon: LucideIcons.x,
                      label: '关闭',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        key: const ValueKey('html-runner-title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ts(15, w: FontWeight.w600, color: Colors.white),
                      ),
                    ),
                    _RunnerIconButton(
                      key: const ValueKey('html-runner-source'),
                      icon: LucideIcons.codeXml,
                      label: '查看源代码',
                      onTap: _showSource,
                    ),
                    const SizedBox(width: 8),
                    _RunnerIconButton(
                      key: const ValueKey('html-runner-qr'),
                      icon: LucideIcons.qrCode,
                      label: '局域网分享（同 WiFi 扫码查看）',
                      onTap: _showLanShare,
                    ),
                    const SizedBox(width: 8),
                    if (app != null) ...[
                      ListenableBuilder(
                        listenable: app,
                        builder: (ctx, _) {
                          final fav = app.isHtmlFav(widget.html);
                          return _RunnerIconButton(
                            key: const ValueKey('html-runner-fav'),
                            icon: LucideIcons.star,
                            label: fav ? '取消收藏' : '收藏演示',
                            active: fav,
                            onTap: () => app.toggleHtmlFav(label, widget.html),
                          );
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    _RunnerIconButton(
                      key: const ValueKey('html-runner-reload'),
                      icon: LucideIcons.refreshCw,
                      label: '重新运行',
                      onTap: () => setState(() => _runId++),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: ColoredBox(
                      color: Colors.white,
                      child: _ready
                          ? buildHtmlView(
                              widget.html,
                              key: ValueKey('html-frame-$_runId'),
                            )
                          : Center(
                              child: SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    C.text3,
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 右上角「查看源代码」：弹出只读 HTML 源码面板，支持选择与复制
  void _showSource() {
    trackModalRoute(
      Navigator.of(context),
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _HtmlSourceSheet(html: widget.html),
      ),
    );
  }
}

/// 「HTML 源代码」底部弹层。
///
/// 源码往往有几百行，若在弹层滑入的首帧就把整段文本交给 SelectionArea + Text
/// 排版，文本布局会和入场动画挤在同一批帧里导致打开卡顿。这里沿用运行页
/// 「动画结束后再加载网页」的思路：入场动画期间只滑入面板外框，动画完成后再
/// 挂载源码正文并做一次短淡入，打开过程更顺滑。
class _HtmlSourceSheet extends StatefulWidget {
  final String html;

  const _HtmlSourceSheet({required this.html});

  @override
  State<_HtmlSourceSheet> createState() => _HtmlSourceSheetState();
}

class _HtmlSourceSheetState extends State<_HtmlSourceSheet> {
  bool _copied = false;
  bool _revealed = false;
  Animation<double>? _routeAnim;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final anim = ModalRoute.of(context)?.animation;
    if (identical(anim, _routeAnim)) return;
    _routeAnim?.removeStatusListener(_onAnimStatus);
    _routeAnim = anim;
    if (anim == null ||
        anim.status == AnimationStatus.completed ||
        anim.value >= 1) {
      // 无动画或入场动画已结束（如测试直接构建）：立刻显示正文
      _revealed = true;
    } else {
      anim.addStatusListener(_onAnimStatus);
    }
  }

  void _onAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_revealed && mounted) {
      setState(() => _revealed = true);
    }
  }

  @override
  void dispose() {
    _routeAnim?.removeStatusListener(_onAnimStatus);
    super.dispose();
  }

  Widget _buildSource() {
    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.all(12),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0B0B0D),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          // 用 SelectionArea + Text 代替 SelectableText：
          // SelectableText 内部 EditableText 自带 maxExtent=0 的
          // Scrollable，会在手势竞技场抢走垂直滑动导致正文无法滚动。
          child: SelectionArea(
            child: Text(
              widget.html,
              key: const ValueKey('html-runner-source-text'),
              style: ts(
                11.5,
                color: const Color(0xFFD8DEE9),
                h: 1.55,
              ).copyWith(fontFamily: 'monospace'),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.82;
    final bottom = MediaQuery.of(context).viewPadding.bottom;
    return ScrollConfiguration(
      behavior: const SheetScrollBehavior(),
      child: Container(
        key: const ValueKey('html-runner-source-sheet'),
        constraints: BoxConstraints(maxHeight: maxH, minHeight: maxH * 0.6),
        padding: EdgeInsets.fromLTRB(16, 12, 10, 14 + bottom),
        decoration: const BoxDecoration(
          color: Color(0xFF141417),
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  LucideIcons.codeXml,
                  size: 16,
                  color: Color(0xFF04D99A),
                ),
                const SizedBox(width: 6),
                Text(
                  'HTML 源代码',
                  style: ts(14, w: FontWeight.w700, color: Colors.white),
                ),
                const Spacer(),
                TextButton.icon(
                  key: const ValueKey('html-runner-source-copy'),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: widget.html),
                    );
                    if (!mounted) return;
                    setState(() => _copied = true);
                  },
                  icon: Icon(
                    _copied ? LucideIcons.check : LucideIcons.copy,
                    size: 15,
                    color: const Color(0xFF04D99A),
                  ),
                  label: Text(
                    _copied ? '已复制' : '复制',
                    style: ts(
                      12.5,
                      w: FontWeight.w600,
                      color: const Color(0xFF04D99A),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: '关闭源代码',
                  child: GestureDetector(
                    key: const ValueKey('html-runner-source-close'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).pop(),
                    child: const Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(
                        LucideIcons.x,
                        size: 18,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: _revealed
                  ? TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOut,
                      builder: (ctx, t, child) =>
                          Opacity(opacity: t, child: child),
                      child: _buildSource(),
                    )
                  : const SizedBox.expand(),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「局域网分享」弹层：把 HTML 挂在本机 HTTP 服务器上并展示二维码，
/// 同一 WiFi 下的设备扫码即可直接打开页面。弹层关闭即停服务器。
class LanShareSheet extends StatefulWidget {
  final String html;

  /// 页面标题：扫码打开的页面顶部会显示同款深色标题栏
  final String title;

  /// 测试注入用：传入则使用该实例，否则内部自建（关闭时自停）
  final LanHtmlServer? server;
  const LanShareSheet(
      {Key? key, required this.html, this.title = '', this.server})
      : super(key: key);

  @override
  State<LanShareSheet> createState() => _LanShareSheetState();
}

class _LanShareSheetState extends State<LanShareSheet> {
  late final LanHtmlServer _server =
      widget.server ?? LanHtmlServer();
  /// 是否拥有服务器所有权（注入的实例不由弹层停止）
  bool get _ownsServer => widget.server == null;
  String? _url;
  String? _error;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _server
        .start(wrapLanSharePage(widget.html, widget.title))
        .then((url) {
      if (mounted) setState(() => _url = url);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = '$e');
    });
  }

  @override
  void dispose() {
    if (_ownsServer) _server.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        decoration: BoxDecoration(
          color: const Color(0xFF1D1E23),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('局域网分享',
                style: ts(16, w: FontWeight.w700, color: Colors.white)),
            const SizedBox(height: 6),
            Text(
              '手机/平板连接同一 WiFi，用相机或扫码 App 扫一扫即可打开本页',
              style: ts(12, color: Colors.white60),
            ),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Icon(LucideIcons.wifiOff, size: 36, color: Colors.white38),
              const SizedBox(height: 10),
              Text(
                '启动失败：$_error',
                key: const ValueKey('lan-share-error'),
                style: ts(13, color: Colors.white70),
              ),
            ] else if (_url == null) ...[
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                ),
              ),
            ] else ...[
              Center(
                child: Container(
                  key: const ValueKey('lan-share-qr'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: QrImageView(
                    data: _url!,
                    size: 216,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Center(
                child: Text(
                  _url!,
                  key: const ValueKey('lan-share-url'),
                  style: ts(13, w: FontWeight.w600,
                      color: Colors.white),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_url != null)
                  TextButton(
                    key: const ValueKey('lan-share-copy'),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _url!));
                      setState(() => _copied = true);
                    },
                    child: Text(_copied ? '已复制' : '复制链接',
                        style: ts(13, color: Colors.white70)),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('关闭', style: ts(13, color: Colors.white70)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RunnerIconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// 激活态（如已收藏）：主题色圆底 + 深色图标
  final bool active;
  const _RunnerIconButton({
    Key? key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      toggled: active ? true : null,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? const Color(0xFF04D99A) : const Color(0x991C1C20),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 20,
            color: active ? const Color(0xFF04231A) : Colors.white,
          ),
        ),
      ),
    );
  }
}

/// 回答正文中内嵌的网页小卡片（render_card 工具）：宽度铺满正文列，
/// 高度随网页内容真实高度自适应（限制在合理区间内，超出则卡片内部滚动）。
/// 顶部显示标题与「全屏」入口，可点击放大查看与交互。
///
/// 优化：规范化后的 HTML 只在卡片源码变化时重新计算；高度变化只调整外层
/// SizedBox，不会重建平台视图，iframe / WebView 状态得以保留。
class InlineHtmlCard extends StatefulWidget {
  final HtmlCard card;
  const InlineHtmlCard(this.card, {Key? key}) : super(key: key);

  @override
  State<InlineHtmlCard> createState() => _InlineHtmlCardState();
}

/// 仍在排队等待加载的网页卡片数量：归零表示当前页面的卡片都已开始加载。
/// 答疑页据此在卡片全部入队后收回列表的预挂载范围，避免长会话一直整段参与布局。
final ValueNotifier<int> htmlCardQueuePending = ValueNotifier<int>(0);

/// 网页卡片的全局串行加载队列：
/// 进入会话页后第一张立即加载（无额外等待），其余卡片按出现顺序每帧放行一张，
/// 既保证点击/进入后马上看到内容，又避免同一帧同时创建多个 WebView/iframe 卡顿。
class _CardLoadQueue {
  static const Duration _gap = Duration(milliseconds: 16);
  static final List<_InlineHtmlCardState> _queue = [];
  static Timer? _timer;

  static void _notify() {
    final n = _queue.length;
    if (htmlCardQueuePending.value != n) htmlCardQueuePending.value = n;
  }

  static void enqueue(_InlineHtmlCardState card) {
    if (_queue.contains(card)) return;
    if (_timer == null && _queue.isEmpty) {
      // 队列空闲：首张立即激活，零延迟
      card._activate();
      _timer = Timer(_gap, _onTick);
      return;
    }
    _queue.add(card);
    _notify();
  }

  static void remove(_InlineHtmlCardState card) {
    _queue.remove(card);
    if (_queue.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
    _notify();
  }

  static void _onTick() {
    _timer = null;
    while (_queue.isNotEmpty) {
      final card = _queue.removeAt(0);
      if (card.mounted && !card._activated) {
        card._activate();
        break;
      }
    }
    _notify();
    if (_queue.isNotEmpty) {
      _timer = Timer(_gap, _onTick);
    }
  }
}

class _InlineHtmlCardState extends State<InlineHtmlCard>
    with AutomaticKeepAliveClientMixin<InlineHtmlCard> {
  /// 卡片高度下限：太扁会看不清内容
  static const double _minHeight = 56;

  /// 折叠时默认最高约一屏（至少 640），绝大多数页面可一次完整显示；
  /// 超过一屏时由底部「展开完整页面」按钮切换到完整高度，不再硬裁内容。
  static const double _expandedMaxHeight = 4000;

  /// 折叠上限：按当前屏幕高度自适应，避免小屏卡片过高、大屏仍被截成一小块
  double get _inlineMaxHeight =>
      MediaQuery.sizeOf(context).height.clamp(640.0, 1600.0);

  String _html = '';
  double? _contentHeight;

  /// 探针上报的真实内容高度（未截断），用于判断是否提供展开入口
  double? _reportedHeight;

  /// 是否已展开到完整内容高度
  bool _expanded = false;

  /// 卡片内容是否已真正开始加载（false 时显示加载动画占位）
  bool _activated = false;

  /// 卡片是否处于可见的页面（隐藏 Tab 内不提前入队加载）
  bool _pageVisible = true;

  /// 常驻保留：滚出屏幕也不销毁 iframe / WebView，
  /// 滚回来直接复用原页面状态，不重新加载。
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageVisible = TickerMode.of(context);
    if (_pageVisible && widget.card.html.trim().isNotEmpty) {
      if (!_activated) _CardLoadQueue.enqueue(this);
    } else if (!_activated) {
      _CardLoadQueue.remove(this);
    }
  }

  @override
  void didUpdateWidget(InlineHtmlCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.card.html != widget.card.html) {
      _contentHeight = null;
      _reportedHeight = null;
      _expanded = false;
      _prepare();
    }
  }

  void _prepare() {
    _html = normalizeHtmlDocument(widget.card.html);
    // 没有 HTML 正文的卡片（纯预览图或纯外链）不需要排队加载网页视图
    if (widget.card.html.trim().isEmpty) _activated = true;
  }

  void _activate() {
    if (!mounted || _activated) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      // 正在构建中（首次挂载即加载）：直接切状态，当前帧就会渲染真实内容
      _activated = true;
    } else {
      setState(() => _activated = true);
    }
  }

  @override
  void dispose() {
    _CardLoadQueue.remove(this);
    super.dispose();
  }

  void _onContentHeight(double raw) {
    if (!mounted) return;
    _reportedHeight = raw;
    _applyHeight();
  }

  void _applyHeight() {
    final raw = _reportedHeight;
    if (raw == null || !mounted) return;
    final maxH = _expanded ? _expandedMaxHeight : _inlineMaxHeight;
    final next = raw.clamp(_minHeight, maxH).toDouble();
    final cur = _contentHeight;
    // 高度变化不足 2px 时忽略，避免内容轻微抖动引起反复布局
    if (cur != null && (cur - next).abs() < 2) return;
    setState(() => _contentHeight = next);
  }

  void _toggleExpanded() {
    setState(() => _expanded = !_expanded);
    _applyHeight();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final card = widget.card;
    final app = AppScope.read(context);
    final hasWeb = _html.trim().isNotEmpty;
    final hasImg = card.image.trim().isNotEmpty;
    final hasUrl = card.url.trim().isNotEmpty;
    final title = card.title.trim().isEmpty ? '网页卡片' : card.title.trim();
    if (!hasWeb && !hasImg && !hasUrl) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 2, right: 2, bottom: 5),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.layoutTemplate,
                    size: 13,
                    color: app.accent.hex,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(12.5, w: FontWeight.w600, color: C.text2),
                    ),
                  ),
                  if (hasWeb)
                    Semantics(
                      button: true,
                      label: '全屏查看卡片',
                      child: GestureDetector(
                        key: const ValueKey('html-card-full'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => showHtmlRunner(
                          context,
                          card.html,
                          title: title,
                          app: app,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            LucideIcons.maximize2,
                            size: 14,
                            color: C.text3,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Container(
              key: const ValueKey('html-inline-card'),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: kCardColdWhite,
                borderRadius: BorderRadius.circular(14),
                // 无边框投影：只用清晰的 1px 冷灰蓝边框勾勒轮廓，扁平干净
                border: Border.all(
                  color: C.dark
                      ? const Color(0xFF343842)
                      : const Color(0xFFD3DCEB),
                  width: 1,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hasImg)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          key: const ValueKey('html-card-preview-image'),
                          height: 176,
                          width: double.infinity,
                          child: card.image.trim().startsWith('data:image')
                              ? DataImage(
                                  card.image.trim(),
                                  width: double.infinity,
                                  height: 176,
                                  placeholderHeight: 176,
                                  fit: BoxFit.cover,
                                  cacheWidth: 1080,
                                )
                              : Image.network(
                                  card.image.trim(),
                                  height: 176,
                                  width: double.infinity,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => ColoredBox(
                                    color: C.field,
                                    child: Center(
                                      child: Icon(
                                        LucideIcons.imageOff,
                                        size: 22,
                                        color: C.text3,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  if (hasUrl)
                    InkWell(
                      key: const ValueKey('html-card-link'),
                      onTap: () {
                        final uri = Uri.tryParse(card.url.trim());
                        if (uri != null &&
                            (uri.scheme == 'http' || uri.scheme == 'https')) {
                          launchUrl(uri, mode: LaunchMode.externalApplication);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        color: C.card,
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.externalLink,
                              size: 15,
                              color: app.accent.hex,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                card.url.trim(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ts(
                                  12.5,
                                  w: FontWeight.w500,
                                  color: C.text2,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '打开',
                              style: ts(
                                12.5,
                                w: FontWeight.w600,
                                color: app.accent.hex,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (hasWeb)
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth.isFinite
                            ? constraints.maxWidth
                            : 360.0;
                        // 内容尚未上报高度前，先按 16:9 占位，避免加载时高度塌陷
                        final fallback = (width * 9 / 16)
                            .clamp(_minHeight, _inlineMaxHeight)
                            .toDouble();
                        final height = _contentHeight ?? fallback;
                        return SizedBox(
                          height: height,
                          child: ColoredBox(
                            color: kCardColdWhite,
                            child: _activated
                                ? buildAdaptiveHtmlView(
                                    _html,
                                    key: const ValueKey('html-card-view'),
                                    onHeight: _onContentHeight,
                                  )
                                : const _CardLoadingPlaceholder(
                                    key: ValueKey('html-card-loading'),
                                  ),
                          ),
                        );
                      },
                    ),
                  // 内容超过默认折叠上限时，提供一键展开/收起，避免网页被截断
                  if (hasWeb &&
                      _reportedHeight != null &&
                      _reportedHeight! > _inlineMaxHeight + 2)
                    Semantics(
                      button: true,
                      label: _expanded ? '收起网页卡片' : '展开完整页面',
                      child: GestureDetector(
                        key: const ValueKey('html-card-expand'),
                        behavior: HitTestBehavior.opaque,
                        onTap: _toggleExpanded,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          color: C.card,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                _expanded ? '收起' : '展开完整页面',
                                style: ts(
                                  12.5,
                                  w: FontWeight.w600,
                                  color: app.accent.hex,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                _expanded
                                    ? LucideIcons.chevronUp
                                    : LucideIcons.chevronDown,
                                size: 14,
                                color: app.accent.hex,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 卡片尚未滚入可视区 / 刚开始加载时显示的转圈占位
class _CardLoadingPlaceholder extends StatelessWidget {
  const _CardLoadingPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF9AA1AC)),
          backgroundColor: Color(0xFFE6E8EC),
        ),
      ),
    );
  }
}

/// 答疑中的 HTML 交互演示卡片：只展示标题与「运行」入口，不暴露源码；
/// 点击整张卡片或右侧按钮即可在应用内直接运行演示。
class HtmlCodeBlock extends StatelessWidget {
  final String code;

  /// 演示标题（render_html 工具传入），为空时显示默认名称
  final String title;

  /// 流式生成中：不显示运行按钮，避免执行未生成完的代码
  final bool typing;
  const HtmlCodeBlock(
    this.code, {
    Key? key,
    this.title = '',
    this.typing = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.read(context);
    final accent = app.accent;
    final label = title.trim().isEmpty ? 'HTML 交互演示' : title.trim();
    final run = typing
        ? null
        : () => showHtmlRunner(context, code, title: label, app: app);

    return Semantics(
      button: !typing,
      label: typing ? label : '运行 $label',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: run,
        child: Container(
          key: const ValueKey('html-run-block'),
          padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
          decoration: BoxDecoration(
            color: C.field,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: C.line2, width: 0.8),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.globe, size: 15, color: accent.hex),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ts(13, w: FontWeight.w600, color: C.text2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (typing)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text('生成中…', style: ts(11.5, color: C.faint)),
                )
              else
                Container(
                  key: const ValueKey('html-run'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: accent.hex,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.play, size: 13, color: accent.ink),
                      const SizedBox(width: 4),
                      Text(
                        '运行',
                        style: ts(12.5, w: FontWeight.w600, color: accent.ink),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
