
/// 隐藏 WebView / iframe 卡片内的竖向滚动条（内容与交互仍可正常滚动）。
/// 幂等注入，重复调用不会叠加多个样式块。
String injectHideScrollbarCss(String html) {
  const marker = '<!--shixue-no-scrollbar-->';
  if (html.contains(marker)) return html;
  const style =
      '<style>$marker'
      'html,body{scrollbar-width:none!important;-ms-overflow-style:none!important;}'
      '::-webkit-scrollbar{display:none!important;width:0!important;height:0!important;}'
      '</style>';
  final headMatch = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(html);
  if (headMatch != null) {
    return html.replaceRange(headMatch.end, headMatch.end, style);
  }
  return '$style$html';
}

final RegExp _kViewportHeightUnit =
    RegExp(r'100(?:d|s|l)?vh\b', caseSensitive: false);
final RegExp _kStyleBlock =
    RegExp(r'(<style\b[^>]*>)([\s\S]*?)(</style>)', caseSensitive: false);
final RegExp _kStyleAttr =
    RegExp(r'''(\bstyle\s*=\s*)(["'])([\s\S]*?)\2''', caseSensitive: false);

/// 卡片是内联嵌在正文里的，高度由内容决定；但 AI 常给整页布局写
/// `body { min-height: 100vh }`。iframe 的 `vh` 等于 iframe 自身高度，
/// 于是「测到的高度」又反过来撑大页面，每次测量都多出一截 padding，
/// 一路涨到上限并留下大片底部空白。注入探针前把样式里的 `100vh`（含
/// dvh/svh/lvh）改写为 `auto`，只动 `<style>` 与 `style=` 属性，不改正文。
String _neutralizeViewportHeightCss(String html) {
  String fix(String css) =>
      css.replaceAllMapped(_kViewportHeightUnit, (_) => 'auto');
  return html
      .replaceAllMapped(
        _kStyleBlock,
        (m) => '${m[1]}${fix(m[2]!)}${m[3]}',
      )
      .replaceAllMapped(
        _kStyleAttr,
        (m) => '${m[1]}${m[2]}${fix(m[3]!)}${m[2]}',
      );
}

/// 卡片高度探针脚本：注入到卡片 HTML 中，测量页面内容的真实高度并回传给宿主。
///
/// - Web 端：通过 `parent.postMessage('shixue-card-height:<id>:<h>', '*')`；
/// - Android / iOS WebView：优先走 `window.ShixueCard.postMessage(String(h))`。
///
/// 测量只取 `body` 自身的高度（含外边距与溢出滚动区），不读
/// `documentElement.scrollHeight`——后者永远不小于当前视口高度，一旦某次
/// 测得偏高，iframe 把视口撑大后高度就再也降不回来，留下大片空白。
/// 同时注入 `html, body { height: auto; min-height: 0 }` 并补偿由脚本在
/// 运行时写上的 vh 的内联样式，保证内容变短时卡片能跟着缩回。
///
/// 只在高度变化超过 2px 且间隔不少于 120ms 时上报，避免带动画的页面
/// 频繁触发布局变化；同时用 ResizeObserver + 首秒轮询兜底，
/// 覆盖字体加载、脚本绘制、异步内容插入等延迟改变高度的场景。
String injectHeightProbeScript(String html, String id) {
  const marker = '<!--shixue-height-probe-->';
  if (html.contains(marker)) return html;
  final escapedId = id.replaceAll('\\', '\\\\').replaceAll("'", "\\'");
  final script = '''
<script>$marker
(function () {
  var id = '$escapedId';
  var lastH = -1, lastAt = 0, timer = null;
  var fixed = [];
  function isViewportUnit(v) {
    return typeof v === 'string' && /100(d|s|l)?vh/i.test(v);
  }
  function neutralizeInline(el) {
    var s = el && el.style;
    if (!s) return;
    ['height', 'minHeight', 'maxHeight'].forEach(function (k) {
      if (!isViewportUnit(s[k])) return;
      try { s[k] = k === 'maxHeight' ? 'none' : 'auto'; } catch (e) {}
      if (fixed.indexOf(el) < 0) fixed.push(el);
    });
  }
  function measure() {
    var b = document.body;
    if (!b) return 0;
    neutralizeInline(b);
    for (var i = 0; i < fixed.length; i++) neutralizeInline(fixed[i]);
    var cs = window.getComputedStyle(b);
    var mt = (parseFloat(cs.marginTop) || 0) + (parseFloat(cs.marginBottom) || 0);
    var rect = b.getBoundingClientRect();
    var h = rect.height + mt;
    // 浮动/绝对定位子元素等溢出内容也要算进去，但不再把视口高度当内容
    if (b.scrollHeight > h) h = b.scrollHeight;
    return Math.round(h);
  }
  function send(h) {
    if (h <= 0) return;
    if (lastH >= 0 && Math.abs(h - lastH) < 2) return;
    lastH = h;
    try {
      if (window.ShixueCard) {
        window.ShixueCard.postMessage(String(h));
        return;
      }
    } catch (err) {}
    try { parent.postMessage('shixue-card-height:' + id + ':' + h, '*'); } catch (err) {}
  }
  function report() {
    var now = Date.now();
    if (now - lastAt < 120) {
      if (!timer) {
        timer = setTimeout(function () { timer = null; report(); }, 120);
      }
      return;
    }
    lastAt = now;
    neutralizeDom(document);
    send(measure());
  }
  function neutralizeDom(root) {
    try {
      var list = root.querySelectorAll('[style]');
      for (var i = 0; i < list.length; i++) neutralizeInline(list[i]);
    } catch (err) {}
  }
  function start() {
    try {
      var st = document.createElement('style');
      st.textContent = 'html,body{height:auto!important;min-height:0!important;}';
      (document.head || document.documentElement).appendChild(st);
    } catch (err) {}
    neutralizeDom(document);
    report();
    try {
      if (window.ResizeObserver && document.body) {
        new ResizeObserver(report).observe(document.body);
      }
    } catch (err) {}
    var n = 0;
    var t = setInterval(function () {
      neutralizeDom(document);
      report();
      if (++n > 20) clearInterval(t);
    }, 250);
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
  window.addEventListener('load', report);
  // 宿主在卡片从隐藏恢复显示时会发来测量请求，确保隐藏期间测不到的高度能补上
  window.addEventListener('message', function (e) {
    if (e && e.data === 'shixue-card-measure') report();
  });
})();
</script>
''';
  final ready = _neutralizeViewportHeightCss(html);
  final lower = ready.toLowerCase();
  final idx = lower.lastIndexOf('</body>');
  if (idx >= 0) {
    return '${ready.substring(0, idx)}$script${ready.substring(idx)}';
  }
  return '$ready\n$script';
}
