import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

import 'html_runner.dart';
import 'theme.dart';
import 'widgets.dart';

/* 统一 Markdown 渲染组件：
 * 用于 AI 讲题 / 自主答疑气泡、批改报告、每日一题等所有内容文本，
 * 深色 / 浅色主题与 5 种强调色自动适配；流式输出时可在末尾追加光标。
 */
class MdText extends StatefulWidget {
  final String data;
  final double size;
  final Color? color;
  final double height;
  final FontWeight weight;

  /// 卡片内紧凑模式：更小的段间距与标题字号
  final bool dense;

  /// 流式输出中：在文本末尾追加闪烁光标
  final bool typing;

  /// 是否支持长按选择文字
  final bool selectable;

  const MdText(
    this.data, {
    Key? key,
    this.size = 14,
    this.color,
    this.height = 1.7,
    this.weight = FontWeight.w400,
    this.dense = false,
    this.typing = false,
    this.selectable = false,
  }) : super(key: key);

  @override
  State<MdText> createState() => _MdTextState();
}

class _MdTextState extends State<MdText> {
  Timer? _caretTimer;
  bool _caretVisible = true;

  /// 预处理结果缓存：父级（如流式刷新）重建时原文通常没变，
  /// 避免每次都全文扫描 LaTeX 占位符。
  String? _preText;
  String? _preOut;

  /// 样式表缓存：MarkdownBody 会按 styleSheet 是否同一实例判断要不要重新解析，
  /// 每次重建都新建样式表会导致历史消息的 Markdown 被反复全文解析。
  String? _sheetKey;
  MarkdownStyleSheet? _sheetOut;

  @override
  void initState() {
    super.initState();
    if (widget.typing) _startCaret();
  }

  @override
  void didUpdateWidget(covariant MdText old) {
    super.didUpdateWidget(old);
    if (widget.typing && _caretTimer == null) {
      _startCaret();
    } else if (!widget.typing && _caretTimer != null) {
      _caretTimer!.cancel();
      _caretTimer = null;
      _caretVisible = true;
    }
  }

  /// 光标按 550ms 周期明灭即可。之前用 Ticker 会每帧都唤醒引擎执行整套
  /// 帧管线（流式输出期间 60fps 空转），空闲的帧也占着主线程，导致掉帧；
  /// 改用定时器后只在真正需要刷新光标字符时触发一次重建。
  void _startCaret() {
    _caretVisible = true;
    _caretTimer = Timer.periodic(const Duration(milliseconds: 550), (_) {
      if (!mounted) return;
      setState(() => _caretVisible = !_caretVisible);
    });
  }

  @override
  void dispose() {
    _caretTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    if (data.trim().isEmpty) return const SizedBox.shrink();
    final accent = AppScope.read(context).accent;
    // 光标以 ▌ 字符拼在文本末尾，位置天然跟随最后一行；typing 时按 ticker 明灭。
    final text = widget.typing ? '$data${_caretVisible ? '▌' : ' '}' : data;
    if (!identical(text, _preText) && text != _preText) {
      _preText = text;
      _preOut = preprocessMathMarkdown(text);
    }
    final sheetKey =
        '${accent.key}|${C.dark}|${widget.size}|${widget.color}|'
        '${widget.height}|${widget.weight}|${widget.dense}';
    if (sheetKey != _sheetKey) {
      _sheetKey = sheetKey;
      _sheetOut = _sheet(accent, widget);
    }
    return MarkdownBody(
      data: _preOut ?? text,
      selectable: widget.selectable,
      softLineBreak: true,
      shrinkWrap: true,
      fitContent: true,
      inlineSyntaxes: [_MathInlineSyntax()],
      builders: {
        'pre': _CodeBlockBuilder(widget),
        'xmath': _MathBuilder(widget, accent),
      },
      bulletBuilder: _bulletBuilder,
      styleSheet: _sheetOut!,
    );
  }

