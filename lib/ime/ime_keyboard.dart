import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../state.dart';
import '../theme.dart';
import 'ime_controller.dart';

// 尺寸参照微信输入法实测：键高 ~50dp、行距 ~58dp、候选栏 ~61dp
const double kImeKeyH = 50;
const double kImeKeyGap = 8;
const double kImeKeyGapH = 5;

/// 拾学内置输入法键盘 UI（自绘，词库见 ime_engine.dart）。
class ImeKeyboard extends StatelessWidget {
  final AppState app;
  final bool floating;
  final ValueChanged<Offset>? onDrag;

  const ImeKeyboard({
    super.key,
    required this.app,
    this.floating = false,
    this.onDrag,
  });

  @override
  Widget build(BuildContext context) {
    final ime = app.ime;
    final accent = app.accent;
    final bottomInset = floating ? 0.0 : MediaQuery.paddingOf(context).bottom;
    return Material(
      type: MaterialType.transparency,
      child: AnimatedBuilder(
        animation: ime,
        builder: (context, _) {
          final content = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (floating) _handle(ime),
              _bar(ime, accent),
              Padding(
                padding: EdgeInsets.fromLTRB(8, 6, 8, 10 + bottomInset),
                child: _keys(ime, accent),
              ),
            ],
          );
          if (floating) {
            return Container(
              decoration: BoxDecoration(
                color: C.sheetBg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: C.line2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 28,
                    offset: Offset(0, 12),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: content,
            );
          }
          return Container(
            decoration: BoxDecoration(
              color: C.sheetBg,
              border: Border(top: BorderSide(color: C.line)),
            ),
            child: content,
          );
        },
      ),
    );
  }

  /* ---------------- 顶部拖动手柄（平板浮窗） ---------------- */

  Widget _handle(ImeController ime) {
    return GestureDetector(
      key: const ValueKey('ime-drag-handle'),
      behavior: HitTestBehavior.opaque,
      onPanUpdate: onDrag == null ? null : (d) => onDrag!(d.delta),
      child: SizedBox(
        height: 30,
        child: Row(
          children: [
            const SizedBox(width: 10),
            Icon(LucideIcons.gripHorizontal, size: 16, color: C.text3),
            const SizedBox(width: 6),
            Text('拾学输入法', style: ts(11.5, w: FontWeight.w500, color: C.text3)),
            const Spacer(),
            GestureDetector(
              key: const ValueKey('ime-hide-btn'),
              behavior: HitTestBehavior.opaque,
              onTap: ime.hide,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    Icon(LucideIcons.chevronDown, size: 16, color: C.text3),
                    const SizedBox(width: 2),
                    Text('收起', style: ts(11.5, color: C.text3)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /* ---------------- 候选栏 ---------------- */

  Widget _bar(ImeController ime, Accent accent) {
    // 第一行：打出来的内容（拼音串 / 模式名）；第二行：候选词。
    final String topText;
    if (ime.mode == 'zh') {
      topText = ime.composing.isNotEmpty
          ? ime.composing
          : (ime.layout == 't9' ? '九键拼音' : '全键盘拼音');
    } else if (ime.mode == 'en') {
      topText = 'English';
    } else {
      topText = ime.symbolPage == 'num' ? '数字' : '符号';
    }
    final hasComposing = ime.mode == 'zh' && ime.composing.isNotEmpty;

    return SizedBox(
      height: 82,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 32,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Text(
                    topText,
                    style: hasComposing
                        ? ts(14, w: FontWeight.w600, color: accent.soft)
                        : ts(12, color: C.faint),
                  ),
                ),
                const Spacer(),
                if (!floating)
                  GestureDetector(
                    key: const ValueKey('ime-hide-btn'),
                    behavior: HitTestBehavior.opaque,
                    onTap: ime.hide,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      child: Icon(LucideIcons.chevronDown, size: 20, color: C.text3),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: hasComposing ? _candidateList(ime, accent) : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _candidateList(ImeController ime, Accent accent) {
    if (ime.candidates.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            ime.loading ? '…' : '无候选',
            style: ts(12.5, color: C.text3),
          ),
        ),
      );
    }
    return ListView.builder(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.zero,
      itemCount: ime.candidates.length,
      itemBuilder: (context, i) {
        final w = ime.candidates[i];
        final selected = i == ime.candidateIndex;
        return GestureDetector(
          key: ValueKey('ime-cand-$i'),
          behavior: HitTestBehavior.opaque,
          onTap: () => ime.commitCandidateAt(i),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              w,
              style: ts(
                16,
                w: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? accent.soft : C.text,
              ),
            ),
          ),
        );
      },
    );
  }

  /* ---------------- 键盘区 ---------------- */

  Widget _keys(ImeController ime, Accent accent) {
    if (ime.mode == 'sym') return _symbolPanel(ime, accent);
    final layout = ime.mode == 'zh' ? ime.layout : 'qwerty';
    if (layout == 't9') return _t9Panel(ime, accent);
    return _qwertyPanel(ime, accent);
  }

  Widget _rows(List<Widget> rows) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: kImeKeyGap),
          rows[i],
        ],
      ],
    );
  }

  Widget _keyRow(List<Widget> keys) {
    final children = <Widget>[];
    for (var i = 0; i < keys.length; i++) {
      if (i > 0) children.add(const SizedBox(width: kImeKeyGapH));
      children.add(keys[i]);
    }
    return Row(children: children);
  }

  Widget _qwertyPanel(ImeController ime, Accent accent) {
    final en = ime.mode == 'en';
    final caps = en && ime.shift;
    String lbl(String c) => caps ? c.toUpperCase() : c;
    Widget letter(String c, {int flex = 1}) => _ImeKey(
          key: ValueKey('ime-key-$c'),
          label: lbl(c),
          flex: flex,
          onTap: () => ime.inputLetter(c),
        );

    final row1 = _keyRow([for (final c in 'qwertyuiop'.split('')) letter(c)]);
    final row2 = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: _keyRow([for (final c in 'asdfghjkl'.split('')) letter(c)]),
    );
    // 功能键 1.5 倍宽、字母与上两行同宽（对齐微信键盘第三行比例）
    final row3 = _keyRow([
      _ImeKey(
        key: const ValueKey('ime-shift'),
        icon: LucideIcons.arrowBigUp,
        flex: 15,
        bg: caps ? accent.hex : C.fill,
        fg: caps ? accent.ink : C.soft,
        onTap: ime.toggleShift,
      ),
      for (final c in 'zxcvbnm'.split('')) letter(c, flex: 10),
      _ImeKey(
        key: const ValueKey('ime-backspace'),
        icon: LucideIcons.delete,
        flex: 15,
        bg: C.fill,
        fg: C.soft,
        onTap: ime.backspace,
      ),
    ]);
    final row4 = _keyRow([
      _ImeKey(
        key: const ValueKey('ime-123'),
        label: '123',
        fontSize: 15,
        flex: 12,
        bg: C.fill,
        fg: C.soft,
        onTap: ime.openSymbols,
      ),
      _ImeKey(
        key: const ValueKey('ime-lang'),
        label: ime.mode == 'zh' ? '中/英' : '英/中',
        fontSize: 13.5,
        flex: 12,
        bg: C.fill,
        fg: C.soft,
        onTap: ime.toggleLanguage,
      ),
      _ImeKey(
        key: const ValueKey('ime-comma'),
        label: en ? ',' : '，',
        flex: 9,
        onTap: () => ime.insertText(en ? ',' : '，'),
      ),
      _ImeKey(
        key: const ValueKey('ime-space'),
        label: '空格',
        fontSize: 13,
        flex: 40,
        fg: C.text3,
        onTap: ime.space,
      ),
      _ImeKey(
        key: const ValueKey('ime-period'),
        label: en ? '.' : '。',
        flex: 9,
        onTap: () => ime.insertText(en ? '.' : '。'),
      ),
      _ImeKey(
        key: const ValueKey('ime-enter'),
        icon: LucideIcons.cornerDownLeft,
        flex: 12,
        bg: accent.hex,
        fg: accent.ink,
        onTap: ime.enter,
      ),
    ]);
    return _rows([row1, row2, row3, row4]);
  }

  Widget _t9Panel(ImeController ime, Accent accent) {
    Widget digit(String d, String letters) => _ImeKey(
          key: ValueKey('ime-key-$d'),
          label: d,
          sub: letters,
          fontSize: 20,
          subSize: 10,
          onTap: () => ime.inputDigit(d),
        );

    final r1 = _keyRow([
      _ImeKey(
        key: const ValueKey('ime-t9-sym'),
        label: '符',
        sub: '符号',
        fontSize: 17,
        subSize: 10,
        bg: C.fill,
        fg: C.soft,
        onTap: ime.openSymbols,
      ),
      digit('2', 'abc'),
      digit('3', 'def'),
    ]);
    final r2 = _keyRow([digit('4', 'ghi'), digit('5', 'jkl'), digit('6', 'mno')]);
    final r3 = _keyRow([digit('7', 'pqrs'), digit('8', 'tuv'), digit('9', 'wxyz')]);
    final r4 = _keyRow([
      _ImeKey(
        key: const ValueKey('ime-123'),
        label: '123',
        fontSize: 14,
        flex: 10,
        bg: C.fill,
        fg: C.soft,
        onTap: ime.openSymbols,
      ),
      _ImeKey(
        key: const ValueKey('ime-lang'),
        label: '中/英',
        fontSize: 13.5,
        flex: 10,
        bg: C.fill,
        fg: C.soft,
        onTap: ime.toggleLanguage,
      ),
      _ImeKey(
        key: const ValueKey('ime-space'),
        label: '空格',
        fontSize: 13,
        flex: 20,
        fg: C.text3,
        onTap: ime.space,
      ),
      _ImeKey(
        key: const ValueKey('ime-backspace'),
        icon: LucideIcons.delete,
        flex: 10,
        bg: C.fill,
        fg: C.soft,
        onTap: ime.backspace,
      ),
      _ImeKey(
        key: const ValueKey('ime-enter'),
        icon: LucideIcons.cornerDownLeft,
        flex: 10,
        bg: accent.hex,
        fg: accent.ink,
        onTap: ime.enter,
      ),
    ]);
    return _rows([r1, r2, r3, r4]);
  }

  Widget _symbolPanel(ImeController ime, Accent accent) {
    const numRows = [
      ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
      ['-', '/', ':', ';', '(', ')', '¥', '@', '#', '&'],
      ['。', '，', '、', '？', '！', '…', '—', '～', '“', '”'],
    ];
    const symRows = [
      ['[', ']', '{', '}', '<', '>', '《', '》', '【', '】'],
      ['+', '=', '×', '÷', '%', '‰', '±', '≈', '≠', '∞'],
      ['√', 'π', '°', '★', '☆', '·', '℃', '№', '§', '※'],
    ];
    final rows = ime.symbolPage == 'num' ? numRows : symRows;
    final widgets = <Widget>[];
    for (final r in rows) {
      widgets.add(
        _keyRow([
          for (final s in r)
            _ImeKey(
              label: s,
              fontSize: 17,
              bg: C.fill2,
              onTap: () => ime.inputSymbol(s),
            ),
        ]),
      );
    }
    widgets.add(
      _keyRow([
        _ImeKey(
          key: const ValueKey('ime-sym-back'),
          label: 'ABC',
          fontSize: 14,
          flex: 13,
          bg: C.fill,
          fg: C.soft,
          onTap: ime.toggleLanguage,
        ),
        _ImeKey(
          key: const ValueKey('ime-sym-toggle'),
          label: ime.symbolPage == 'num' ? '#+=' : '123',
          fontSize: 14,
          flex: 13,
          bg: C.fill,
          fg: C.soft,
          onTap: () =>
              ime.setSymbolPage(ime.symbolPage == 'num' ? 'sym' : 'num'),
        ),
        _ImeKey(
          key: const ValueKey('ime-space'),
          label: '空格',
          fontSize: 13,
          flex: 26,
          fg: C.text3,
          onTap: ime.space,
        ),
        _ImeKey(
          key: const ValueKey('ime-backspace'),
          icon: LucideIcons.delete,
          flex: 13,
          bg: C.fill,
          fg: C.soft,
          onTap: ime.backspace,
        ),
        _ImeKey(
          key: const ValueKey('ime-enter'),
          icon: LucideIcons.cornerDownLeft,
          flex: 13,
          bg: accent.hex,
          fg: accent.ink,
          onTap: ime.enter,
        ),
      ]),
    );
    return _rows(widgets);
  }
}

