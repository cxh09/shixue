import 'dart:async';
import 'safe_log.dart';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'html_probe_stub.dart'
    if (dart.library.io) 'html_probe_io.dart'
    if (dart.library.html) 'html_probe_web.dart'
    as impl;

/// 一次无头运行 HTML 的自检结果：由隐藏的 WebView / iframe 真实执行页面后收集。
class HtmlProbeResult {
  /// 页面是否成功跑起来并读到了运行数据
  final bool ok;

  /// 未能运行的原因（超时、平台不支持等），ok 为 true 时为空
  final String failure;

  /// 控制台输出与未捕获的脚本错误，格式为 `级别: 内容`
  final List<String> logs;

  /// 页面可见文本的开头片段
  final String textSample;

  /// 页面可见文本长度
  final int textLength;

  /// 可见文本中字面 `\n`（反斜杠 + n）出现的次数：模型把换行写错时会出现
  final int literalEscapes;

  const HtmlProbeResult({
    required this.ok,
    this.failure = '',
    this.logs = const <String>[],
    this.textSample = '',
    this.textLength = 0,
    this.literalEscapes = 0,
  });

  factory HtmlProbeResult.failed(String reason) =>
      HtmlProbeResult(ok: false, failure: reason);

  bool get hasErrorLogs =>
      logs.any((l) => l.startsWith('error:') || l.startsWith('[error]'));

  bool get hasLiteralNewlines => literalEscapes >= 2;

  /// 通过：成功运行、没有报错、也没有满篇的字面 `\n`
  bool get passed =>
      ok && failure.isEmpty && !hasErrorLogs && !hasLiteralNewlines;

  /// 发给模型的运行自检报告：控制台输出、页面文本摘要与结论。
  String describe() {
    if (!ok) {
      return '运行自检报告：未能完成（${failure.isEmpty ? '未知原因' : failure}）。';
    }
    final b = StringBuffer('运行自检报告（已用隐藏浏览器真实运行提交的 HTML）：\n');
    b.writeln('- 状态：已运行');
    if (logs.isEmpty) {
      b.writeln('- 控制台：无输出、无报错');
    } else {
      b.writeln('- 控制台（${logs.length} 条）：');
      for (final l in logs.take(24)) {
        b.writeln('  · $l');
      }
    }
    final sample = textSample.replaceAll('\n', ' ').trim();
    b.writeln(
      '- 页面可见文本：$textLength 字${sample.isEmpty ? '（为空）' : '，开头："$sample"'}',
    );
    if (literalEscapes > 0) {
      b.writeln(
        '- 警告：页面文本中出现 $literalEscapes 处字面 "\\n" 字符（反斜杠与 n），'
        '说明 HTML 里的换行被写成了转义文本，需要改成真实换行或合适的 HTML 标签',
      );
    }
    b.write(passed ? '- 结论：通过，控制台无报错、页面文本正常' : '- 结论：存在问题，请修正后重新调用工具');
    return b.toString();
  }
}

typedef HtmlProbeRunner = Future<HtmlProbeResult> Function(String html);

/// 测试注入点：设置后替代真实平台探测（无需 WebView 环境即可验证自检流程）
HtmlProbeRunner? debugHtmlProbeRunner;

HtmlProbeRunner? _runner;

/// 由挂载的探测宿主（WebView / iframe）注册，应用退出时传 null 注销。
void registerHtmlProbeRunner(HtmlProbeRunner? runner) {
  _runner = runner;
}

/// 仅当当前注册的仍是同一个运行时才注销，避免旧宿主卸载时清掉新宿主。
void unregisterHtmlProbeRunner(HtmlProbeRunner runner) {
  if (identical(_runner, runner)) _runner = null;
}

/// 在隐藏的浏览器环境中运行一段 HTML 并返回自检结果；
/// 当前平台不支持（如单元测试环境）时返回 null，调用方跳过自检即可。
Future<HtmlProbeResult?> runHtmlProbe(String html) async {
  final runner = debugHtmlProbeRunner ?? _runner;
  if (runner == null || html.trim().isEmpty) return null;
  try {
    return await runner(html).timeout(
      const Duration(seconds: 7),
      onTimeout: () => HtmlProbeResult.failed('页面加载超时'),
    );
  } catch (_) {
    return null;
  }
}

/// 在应用根部挂载隐藏探测容器：Android / iOS 为离屏 WebView，Web 端无需额外组件。
Widget mountHtmlProbe(Widget child) => impl.mountHtmlProbe(child);

