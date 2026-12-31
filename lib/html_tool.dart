import 'dart:convert';

import 'safe_log.dart';
/// `render_html` 工具参数：AI 通过 function call 输出标题与 HTML 源码。
class HtmlToolArgs {
  final String title;
  final String html;

  const HtmlToolArgs(this.title, this.html);

  static const HtmlToolArgs empty = HtmlToolArgs('', '');

  /// 解析工具参数。
  ///
  /// [raw] 可以是完整 JSON，也可以是流式生成中的部分 JSON 片段：
  /// 字符串未闭合时返回已生成的可见部分，便于界面实时预览。
  static HtmlToolArgs parse(String raw) {
    final src = raw.trim();
    if (src.isEmpty) return empty;
    try {
      final j = jsonDecode(src);
      if (j is Map) {
        return HtmlToolArgs(
          (j['title'] ?? '').toString(),
          (j['html'] ?? '').toString(),
        );
      }
    } catch (e) { logIgnored(e); }
    return HtmlToolArgs(
      _partialString(src, 'title') ?? '',
      _partialString(src, 'html') ?? '',
    );
  }

  static String? _partialString(String src, String key) =>
      readJsonStringField(src, key);
}

/// 读取 JSON 对象中指定字符串字段（[raw] 允许是流式未闭合的片段）。
String? readJsonStringField(String src, String key) {
  final re = RegExp('"' + RegExp.escape(key) + r'"\s*:\s*"');
  final m = re.firstMatch(src);
  if (m == null) return null;
  return readJsonStringAt(src, m.end).$1;
}

/// `render_card` 工具参数：AI 在回答正文中指定位置插入的网页小卡片。
///
/// 卡片尺寸不再由模型指定：宽度铺满正文列，高度由页面内容自动适配。
/// 模型即使仍传入 ratio / aspect 等字段也会被忽略，避免旧习惯影响排版。
class CardToolArgs {
  final String title;
  final String html;

  /// 预览图（URL 或 dataURL）
  final String image;

  /// 外部内容链接（http/https）
  final String url;

  const CardToolArgs(this.title, this.html, {this.image = '', this.url = ''});

  static const CardToolArgs empty = CardToolArgs('', '');

  bool get hasContent =>
      html.trim().isNotEmpty ||
      image.trim().isNotEmpty ||
      url.trim().isNotEmpty;

  static String _field(Map j, String k1, [String? k2]) {
    final v = j[k1] ?? (k2 != null ? j[k2] : null);
    return (v ?? '').toString();
  }

  /// 解析工具参数，兼容完整 JSON 与流式生成中的片段。
  static CardToolArgs parse(String raw) {
    final src = raw.trim();
    if (src.isEmpty) return empty;
    try {
      final j = jsonDecode(src);
      if (j is Map) {
        return CardToolArgs(
          _field(j, 'title'),
          _field(j, 'html'),
          image: _field(j, 'image', 'previewImage'),
          url: _field(j, 'url', 'link'),
        );
      }
    } catch (e) { logIgnored(e); }
    return CardToolArgs(
      readJsonStringField(src, 'title') ?? '',
      readJsonStringField(src, 'html') ?? '',
      image: readJsonStringField(src, 'image') ?? '',
      url: readJsonStringField(src, 'url') ?? '',
    );
  }
}

/// 从 [start]（字符串内容起点）读取 JSON 字符串并解码转义。
///
/// 返回 (已解析文本, 结束位置)：已闭合时 end 指向结束引号之后；
/// 流式未闭合或转义残缺时 end 为 src.length，并返回已解析出的部分。
(String, int) readJsonStringAt(String src, int start) {
  final out = StringBuffer();
  var i = start;
  while (i < src.length) {
    final code = src.codeUnitAt(i);
    if (code == 0x22) {
      return (out.toString(), i + 1); // 结束引号
    }
    if (code != 0x5C) {
      out.writeCharCode(code);
      i++;
      continue;
    }
    // 反斜杠转义
    if (i + 1 >= src.length) break;
    final e = src[i + 1];
    switch (e) {
      case 'n':
        out.write('\n');
        i += 2;
        break;
      case 'r':
        out.write('\r');
        i += 2;
        break;
      case 't':
        out.write('\t');
        i += 2;
        break;
      case 'b':
        out.write('\b');
        i += 2;
        break;
      case 'f':
        out.write('\f');
        i += 2;
        break;
      case '"':
        out.write('"');
        i += 2;
        break;
      case '\\':
        out.write('\\');
        i += 2;
        break;
      case '/':
        out.write('/');
        i += 2;
        break;
      case 'u':
        if (i + 6 > src.length) return (out.toString(), src.length);
        final hex = src.substring(i + 2, i + 6);
        final unit = int.tryParse(hex, radix: 16);
        if (unit == null) return (out.toString(), src.length);
        // 合并 UTF-16 代理对（如 emoji）
        if (unit >= 0xD800 &&
            unit <= 0xDBFF &&
            i + 12 <= src.length &&
            src[i + 6] == '\\' &&
            src[i + 7] == 'u') {
          final low = int.tryParse(src.substring(i + 8, i + 12), radix: 16);
          if (low != null && low >= 0xDC00 && low <= 0xDFFF) {
            out.writeCharCode(
              0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00),
            );
            i += 12;
            continue;
          }
        }
        out.writeCharCode(unit);
        i += 6;
        break;
      default:
        out.write(e);
        i += 2;
    }
  }
  return (out.toString(), src.length);
}
