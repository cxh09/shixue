import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/html_height_script.dart';

void main() {
  test('卡片 HTML 注入隐藏滚动条样式且幂等，并与高度探针兼容', () {
    const raw = '<!DOCTYPE html><html><head><title>x</title></head><body style="height:100vh">内容</body></html>';
    final out = injectHideScrollbarCss(raw);
    expect(out, contains('::-webkit-scrollbar{display:none!important;'));
    expect(out, contains('scrollbar-width:none!important;'));
    expect(injectHideScrollbarCss(out), out);
    final withProbe = injectHeightProbeScript(out, 'card-1');
    expect(withProbe, contains('::-webkit-scrollbar'));
    expect(withProbe, contains('shixue-height-probe'));

    final ioSrc = File('lib/html_view_io.dart').readAsStringSync();
    expect(ioSrc, contains('setVerticalScrollBarEnabled(false)'));
    final webSrc = File('lib/html_view_web.dart').readAsStringSync();
    expect(webSrc, contains('injectHideScrollbarCss(widget.htmlSource)'));
  });
}