  /// 列表符号（尤其两位数编号如 `10.`）不换行：默认 bullet Text 在窄符号列里
  /// 会自动折成两行，导致编号与正文错位；这里固定单行并在列内右对齐/居中。
  Widget _bulletBuilder(int index, BulletStyle style) {
    final sheet = _sheetOut!;
    final isUl = style == BulletStyle.unorderedList;
    return Padding(
      padding: sheet.listBulletPadding!,
      child: Text(
        isUl ? '•' : '${index + 1}.',
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        textAlign: isUl ? TextAlign.center : TextAlign.right,
        style: sheet.listBullet,
      ),
    );
  }

  MarkdownStyleSheet _sheet(Accent accent, MdText w) {
    final size = w.size;
    final height = w.height;
    final base = ts(size, w: w.weight, color: w.color ?? C.body, h: height);
    final headBase = w.dense ? size - 0.5 : size;
    final gap = w.dense ? 6.0 : 9.0;
    final small = size - 0.5;
    return MarkdownStyleSheet(
      p: base,
      pPadding: EdgeInsets.zero,
      a: ts(
        size,
        color: accent.hex,
        h: height,
      ).copyWith(decoration: TextDecoration.underline),
      em: const TextStyle(fontStyle: FontStyle.italic),
      strong: TextStyle(fontWeight: FontWeight.w700, color: C.strong),
      del: const TextStyle(decoration: TextDecoration.lineThrough),
      code: TextStyle(
        fontFamily: 'monospace',
        fontSize: size * 0.9,
        color: C.codeText,
        backgroundColor: C.fill2,
        height: 1.4,
      ),
      h1: ts(headBase + 4.5, w: FontWeight.w700, color: C.strong, h: 1.35),
      h2: ts(headBase + 3, w: FontWeight.w700, color: C.strong, h: 1.35),
      h3: ts(headBase + 1.5, w: FontWeight.w700, color: C.strong, h: 1.4),
      h4: ts(headBase + 0.5, w: FontWeight.w700, color: C.strong, h: 1.45),
      h5: ts(headBase, w: FontWeight.w700, color: C.strong, h: 1.45),
      h6: ts(headBase, w: FontWeight.w600, color: C.text2, h: 1.45),
      h1Padding: EdgeInsets.zero,
      h2Padding: EdgeInsets.zero,
      h3Padding: EdgeInsets.zero,
      h4Padding: EdgeInsets.zero,
      h5Padding: EdgeInsets.zero,
      h6Padding: EdgeInsets.zero,
      blockquote: ts(size, color: C.text2, h: height),
      blockquotePadding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      blockquoteDecoration: BoxDecoration(
        color: Color.alphaBlend(accent.a(C.dark ? 0.10 : 0.07), C.fill),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent.a(C.dark ? 0.22 : 0.18), width: 0.8),
      ),
      img: base,
      checkbox: base,
      blockSpacing: gap,
      listIndent: 22,
      listBullet: base,
      listBulletPadding: const EdgeInsets.only(right: 3),
      tableHead: ts(small, w: FontWeight.w700, color: C.strong, h: 1.4),
      tableBody: ts(small, color: w.color ?? C.body, h: 1.5),
      tableHeadAlign: TextAlign.left,
      tableBorder: TableBorder.all(
        color: C.line2,
        width: 0.8,
        borderRadius: BorderRadius.circular(8),
      ),
      tableColumnWidth: const FlexColumnWidth(),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      tableCellsDecoration: const BoxDecoration(),
      // 代码块容器统一由 _CodeBlockBuilder 绘制（普通代码 / HTML 运行卡片各自适配）
      codeblockPadding: EdgeInsets.zero,
      codeblockDecoration: const BoxDecoration(),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: C.line2, width: 1)),
      ),
    );
  }
}

/// 代码块：自动换行，使用独立文字样式，
/// 避免 flutter_markdown 将行内 code 的底色继承到整段代码块。
class _CodeBlockBuilder extends MarkdownElementBuilder {
  final MdText source;
  _CodeBlockBuilder(this.source);

  // 当前代码块的语言标识（由围栏 ```xxx 的 code.language-xxx 解析）
  String _language = '';

  @override
  void visitElementBefore(md.Element element) {
    _language = '';
    final children = element.children;
    if (element.tag == 'pre' && children != null && children.isNotEmpty) {
      final first = children.first;
      if (first is md.Element) {
        final cls = first.attributes['class'] ?? '';
        final m = RegExp(r'language-([A-Za-z0-9_+-]+)').firstMatch(cls);
        _language = (m?.group(1) ?? '').toLowerCase();
      }
    }
  }

