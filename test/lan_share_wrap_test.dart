import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_runner.dart';

/// 局域网分享页面包装：扫码打开的页面与应用内全屏运行页观感一致
/// （深色背景 + 圆形按钮深色标题栏 + 8px 边距的 12px 圆角内容区），
/// 且原 HTML 通过 iframe srcdoc 独立渲染，不被外壳 CSS 覆盖。
void main() {
  const doc = '<!DOCTYPE html>\n<html lang="zh-CN">\n<head>\n'
      '<meta charset="utf-8">\n<style>body{background:#F5F7FA;}</style>\n</head>\n'
      '<body>\n<h1>你好</h1>\n</body>\n</html>';

  test('wrapLanSharePage：注入深色外壳、圆形按钮标题栏与 iframe 内容区', () {
    final out = wrapLanSharePage(doc, '单调性表格');
    expect(out, contains('id="lan-share-chrome"'));
    expect(out, contains('background:#0A0A0C'));
    expect(out, contains('border-radius:12px'));
    expect(out, contains('class="shixue-btn"'));
    expect(out, contains('<iframe id="shixue-frame"'));
    expect(out, contains('<title>单调性表格</title>'));
    expect(out.indexOf('lan-share-chrome'), lessThan(out.indexOf('</html>')));
  });

  test('wrapLanSharePage：原 HTML 样式完整保留在 srcdoc 中，不覆盖 body 背景', () {
    final out = wrapLanSharePage(doc, '单调性表格');
    expect(out, isNot(contains('background:#FFFFFF!important')));
    expect(out, isNot(contains('body::before')));
    expect(out, contains('&lt;style&gt;body{background:#F5F7FA;}&lt;/style&gt;'));
    expect(out, contains('&lt;h1&gt;你好&lt;/h1&gt;'));
    // 与 App 内 WebView 一致，注入隐藏滚动条样式
    expect(out, contains('shixue-no-scrollbar'));
  });

  test('wrapLanSharePage：标题中的特殊字符做 HTML 转义', () {
    final out = wrapLanSharePage(doc, 'a"b<c>&d');
    expect(out, contains('data-app-title="a&quot;b&lt;c&gt;&amp;d"'));
    expect(out, contains('<title>a&quot;b&lt;c&gt;&amp;d</title>'));
    final out2 = wrapLanSharePage(out, '第二个');
    expect(identical(out2, out), isTrue);
    expect(
        RegExp(r'data-app-title="').allMatches(out2).length, 1);
    expect(
        RegExp('lan-share-chrome').allMatches(out2).length, 1);
  });

  test('wrapLanSharePage：空标题时显示默认标题，保留 iframe 内容区', () {
    final out = wrapLanSharePage(doc, '  ');
    expect(out, contains('data-app-title="运行 HTML"'));
    expect(out, contains('<iframe id="shixue-frame"'));
    expect(out, contains('padding:0 8px 8px'));
  });
}
