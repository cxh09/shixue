import 'dart:convert';

import 'safe_log.dart';
import 'html_tool.dart';
import 'models.dart';

/// 从正文兜底识别出的提问：清理后的正文 + 提问参数。
class AskInlineResult {
  final String text;
  final AskUserArgs ask;

  const AskInlineResult(this.text, this.ask);
}

/// `ask_user` 工具参数：AI 向用户提出的问题与可选项。
class AskUserArgs {
  final String question;
  final List<String> options;
  final bool multi;
  final List<AskItem> items;

  const AskUserArgs(
    this.question,
    this.options, {
    this.multi = false,
    this.items = const <AskItem>[],
  });

  static const AskUserArgs empty = AskUserArgs('', <String>[]);

  /// 完整问题列表：优先取 questions 数组解析出的 items，否则回退到单 question/options
  List<AskItem> get resolvedItems {
    if (items.isNotEmpty) return items;
    if (question.trim().isEmpty) return const <AskItem>[];
    return [AskItem(question, multi: multi, options: options)];
  }

  static List<String> _parseOptions(dynamic raw, [int max = 4]) {
    final out = <String>[];
    if (raw is List) {
      for (final e in raw) {
        if (out.length >= max) break;
        final t = (e ?? '').toString().trim();
        if (t.isNotEmpty) out.add(t);
      }
    }
    return out;
  }

  static bool _isMulti(Map m, [bool fallback = false]) {
    if (m['multi'] is bool) return m['multi'] as bool;
    if (m['multiple'] is bool) return m['multiple'] as bool;
    final t = (m['type'] ?? m['mode'] ?? '').toString().toLowerCase();
    if (t == 'multi' || t == 'multiple' || t == 'checkbox') return true;
    if (t == 'single' || t == 'radio') return false;
    return fallback;
  }

  /// 兜底解析：模型偶尔不调用 ask_user，而是把「【向用户提问】问题（选项：A、B）」
  /// 直接写进正文。这里把这段文字识别出来，转成真正的提问参数并从正文中移除，
  /// 避免同一句话既显示在正文里、又显示成提问卡片。识别不到时原样返回。
  static AskInlineResult extractFromText(String text) {
    final matches = RegExp(r'【\s*向用户提问\s*】').allMatches(text);
    if (matches.isEmpty) return AskInlineResult(text, empty);
    final m = matches.last;
    final before = text.substring(0, m.start).trimRight();
    final rest = text.substring(m.end).trim();
    if (rest.isEmpty) return AskInlineResult(text, empty);
    var question = rest;
    final options = <String>[];
    final om = RegExp(r'[（(]?\s*选项\s*[:：]\s*').firstMatch(rest);
    if (om != null) {
      question = rest.substring(0, om.start).trim();
      final rawMatch = om.group(0) ?? '';
      var raw = rest.substring(om.end).trim();
      // 仅当选项整体被括号包住时，去掉外层闭合括号
      if (rawMatch.contains('（') && raw.endsWith('）')) {
        raw = raw.substring(0, raw.length - 1).trim();
      } else if (rawMatch.contains('(') && raw.endsWith(')')) {
        raw = raw.substring(0, raw.length - 1).trim();
      }
      var parts = raw.split(RegExp(r'[、;；]'));
      // 没有顿号时，纯英文逗号分隔（且选项里不含括号）也按逗号拆
      if (parts.length == 1 &&
          raw.contains(',') &&
          !raw.contains('(') &&
          !raw.contains('（')) {
        parts = raw.split(',');
      }
      for (final part in parts) {
        if (options.length >= 4) break;
        var o = part.trim();
        // 去掉常见列表前缀符号
        o = o.replaceFirst(RegExp(r'^[·•\-*]\s*'), '').trim();
        if (o.isNotEmpty) options.add(o);
      }
    }
    if (question.isEmpty) return AskInlineResult(text, empty);
    return AskInlineResult(before, AskUserArgs(question, options));
  }

  /// 解析工具参数，兼容完整 JSON 与流式生成中的截断片段。
  static AskUserArgs parse(String raw) {
    final src = raw.trim();
    if (src.isEmpty) return empty;
    try {
      final j = jsonDecode(src);
      if (j is Map) {
        if (j['questions'] is List) {
          final items = <AskItem>[];
          for (final e in (j['questions'] as List)) {
            if (e is! Map) continue;
            final t = (e['question'] ?? e['text'] ?? '').toString().trim();
            if (t.isEmpty) continue;
            final opts = _parseOptions(e['options'], 5);
            final m = _isMulti(e, _isMulti(j, false));
            items.add(AskItem(t, multi: m, options: opts));
            if (items.length >= 6) break;
          }
          if (items.isNotEmpty) {
            return AskUserArgs(
              items.first.text,
              items.first.options,
              multi: items.first.multi,
              items: items,
            );
          }
        }
        final q = (j['question'] ?? '').toString().trim();
        final opts = _parseOptions(j['options']);
        final m = _isMulti(j, false);
        return AskUserArgs(q, opts, multi: m);
      }
    } catch (e) { logIgnored(e); }
    // 流式片段：字符串可能未闭合，逐个读取已生成的问题与选项
    final q = (readJsonStringField(src, 'question') ?? '').trim();
    final opts = <String>[];
    final m = RegExp(r'"options"\s*:\s*\[').firstMatch(src);
    if (m != null) {
      var i = m.end;
      while (i < src.length && opts.length < 4) {
        while (i < src.length && ', \t\r\n'.contains(src[i])) {
          i++;
        }
        if (i >= src.length || src[i] != '"') break;
        final (text, end) = readJsonStringAt(src, i + 1);
        final t = text.trim();
        if (t.isNotEmpty) opts.add(t);
        if (end >= src.length) break;
        i = end; // 指向结束引号之后
      }
    }
    return AskUserArgs(q, opts);
  }
}