  @override
  Widget? visitText(dynamic text, TextStyle? preferredStyle) {
    final raw = text.text as String? ?? '';
    final code = raw.replaceAll(RegExp(r'\n$'), '');
    // ```html / ```htm 代码块：渲染为可在应用内直接运行的 HTML 项目卡片
    if (_language == 'html' || _language == 'htm') {
      return HtmlCodeBlock(code, typing: source.typing);
    }
    // 自动换行而不是横向滚动：长代码也能完整看到，同时不抢对话区的侧边栏滑动手势
    return Container(
      decoration: BoxDecoration(
        color: C.field,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: C.line2, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.all(10),
      child: Text(
        code,
        softWrap: true,
        style: ts(
          source.size * 0.9,
          color: C.codeText,
          h: 1.45,
        ).copyWith(fontFamily: 'monospace'),
      ),
    );
  }
}

/* ============================================================
 * LaTeX 数学公式渲染
 * Markdown 本身不支持 $...$/$$...$$。这里在交给 MarkdownBody 之前，
 * 把公式抽取为私有区占位 token（十六进制编码），再由自定义内联语法
 * 与 builder 渲染成 flutter_math_fork 的 Math 组件；代码块 / 行内代码
 * 内的 $ 原样保留。
 * ============================================================ */
const String kMathTokenStart = '\uE000';
const String kMathTokenEnd = '\uE001';

String _hexEncode(String s) {
  final b = utf8.encode(s);
  final sb = StringBuffer();
  for (final x in b) {
    sb.write(x.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

String _hexDecode(String hex) {
  final bytes = <int>[];
  for (var i = 0; i + 1 < hex.length; i += 2) {
    bytes.add(int.parse(hex.substring(i, i + 2), radix: 16));
  }
  return utf8.decode(bytes);
}

String _mathToken(String tex, {required bool display}) {
  final clean = display
      ? tex.trim()
      : tex.replaceAll(RegExp(r'\s+'), ' ').trim();
  return '$kMathTokenStart${display ? 'b' : 'i'}.${_hexEncode(clean)}$kMathTokenEnd';
}

/// 找到行内代码结束的反引号串（长度与开头一致）
int _findBacktickClose(String src, int from, String ticks) {
  var i = from;
  while (i < src.length) {
    final idx = src.indexOf('`', i);
    if (idx == -1) return -1;
    var k = idx;
    while (k < src.length && src[k] == '`') k++;
    if (k - idx == ticks.length) return idx;
    i = k;
  }
  return -1;
}

int _findDisplayClose(String src, int from) {
  var i = from;
  while (i + 1 < src.length) {
    if (src[i] == '\\') {
      i += 2;
      continue;
    }
    if (src[i] == '\$' && src[i + 1] == '\$') return i;
    i++;
  }
  return -1;
}

int _findInlineDollarClose(String src, int from) {
  final n = src.length;
  if (from >= n) return -1;
  if (src[from].trim().isEmpty) return -1;
  var j = from;
  while (j < n) {
    final ch = src[j];
    if (ch == '\\') {
      j += 2;
      continue;
    }
    if (ch == '\n') {
      // 允许行内公式跨一个软换行，但空行视为段落结束
      var k = j + 1;
      while (k < n && (src[k] == ' ' || src[k] == '\t')) k++;
      if (k < n && src[k] == '\n') return -1;
    }
    if (ch == '\$') {
      final content = src.substring(from, j);
      if (content.isEmpty) return -1;
      if (content.trimRight().isEmpty) return -1;
      if (content.endsWith(' ') ||
          content.endsWith('\t') ||
          content.endsWith('\n'))
        return -1;
      if (j + 1 < n &&
          RegExp(r'\d').hasMatch(src[j + 1]) &&
          content.trim().length <= 3) {
        return -1;
      }
      if (content.length > 400) return -1;
      return j;
    }
    j++;
  }
  return -1;
}

int _findTexClose(String src, int from, String close) {
  var i = from;
  while (i + 1 < src.length) {
    if (src[i] == '\\' && i + 1 < src.length) {
      if (src.startsWith(close, i)) return i;
      i += 2;
      continue;
    }
    i++;
  }
  return -1;
}

/// 将文本中的 LaTeX 公式转换为内部占位 token（供 MarkdownBody 使用）
String preprocessMathMarkdown(String src) {
  final out = StringBuffer();
  var i = 0;
  final n = src.length;
  var inFence = false;
  var fenceMark = '';

  while (i < n) {
    // 行首：围栏代码块开关
    if (i == 0 || src.codeUnitAt(i - 1) == 0x0A) {
      var j = i;
      var indent = 0;
      while (j < n && (src[j] == ' ' || src[j] == '\t')) {
        indent++;
        j++;
      }
      if (indent <= 3 && j < n && (src[j] == '`' || src[j] == '~')) {
        final ch = src[j];
        var k = j;
        while (k < n && src[k] == ch) k++;
        final len = k - j;
        if (len >= 3) {
          var lineEnd = src.indexOf('\n', k);
          if (lineEnd == -1) lineEnd = n;
          final line = src.substring(i, lineEnd);
          if (!inFence) {
            inFence = true;
            fenceMark = ch * len;
            out.write(line);
            i = lineEnd;
            continue;
          } else if (ch == fenceMark[0] &&
              len >= fenceMark.length &&
              line.trim().replaceAll(RegExp(r'^[`~]+'), '').trim().isEmpty) {
            inFence = false;
            fenceMark = '';
            out.write(line);
            i = lineEnd;
            continue;
          }
        }
      }
    }
    if (inFence) {
      out.write(src[i]);
      i++;
      continue;
    }

    // 行内代码：原样保留
    if (src[i] == '`') {
      var k = i;
      while (k < n && src[k] == '`') k++;
      final ticks = src.substring(i, k);
      final close = _findBacktickClose(src, k, ticks);
      if (close != -1) {
        final end = close + ticks.length;
        out.write(src.substring(i, end));
        i = end;
        continue;
      }
      out.write(ticks);
      i = k;
      continue;
    }

    // 反斜杠转义
    if (src[i] == '\\' && i + 1 < n) {
      final c = src[i + 1];
      if (c == '(') {
        final end = _findTexClose(src, i + 2, r'\)');
        if (end != -1) {
          final tex = src.substring(i + 2, end);
          if (tex.trim().isNotEmpty) {
            out.write(_mathToken(tex, display: false));
            i = end + 2;
            continue;
          }
        }
      } else if (c == '[') {
        final end = _findTexClose(src, i + 2, r'\]');
        if (end != -1) {
          final tex = src.substring(i + 2, end);
          if (tex.trim().isNotEmpty) {
            out.write(_mathToken(tex, display: true));
            i = end + 2;
            continue;
          }
        }
      } else if (c == r'$') {
        out.write(r'\$');
        i += 2;
        continue;
      }
      out.write(src.substring(i, i + 2));
      i += 2;
      continue;
    }

    // 块级 $$...$$
    if (src.startsWith(r'$$', i)) {
      final end = _findDisplayClose(src, i + 2);
      if (end != -1) {
        final tex = src.substring(i + 2, end);
        if (tex.trim().isNotEmpty) {
          out.write(_mathToken(tex, display: true));
          i = end + 2;
          continue;
        }
      }
    }

    // 行内 $...$
    if (src[i] == r'$') {
      final end = _findInlineDollarClose(src, i + 1);
      if (end != -1) {
        out.write(_mathToken(src.substring(i + 1, end), display: false));
        i = end + 1;
        continue;
      }
    }

    out.write(src[i]);
    i++;
  }
  return out.toString();
}

/// 匹配预处理后的公式占位 token
class _MathInlineSyntax extends md.InlineSyntax {
  _MathInlineSyntax()
    : super(
        '$kMathTokenStart([ib])\\.([0-9a-f]+)$kMathTokenEnd',
        startCharacter: 0xE000,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text('xmath', '${match[1]}.${match[2]}'));
    return true;
  }
}

/// 公式组件缓存：同一段公式在流式输出期间会被反复重建（每次尾段重新解析），
/// 若每次都新建 Math 组件，会重新走 TeX 解析并重建整棵公式 RenderObject。
/// 返回完全相同的 Widget 实例时 Flutter 会跳过该子树的更新，同时限制容量避免常驻膨胀。
final Map<String, Widget> _mathWidgetCache = <String, Widget>{};
const int _kMathCacheMax = 320;

/// 把公式节点渲染为 Math 组件；行内公式通过 Text.rich + WidgetSpan
/// 返回，从而能和前后文本合并到同一段落中自然换行。
class _MathBuilder extends MarkdownElementBuilder {
  final MdText mdText;
  final Accent accent;
  _MathBuilder(this.mdText, this.accent);

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final payload = element.textContent;
    if (payload.length < 3 || payload[1] != '.') return null;
    final display = payload[0] == 'b';
    String latex;
    try {
      latex = _hexDecode(payload.substring(2));
    } catch (_) {
      return null;
    }
    final color = mdText.color ?? C.body;
    final cacheKey =
        '$payload|${color.value}|${mdText.size}|${mdText.weight.index}|'
        '${mdText.dense}|${C.dark}';
    final cached = _mathWidgetCache[cacheKey];
    if (cached != null) return cached;
    final size = mdText.size + (display ? 1.5 : 0.5);
    final style = ts(size, w: mdText.weight, color: color, h: 1.35);
    final math = Math.tex(
      latex,
      mathStyle: display ? MathStyle.display : MathStyle.text,
      textStyle: style,
      onErrorFallback: (_) => Text(
        '\$$latex\$',
        style: ts(
          mdText.size,
          color: color,
          h: 1.4,
        ).copyWith(fontFamily: 'monospace'),
      ),
    );
    final Widget built;
    if (display) {
      built = Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: mdText.dense ? 2 : 5),
        alignment: Alignment.center,
        child: FittedBox(fit: BoxFit.scaleDown, child: math),
      );
    } else {
      built = Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: math,
              ),
            ),
          ],
        ),
      );
    }
    if (_mathWidgetCache.length >= _kMathCacheMax) {
      _mathWidgetCache.remove(_mathWidgetCache.keys.first);
    }
    _mathWidgetCache[cacheKey] = built;
    return built;
  }
}

