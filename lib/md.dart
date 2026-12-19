import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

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

class _MdTextState extends State<MdText>
    with SingleTickerProviderStateMixin {
  Ticker? _caretTicker;
  bool _caretVisible = true;

  @override
  void initState() {
    super.initState();
    if (widget.typing) _startCaret();
  }

  @override
  void didUpdateWidget(covariant MdText old) {
    super.didUpdateWidget(old);
    if (widget.typing && _caretTicker == null) {
      _startCaret();
    } else if (!widget.typing && _caretTicker != null) {
      _caretTicker!.stop();
      _caretTicker = null;
      _caretVisible = true;
    }
  }

  void _startCaret() {
    _caretVisible = true;
    final ticker = createTicker((elapsed) {
      final visible = elapsed.inMilliseconds % 1000 < 550;
      if (visible != _caretVisible && mounted) {
        setState(() => _caretVisible = visible);
      }
    });
    _caretTicker = ticker;
    ticker.start();
  }

  @override
  void dispose() {
    _caretTicker?.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    if (data.trim().isEmpty) return const SizedBox.shrink();
    final accent = AppScope.of(context).accent;
    // 光标以 ▌ 字符拼在文本末尾，位置天然跟随最后一行；typing 时按 ticker 明灭。
    final text = widget.typing
        ? '$data${_caretVisible ? '▌' : ' '}'
        : data;
    return MarkdownBody(
      data: text,
      selectable: widget.selectable,
      softLineBreak: true,
      shrinkWrap: true,
      fitContent: true,
      builders: {'pre': _CodeBlockBuilder(widget)},
      styleSheet: _sheet(accent, widget),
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
      a: ts(size, color: accent.hex, h: height).copyWith(decoration: TextDecoration.underline),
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
      listIndent: 16,
      listBullet: base,
      listBulletPadding: const EdgeInsets.only(right: 5),
      tableHead: ts(small, w: FontWeight.w700, color: C.strong, h: 1.4),
      tableBody: ts(small, color: w.color ?? C.body, h: 1.5),
      tableHeadAlign: TextAlign.left,
      tableBorder: TableBorder.all(color: C.line2, width: 0.8, borderRadius: BorderRadius.circular(8)),
      tableColumnWidth: const FlexColumnWidth(),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      tableCellsDecoration: const BoxDecoration(),
      codeblockPadding: const EdgeInsets.all(10),
      codeblockDecoration: BoxDecoration(
        color: C.field,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: C.line2, width: 0.8),
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: C.line2, width: 1)),
      ),
    );
  }
}


/// 代码块：自动换行，使用独立文字样式，
/// 避免 flutter_markdown 将行内 code 的底色继承到整段代码块。
class _CodeBlockBuilder extends MarkdownElementBuilder {
  final MdText md;
  _CodeBlockBuilder(this.md);

  @override
  Widget? visitText(dynamic text, TextStyle? preferredStyle) {
    final raw = text.text as String? ?? '';
    final code = raw.replaceAll(RegExp(r'\n$'), '');
    // 自动换行而不是横向滚动：长代码也能完整看到，同时不抢对话区的侧边栏滑动手势
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Text(
        code,
        softWrap: true,
        style: ts(md.size * 0.9, color: C.codeText, h: 1.45).copyWith(fontFamily: 'monospace'),
      ),
    );
  }
}