class _ImeKey extends StatelessWidget {
  final String? label;
  final String? sub;
  final IconData? icon;
  final double fontSize;
  final double subSize;
  final int flex;
  final VoidCallback? onTap;
  final Color? bg;
  final Color? fg;

  const _ImeKey({
    super.key,
    this.label,
    this.sub,
    this.icon,
    this.fontSize = 19,
    this.subSize = 9.5,
    this.flex = 1,
    this.onTap,
    this.bg,
    this.fg,
  });

  @override
  Widget build(BuildContext context) {
    final background = bg ?? C.fill2;
    final foreground = fg ?? C.text;
    Widget child;
    if (icon != null) {
      child = Icon(icon, size: 21, color: foreground);
    } else if (sub != null) {
      child = Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label ?? '',
            style: ts(fontSize, w: FontWeight.w500, color: foreground, h: 1.05),
          ),
          const SizedBox(height: 1),
          Text(
            sub!,
            style: ts(
              subSize,
              w: FontWeight.w500,
              color: foreground.withValues(alpha: 0.62),
              h: 1.05,
            ),
          ),
        ],
      );
    } else {
      child = Text(
        label ?? '',
        style: ts(fontSize, w: FontWeight.w500, color: foreground, h: 1.0),
      );
    }
    return Expanded(
      flex: flex,
      child: SizedBox(
        height: kImeKeyH,
        child: Material(
          color: background,
          borderRadius: BorderRadius.circular(9),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Center(child: child),
          ),
        ),
      ),
    );
  }
}