/// 流式文本中最后一个「安全的块边界」：顶层空行之后、同级列表项开始处、
/// 顶层标题之前、分隔线之后等；不处于围栏代码块或 `$$` 公式块内部；
/// 同时保证切分后的尾部还有可见字符（否则光标会随空尾一起消失）。
/// 没有可用边界时返回 -1。
int streamStableSplit(String s) {
  final n = s.length;
  if (n == 0) return -1;
  var lastVisible = n - 1;
  while (lastVisible >= 0 && _isBlankUnit(s.codeUnitAt(lastVisible))) {
    lastVisible--;
  }
  if (lastVisible < 0) return -1;
  var inFence = false;
  var fenceCh = '';
  var fenceLen = 0;
  var inMath = false;
  var best = -1;
  // 顶层列表上下文：切在同级列表项之间，保证编号/项目符号连续且尾段有界
  int? listIndent;
  var prevBlank = true;
  var prevFenceClosed = false;
  var prevHr = false;

  void consider(int pos) {
    if (pos > 0 && pos <= lastVisible && pos > best) best = pos;
  }

  var i = 0;
  while (i < n) {
    var lineEnd = s.indexOf('\n', i);
    final hasNl = lineEnd != -1;
    if (!hasNl) lineEnd = n;
    final lineLen = lineEnd - i;
    var indent = 0;
    while (indent < lineLen && indent < 8 && s.codeUnitAt(i + indent) == 0x20) {
      indent++;
    }
    final trimmedStart = i + indent;
    final blankLine =
        trimmedStart >= lineEnd || _isBlankRange(s, trimmedStart, lineEnd);

    // 上一行是「已独立成块的行」(分隔线/闭合围栏) 时，本行行首就是块边界
    if (!blankLine && (prevFenceClosed || prevHr) && !inMath) {
      consider(i);
    }
    var closedFenceThisLine = false;

    // 围栏判断（允许最多 3 个前导空格）
    if (!inMath && indent <= 3 && trimmedStart < lineEnd) {
      final ch = s[trimmedStart];
      if (ch == '`' || ch == '~') {
        var k = trimmedStart;
        while (k < lineEnd && s[k] == ch) {
          k++;
        }
        final len = k - trimmedStart;
        if (len >= 3) {
          final restBlank = _isBlankRange(s, k, lineEnd);
          if (!inFence) {
            inFence = true;
            fenceCh = ch;
            fenceLen = len;
          } else if (ch == fenceCh &&
              len >= fenceLen &&
              restBlank) {
            inFence = false;
            closedFenceThisLine = true;
          }
        }
      }
    }

    if (!inFence) {
      // 统计该行未转义的 $$，奇数次则切换公式块状态
      var cnt = 0;
      for (var p = i; p + 1 < lineEnd; p++) {
        final c = s.codeUnitAt(p);
        if (c == 0x5C) {
          p++;
          continue;
        }
        if (c == 0x24 && s.codeUnitAt(p + 1) == 0x24) {
          cnt++;
          p++;
        }
      }
      if (cnt.isOdd) inMath = !inMath;
    }

    final topLevel = !inFence && !inMath;
    var isHr = false;
    if (topLevel && !blankLine && indent <= 3) {
      final rest = s.substring(trimmedStart, lineEnd).trimRight();
      // 分隔线：--- / *** / ___（至少 3 个，可夹空格）
      final compact = rest.replaceAll(' ', '');
      if (compact.length >= 3 &&
          (compact.codeUnits.every((c) => c == 0x2D) ||
              compact.codeUnits.every((c) => c == 0x2A) ||
              compact.codeUnits.every((c) => c == 0x5F))) {
        isHr = true;
      }
    }

    if (topLevel) {
      if (blankLine) {
        if (hasNl) {
          consider(lineEnd + 1);
          prevHr = false;
          prevFenceClosed = false;
          prevBlank = true;
          listIndent = null;
        }
      } else {
        prevFenceClosed = false;
        // 顶部标题可以直接打断段落，切在标题行之前
        var isHeading = false;
        if (!isHr && indent <= 3 && listIndent == null) {
          var h = trimmedStart;
          while (h < lineEnd && s.codeUnitAt(h) == 0x23 && h - trimmedStart < 7) {
            h++;
          }
          final hs = h - trimmedStart;
          if (hs >= 1 &&
              hs <= 6 &&
              h < lineEnd &&
              (s.codeUnitAt(h) == 0x20 || s.codeUnitAt(h) == 0x09)) {
            isHeading = true;
          }
        }
        if (isHeading) {
          consider(i);
          listIndent = null;
        } else if (!isHr) {
          final marker = _parseListMarker(s, trimmedStart, lineEnd);
          if (marker != null) {
            final ordered = marker.$1;
            final number = marker.$2;
            final li = indent;
            if (listIndent != null && li == listIndent) {
              // 同级列表项：作为边界，尾段从下一项重新开始（编号由起始数字保持）
              consider(i);
            } else if (listIndent == null) {
              // 新列表可打断段落的条件：无序列表或有序列表从 1 开始
              final canInterrupt =
                  prevBlank || !ordered || number == 1;
              if (canInterrupt && i > 0) consider(i);
              if (canInterrupt) listIndent = li;
            } else if (li < listIndent) {
              consider(i);
              listIndent = li;
            }
            // li > listIndent 为嵌套列表项，不切分，保留在当前块内
          } else if (listIndent != null && indent < listIndent + 2) {
            // 列表项正文的续行可能缩进；缩进不足的其它块级内容结束当前列表
            if (indent < listIndent) listIndent = null;
          }
        }
        prevBlank = false;
        prevHr = isHr;
        if (isHr) consider(lineEnd + 1);
      }
      if (closedFenceThisLine) prevFenceClosed = true;
    } else {
      prevBlank = false;
      if (inFence) prevFenceClosed = false;
      if (inMath) prevHr = false;
      if (closedFenceThisLine) prevFenceClosed = true;
    }
    if (!hasNl) break;
    i = lineEnd + 1;
  }
  return best;
}