/// 注入 HTML 的自检脚本：拦截 console / 脚本报错 / 未处理的 Promise 异常，
/// 并暴露 window.__shixueProbeRead() 读取日志与页面文本。
const String _probeHook = r'''
<script>
(function(){
  try {
    var logs = [];
    var count = 0;
    function fmt(x){
      try {
        if (typeof x === 'string') return x;
        if (x instanceof Error) return x.message;
        return JSON.stringify(x);
      } catch (e) { return String(x); }
    }
    function push(level, args){
      try {
        count++;
        if (count > 40) return;
        logs.push(level + ': ' + Array.prototype.slice.call(args).map(fmt).join(' '));
      } catch (e) { logIgnored(e); }
    }
    ['log','info','warn','error'].forEach(function(k){
      var orig = console[k];
      console[k] = function(){
        push(k, arguments);
        try { orig.apply(console, arguments); } catch (e) { logIgnored(e); }
      };
    });
    window.addEventListener('error', function(e){
      var msg = (e && e.message) ? e.message : '未知脚本错误';
      var where = (e && e.lineno) ? ('（行 ' + e.lineno + '）') : '';
      push('error', ['脚本错误：' + msg + where]);
    });
    window.addEventListener('unhandledrejection', function(e){
      var r = e && e.reason;
      var msg = (r && r.message) ? r.message : String(r);
      push('error', ['未处理的 Promise 异常：' + msg]);
    });
    window.__shixueProbeLogs = logs;
    window.__shixueProbeRead = function(){
      try {
        var text = document.body ? (document.body.innerText || '') : '';
        var trimmed = text.replace(/^\s+|\s+$/g, '');
        var lit = (trimmed.match(/\\n/g) || []).length;
        return JSON.stringify({
          logs: logs.slice(0, 40),
          textLength: trimmed.length,
          sample: trimmed.slice(0, 180),
          literalEscapes: lit
        });
      } catch (e) {
        return JSON.stringify({logs: ['error: 读取页面失败：' + e], textLength: 0, sample: '', literalEscapes: 0});
      }
    };
  } catch (e) { logIgnored(e); }
})();
</script>
''';

/// 把自检脚本插到 HTML 的 head 内（无 head 时放在最前），
/// [postMessageId] 非空时再追加一段脚本：页面加载后把结果 postMessage 给父页面（Web 端用）。
String injectHtmlProbeScript(String html, {String? postMessageId}) {
  var hook = _probeHook;
  if (postMessageId != null && postMessageId.isNotEmpty) {
    final safeId = postMessageId.replaceAll("'", '');
    hook =
        '$hook\n<script>\n(function(){\n'
        '  function send(){\n'
        '    try {\n'
        '      var raw = (window.__shixueProbeRead ? window.__shixueProbeRead() : "");\n'
        '      parent.postMessage(JSON.stringify({__shixueHtmlProbe: \'$safeId\', payload: raw}), "*");\n'
        '    } catch (e) { logIgnored(e); }\n'
        '  }\n'
        '  if (document.readyState === "complete") { setTimeout(send, 900); }\n'
        '  else { window.addEventListener("load", function(){ setTimeout(send, 900); }); }\n'
        '  setTimeout(send, 2600);\n'
        '})();\n</script>';
  }
  final head = RegExp(r'<head[^>]*>', caseSensitive: false).firstMatch(html);
  if (head != null) return html.replaceRange(head.end, head.end, hook);
  final htmlTag = RegExp(r'<html[^>]*>', caseSensitive: false).firstMatch(html);
  if (htmlTag != null) return html.replaceRange(htmlTag.end, htmlTag.end, hook);
  return '$hook$html';
}

/// 解析自检脚本回报的 JSON（兼容 WebView 返回的被引号包裹的字符串）。
HtmlProbeResult parseHtmlProbePayload(Object? raw) {
  dynamic v = raw;
  for (var i = 0; i < 3 && v is String; i++) {
    final t = v.trim();
    if (t.isEmpty) return HtmlProbeResult.failed('未读取到页面运行数据');
    if (!(t.startsWith('{') || t.startsWith('"') || t.startsWith('['))) break;
    try {
      v = jsonDecode(t);
    } catch (_) {
      break;
    }
  }
  if (v is! Map) return HtmlProbeResult.failed('运行数据格式异常');
  final logs = <String>[];
  final rawLogs = v['logs'];
  if (rawLogs is List) {
    for (final e in rawLogs) {
      final s = (e ?? '').toString().trim();
      if (s.isNotEmpty) logs.add(s);
    }
  }
  int asInt(dynamic x) => x is num ? x.toInt() : 0;
  return HtmlProbeResult(
    ok: true,
    logs: logs,
    textSample: (v['sample'] ?? '').toString(),
    textLength: asInt(v['textLength']),
    literalEscapes: asInt(v['literalEscapes']),
  );
}
