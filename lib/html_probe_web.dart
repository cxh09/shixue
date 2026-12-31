// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'safe_log.dart';
import 'dart:convert';

import 'dart:html' as html;

import 'package:flutter/widgets.dart';

import 'html_probe.dart';

int _probeSeq = 0;
final Map<String, Completer<HtmlProbeResult>> _pending =
    <String, Completer<HtmlProbeResult>>{};
StreamSubscription<html.MessageEvent>? _sub;

/// Web 端：用离屏 iframe 无头运行 HTML，脚本通过 postMessage 把结果回传。
Widget mountHtmlProbe(Widget child) {
  registerHtmlProbeRunner(_probe);
  return child;
}

Future<HtmlProbeResult> _probe(String htmlSource) {
  final id = 'shixue-probe-${_probeSeq++}';
  final completer = Completer<HtmlProbeResult>();
  _pending[id] = completer;
  _sub ??= html.window.onMessage.listen((e) {
    final data = e.data;
    if (data is! String) return;
    dynamic j;
    try {
      j = jsonDecode(data);
    } catch (_) {
      return;
    }
    if (j is! Map) return;
    final key = j['__shixueHtmlProbe'];
    if (key is! String) return;
    final c = _pending.remove(key);
    if (c == null || c.isCompleted) return;
    c.complete(parseHtmlProbePayload(j['payload']));
  });

  final frame = html.IFrameElement()
    ..style.position = 'fixed'
    ..style.left = '-10000px'
    ..style.top = '0'
    ..style.width = '390px'
    ..style.height = '844px'
    ..style.border = '0'
    ..setAttribute('aria-hidden', 'true')
    ..srcdoc = injectHtmlProbeScript(htmlSource, postMessageId: id);
  html.document.body?.append(frame);

  Timer(const Duration(seconds: 6), () {
    final c = _pending.remove(id);
    if (c != null && !c.isCompleted) {
      c.complete(HtmlProbeResult.failed('页面加载超时'));
    }
    try {
      frame.remove();
    } catch (e) { logIgnored(e); }
  });

  return completer.future.whenComplete(() {
    try {
      frame.remove();
    } catch (e) { logIgnored(e); }
    _pending.remove(id);
  });
}