/// 解析行首列表标记：返回 (是否有序, 起始编号)；不是列表标记返回 null。
/// 无序：- / + / * 后接空白；有序：1-9 位数字 + `.` 或 `)` 后接空白。
(bool, int)? _parseListMarker(String s, int from, int to) {
  if (from >= to) return null;
  final c = s.codeUnitAt(from);
  if (c == 0x2D || c == 0x2B || c == 0x2A) {
    if (from + 1 == to ||
        s.codeUnitAt(from + 1) == 0x20 ||
        s.codeUnitAt(from + 1) == 0x09) {
      return (false, 1);
    }
    return null;
  }
  if (c >= 0x30 && c <= 0x39) {
    var k = from;
    while (k < to && k - from < 9) {
      final d = s.codeUnitAt(k);
      if (d < 0x30 || d > 0x39) break;
      k++;
    }
    if (k < to && (s.codeUnitAt(k) == 0x2E || s.codeUnitAt(k) == 0x29)) {
      final after = k + 1;
      if (after == to ||
          s.codeUnitAt(after) == 0x20 ||
          s.codeUnitAt(after) == 0x09) {
        return (true, int.tryParse(s.substring(from, k)) ?? 1);
      }
    }
  }
  return null;
}

bool _isBlankUnit(int c) => c == 0x20 || c == 0x09 || c == 0x0D;

bool _isBlankRange(String s, int from, int to) {
  for (var i = from; i < to; i++) {
    if (!_isBlankUnit(s.codeUnitAt(i))) return false;
  }
  return true;
}

/// 流式 Markdown：把已经写完的块（顶层空行之前）冻结为独立 MdText 并复用实例，
/// 只重新解析最后一段「正在输出」的尾巴。长回答逐字输出时避免全文反复解析与重建，
/// 也避免整段文本每帧重新排版；显示效果与单个 MdText 一致（块间距保持 blockGap）。
class StreamMdText extends StatefulWidget {
  final String data;
  final double size;
  final Color? color;
  final double height;
  final bool typing;
  final double blockGap;

  const StreamMdText(
    this.data, {
    Key? key,
    this.size = 14,
    this.color,
    this.height = 1.7,
    this.typing = false,
    this.blockGap = 9,
  }) : super(key: key);

  @override
  State<StreamMdText> createState() => _StreamMdTextState();
}

class _StreamMdTextState extends State<StreamMdText> {
  /// 已经冻结的完整块数量与偏移：每次新出现空行边界只把「新增的那一段」
  /// 解析为独立 MdText 追加，而不是把越来越长的全部前缀重新解析一遍；
  /// 每个块各自包一层 RepaintBoundary，尾段更新时历史块不重绘。
  int _frozenEnd = 0;
  String _frozenText = '';
  String _styleKey = '';
  final List<Widget> _frozenViews = <Widget>[];

  void _reset() {
    _frozenEnd = 0;
    _frozenText = '';
    _frozenViews.clear();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final styleKey =
        '${widget.size}|${widget.color?.value}|${widget.height}|'
        '${widget.blockGap}|${C.dark}|${AppScope.read(context).accent.hex.value}';
    if (styleKey != _styleKey) {
      _styleKey = styleKey;
      _reset();
    }
    final cut = widget.typing ? streamStableSplit(data) : -1;
    if (cut <= 0 || cut >= data.length) {
      _reset();
      return MdText(
        data,
        size: widget.size,
        color: widget.color,
        height: widget.height,
        typing: widget.typing,
      );
    }
    // 源文本被回退或改动（切换会话、工具结果覆盖等）：整段重来
    if (_frozenEnd > 0 &&
        (_frozenEnd > data.length ||
            cut < _frozenEnd ||
            !data.startsWith(_frozenText))) {
      _reset();
    }
    if (cut > _frozenEnd) {
      final chunk = data.substring(_frozenEnd, cut);
      _frozenViews.add(
        RepaintBoundary(
          child: MdText(
            chunk,
            size: widget.size,
            color: widget.color,
            height: widget.height,
          ),
        ),
      );
      _frozenEnd = cut;
      _frozenText = data.substring(0, cut);
    }
    final tail = data.substring(cut);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final v in _frozenViews) ...[
          v,
          SizedBox(height: widget.blockGap),
        ],
        RepaintBoundary(
          child: MdText(
            tail,
            size: widget.size,
            color: widget.color,
            height: widget.height,
            typing: true,
          ),
        ),
      ],
    );
  }
}
