import 'state.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'html_runner.dart';
import 'image_viewer.dart';
import 'md.dart';
import 'plot.dart';
import 'models.dart';
import 'new_tools.dart';
import 'theme.dart';
import 'widgets.dart';

class MsgOp {
  final IconData icon;
  final bool on;
  final VoidCallback onTap;
  final String? label;
  const MsgOp(this.icon, this.onTap, {this.on = false, this.label});
}

/// 图标按钮的语义标签（读屏器播报用），供消息操作栏与其它纯图标按钮复用
String iconSemanticLabel(IconData icon) {
  if (icon == LucideIcons.copy) return '复制';
  if (icon == LucideIcons.thumbsUp) return '点赞';
  if (icon == LucideIcons.thumbsDown) return '点踩';
  if (icon == LucideIcons.share) return '分享';
  if (icon == LucideIcons.refreshCw) return '重新生成';
  if (icon == LucideIcons.trash2) return '删除';
  if (icon == LucideIcons.plus) return '添加';
  if (icon == LucideIcons.arrowUp) return '发送';
  if (icon == LucideIcons.x) return '关闭';
  if (icon == LucideIcons.chevronLeft) return '返回';
  if (icon == LucideIcons.chevronRight) return '进入';
  if (icon == LucideIcons.ellipsis) return '更多';
  if (icon == LucideIcons.menu) return '任务列表';
  if (icon == LucideIcons.circleAlert) return '提示';
  return '操作';
}

/// AI 对话底部提示语：答疑与 AI 讲题等对话界面统一展示
const kAiDisclaimer = '此内容由AI生成。持续思考，明辨自持。';

class AiDisclaimer extends StatelessWidget {
  const AiDisclaimer({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(
        kAiDisclaimer,
        textAlign: TextAlign.center,
        style: ts(11, color: C.faint),
      ),
    );
  }
}

/* AI 消息下方的操作图标行 */
class MsgOpsRow extends StatelessWidget {
  final List<MsgOp> ops;
  final Widget? trailing;
  const MsgOpsRow(this.ops, {Key? key, this.trailing}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
    return Padding(
      padding: const EdgeInsets.only(top: 12, left: 2),
      child: Row(
        children: [
          for (final op in ops)
            Padding(
              padding: const EdgeInsets.only(right: 20),
              child: Semantics(
                button: true,
                selected: op.on,
                label: op.label ?? iconSemanticLabel(op.icon),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: op.onTap,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(
                      op.icon,
                      size: 18,
                      color: op.on ? accent.hex : C.text4,
                    ),
                  ),
                ),
              ),
            ),
          if (trailing != null) ...[
            const Spacer(),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/* 用户气泡（右侧） */
class UserBubble extends StatelessWidget {
  final ChatMsg m;
  const UserBubble(this.m, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.min(MediaQuery.sizeOf(context).width * 0.82, 620.0),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: C.bubble,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomRight: Radius.circular(6),
              bottomLeft: Radius.circular(18),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (m.docId.isNotEmpty || m.docName.isNotEmpty)
                _BubbleDoc(m.docName),
              if (m.allImages.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 0,
                  children: [
                    for (var i = 0; i < m.allImages.length; i++)
                      _BubbleImage(m.allImages[i], i),
                  ],
                ),
              Text(m.text, style: ts(14.5, color: C.text, h: 1.6)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 用户消息里展示已上传解析的文档（仅展示文件名，模型侧通过 file_id 读取内容）
class _BubbleDoc extends StatelessWidget {
  final String name;
  const _BubbleDoc(this.name);

  @override
  Widget build(BuildContext context) {
    final label = name.trim().isEmpty ? '文档' : name.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        key: const ValueKey('chat-doc'),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: C.card,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: C.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.fileText, size: 15, color: C.text2),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ts(12.5, color: C.text2, w: FontWeight.w500),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BubbleImage extends StatelessWidget {
  final String image;
  final int index;
  const _BubbleImage(this.image, [this.index = 0]);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        button: true,
        label: '查看图片',
        child: GestureDetector(
          key: index == 0
              ? const ValueKey('chat-image')
              : ValueKey('chat-image-$index'),
          behavior: HitTestBehavior.opaque,
          onTap: () => showImageViewer(context, image, tag: '图片'),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: DataImage(
              image,
              width: 180,
              height: 135,
              placeholderHeight: 135,
              fit: BoxFit.cover,
              cacheWidth: 540,
            ),
          ),
        ),
      ),
    );
  }
}

/// 深度思考过程：流式输出时展开并跟随滚动，回答开始后自动折叠为一行摘要
class ThinkingPanel extends StatefulWidget {
  final ChatMsg m;
  const ThinkingPanel(this.m, {Key? key}) : super(key: key);

  @override
  State<ThinkingPanel> createState() => _ThinkingPanelState();
}

class _ThinkingPanelState extends State<ThinkingPanel> {
  late bool _open;
  late bool _wasActive;
  late DateTime _localStart;
  int _lastLen = 0;
  bool _toBottomScheduled = false;
  final _scroll = ScrollController();
  Timer? _tick;
  final _clock = ValueNotifier<int>(0);

  /// 思考过程实时输出时只渲染末尾一段（用户本来也只看最新部分），
  /// 避免几万字思考内容每帧整段重新排版导致掉帧；结束后展开可看全文。
  static const int _liveTailChars = 3000;

  @override
  void initState() {
    super.initState();
    _wasActive = widget.m.reasoningActive;
    _open = _wasActive;
    _lastLen = widget.m.reasoning.length;
    _localStart = widget.m.reasoningStartedAt ?? DateTime.now();
    _syncTick();
  }

  /// 思考进行中时每秒刷新一次标题秒数；结束时停止计时。
  void _syncTick() {
    if (widget.m.reasoningActive) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        _clock.value++;
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void didUpdateWidget(covariant ThinkingPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // ChatMsg 是可变对象，旧 widget 与新 widget 共享同一实例，
    // 因此用 State 自己记录上一次的状态来判断变化。
    final active = widget.m.reasoningActive;
    if (active != _wasActive) {
      _wasActive = active;
      // 思考开始自动展开，思考结束自动折叠
      _open = active;
      if (active) {
        _localStart = widget.m.reasoningStartedAt ?? DateTime.now();
      }
    }
    _syncTick();
    final len = widget.m.reasoning.length;
    if (_open && active && len != _lastLen) {
      _lastLen = len;
      if (!_toBottomScheduled) {
        _toBottomScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _toBottomScheduled = false;
          _toBottom();
        });
      }
    }
  }

  void _toBottom() {
    if (!mounted || !_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _clock.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 已思考的秒数：进行中按开始时间实时计算（含此前累计的耗时），
  /// 结束后取累计耗时，向下取整、不足 1 秒按 1 秒显示。
  int get _seconds {
    final m = widget.m;
    if (m.reasoningActive) {
      final start = m.reasoningStartedAt ?? _localStart;
      final ms =
          m.reasoningMs + DateTime.now().difference(start).inMilliseconds;
      final sec = ms ~/ 1000;
      return sec < 1 ? 1 : sec;
    }
    if (m.reasoningMs > 0) {
      final sec = m.reasoningMs ~/ 1000;
      return sec < 1 ? 1 : sec;
    }
    return 0;
  }

  String get _title {
    final m = widget.m;
    if (m.reasoningActive) return '深度思考中（${_seconds} 秒）';
    if (m.reasoningMs > 0) return '已深度思考（${_seconds} 秒）';
    return '已深度思考';
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m;
    final titleColor = m.reasoningActive ? C.text2 : C.text3;
    var shown = m.reasoning.trim();
    if (m.reasoningActive && shown.length > _liveTailChars) {
      shown = '…${shown.substring(shown.length - _liveTailChars)}';
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            label: _title,
            child: GestureDetector(
              key: const ValueKey('thinking-toggle'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.brain, size: 14, color: titleColor),
                    const SizedBox(width: 6),
                    ValueListenableBuilder<int>(
                      valueListenable: _clock,
                      builder: (_, __, ___) => Text(
                        _title,
                        key: const ValueKey('thinking-title'),
                        style: ts(12, w: FontWeight.w600, color: titleColor),
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(
                      _open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                      size: 14,
                      color: C.faint,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open) const SizedBox(height: 8),
          if (_open)
            Container(
              key: const ValueKey('thinking-body'),
              width: double.infinity,
              // 思考中限制在 220 高并自动跟到底；思考结束后取消高度上限，
              // 展开即可看到完整思考内容（此前固定 220，只能看到一小部分）
              constraints: BoxConstraints(maxHeight: m.reasoningActive ? 220.0 : 2400.0),
              padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
              decoration: BoxDecoration(
                color: C.fill,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: C.lineSoft),
              ),
              child: SingleChildScrollView(
                controller: _scroll,
                primary: false,
                child: Text(
                  shown,
                  key: const ValueKey('thinking-text'),
                  style: ts(12.5, color: C.text2, h: 1.65),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// ask_user 提问卡片（Ask_user）：支持单选/多选与一次多个问题。
/// 单问题单选点击选项立即发送；多选或多问题先勾选再点「提交回答」。
class AskUserCard extends StatefulWidget {
  final ChatMsg m;
  final bool enabled;

  const AskUserCard(this.m, {Key? key, this.enabled = true}) : super(key: key);

  @override
  State<AskUserCard> createState() => _AskUserCardState();
}

class _AskUserCardState extends State<AskUserCard> {
  List<Set<int>> _sel = [];
  List<TextEditingController> _ctrls = [];
  String _itemSig = '';

  ChatMsg get m => widget.m;

  List<AskItem> get _items {
    if (m.askItems.isNotEmpty) return m.askItems;
    if (m.askQuestion.trim().isNotEmpty) {
      return [AskItem(m.askQuestion, options: m.askOptions)];
    }
    return const <AskItem>[];
  }

  @override
  void initState() {
    super.initState();
    _syncItems();
  }

  @override
  void didUpdateWidget(AskUserCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncItems();
  }

  @override
  void dispose() {
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _syncItems() {
    final items = _items;
    final sig = items
        .map((q) => '${q.text}|${q.multi}|${q.options.join(',')}')
        .join('\n');
    if (sig == _itemSig && _ctrls.isNotEmpty == items.isNotEmpty) return;
    _itemSig = sig;
    _sel = [for (final _ in items) <int>{}];
    for (final c in _ctrls) {
      c.dispose();
    }
    _ctrls = [
      for (final _ in items)
        TextEditingController()..addListener(_onTextChanged),
    ];
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  bool get _instantSingle {
    final items = _items;
    return items.length == 1 &&
        !items.first.multi &&
        items.first.options.isNotEmpty;
  }

  bool get _canSubmit {
    final items = _items;
    for (var i = 0; i < items.length; i++) {
      if (items[i].options.isEmpty) {
        if (_ctrls[i].text.trim().isEmpty) return false;
      } else if (_sel[i].isEmpty) {
        return false;
      }
    }
    return items.isNotEmpty;
  }

  void _submit() {
    final items = _items;
    if (!_canSubmit) return;
    final lines = <String>[];
    for (var i = 0; i < items.length; i++) {
      final q = items[i];
      final ans = q.options.isEmpty
          ? _ctrls[i].text.trim()
          : (q.options
                    .asMap()
                    .entries
                    .where((e) => _sel[i].contains(e.key))
                    .map((e) => e.value)
                    .toList()
                  ..sort(
                    (a, b) =>
                        q.options.indexOf(a).compareTo(q.options.indexOf(b)),
                  ))
                .join('、');
      if (items.length == 1) {
        lines.add(ans);
      } else {
        lines.add('${q.text}：$ans');
      }
    }
    AppScope.read(context).answerAsk(m, lines.join('\n'));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    final items = _items;
    final answered = m.askAnswer.trim().isNotEmpty;
    final isLatest =
        app.ask.messages.isEmpty ||
        (app.ask.messages.contains(m) && identical(app.ask.messages.last, m));
    final canInteract =
        widget.enabled &&
        isLatest &&
        !answered &&
        !app.ask.asking &&
        items.isNotEmpty;
    final multiMode = !_instantSingle;

    Widget optionRow(int qi, int oi, AskItem q, String label) {
      final selectedNow = answered
          ? m.askAnswer.contains(label)
          : _sel[qi].contains(oi);
      return Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Semantics(
          button: true,
          enabled: canInteract,
          label: label,
          child: GestureDetector(
            key: ValueKey(
              items.length == 1
                  ? 'ask-user-option-$oi'
                  : 'ask-user-option-${qi}_$oi',
            ),
            behavior: HitTestBehavior.opaque,
            onTap: !canInteract
                ? null
                : () {
                    if (!q.multi && _instantSingle) {
                      app.answerAsk(m, label);
                      return;
                    }
                    setState(() {
                      if (q.multi) {
                        if (_sel[qi].contains(oi)) {
                          _sel[qi].remove(oi);
                        } else {
                          _sel[qi].add(oi);
                        }
                      } else {
                        _sel[qi]
                          ..clear()
                          ..add(oi);
                      }
                    });
                  },
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 44),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: selectedNow ? accent.a(C.dark ? 0.16 : 0.10) : C.fill,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: selectedNow
                      ? accent.a(C.dark ? 0.5 : 0.35)
                      : C.lineSoft,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: ts(
                        13.5,
                        color: selectedNow
                            ? accent.hex
                            : (canInteract ? C.text : C.text3),
                        w: selectedNow ? FontWeight.w600 : FontWeight.w400,
                        h: 1.4,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    q.multi
                        ? (selectedNow
                              ? LucideIcons.squareCheck
                              : LucideIcons.square)
                        : (selectedNow
                              ? LucideIcons.circleCheck
                              : LucideIcons.circle),
                    size: 16,
                    color: selectedNow ? accent.hex : C.text4,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      key: const ValueKey('ask-user-card'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                LucideIcons.messageCircleQuestion,
                size: 15,
                color: accent.hex,
              ),
              const SizedBox(width: 6),
              Text(
                '需要你确认',
                style: ts(11.5, w: FontWeight.w600, color: accent.hex),
              ),
              if (items.length > 1) ...[
                const Spacer(),
                Text('共 ${items.length} 题', style: ts(11.5, color: C.text3)),
              ],
            ],
          ),
          const SizedBox(height: 7),
          for (var qi = 0; qi < items.length; qi++) ...[
            if (qi > 0) const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    qi == 0 ? items[qi].text : '${qi + 1}. ${items[qi].text}',
                    key: ValueKey(
                      qi == 0 ? 'ask-user-question' : 'ask-user-question-$qi',
                    ),
                    style: ts(14, color: C.text, w: FontWeight.w500, h: 1.55),
                  ),
                ),
                if (items.length > 1 || items[qi].multi) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: C.fill,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      items[qi].multi ? '多选' : '单选',
                      style: ts(10.5, color: C.text3),
                    ),
                  ),
                ],
              ],
            ),
            if (items[qi].options.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (var oi = 0; oi < items[qi].options.length; oi++)
                optionRow(qi, oi, items[qi], items[qi].options[oi]),
            ] else if (!answered) ...[
              const SizedBox(height: 4),
              TextField(
                key: ValueKey('ask-user-input-$qi'),
                controller: _ctrls[qi],
                enabled: canInteract,
                maxLines: 2,
                minLines: 1,
                style: ts(13.5, color: C.text),
                decoration: InputDecoration(
                  hintText: '请输入你的回答',
                  hintStyle: ts(12.5, color: C.text3),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: BorderSide(color: C.lineSoft),
                  ),
                ),
              ),
              const SizedBox(height: 6),
            ],
          ],
          if (answered)
            Padding(
              padding: EdgeInsets.only(
                top: items.first.options.isEmpty ? 8 : 1,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(LucideIcons.check, size: 13, color: C.text3),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '已回复：${m.askAnswer.trim()}',
                      key: const ValueKey('ask-user-answer'),
                      style: ts(11.5, color: C.text3, h: 1.5),
                    ),
                  ),
                ],
              ),
            )
          else if (multiMode && isLatest)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const ValueKey('ask-user-submit'),
                  onPressed: canInteract && _canSubmit ? _submit : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: accent.hex,
                    foregroundColor: accent.ink,
                    minimumSize: const Size(0, 42),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                  child: Text(widget.enabled ? '提交回答' : '正在整理…'),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Text(
                items.isEmpty || items.first.options.isEmpty
                    ? (widget.enabled ? '请在下方输入回答' : '正在整理问题…')
                    : (canInteract
                          ? '选择一个选项即可继续对话，也可以直接输入你的回答'
                          : (isLatest ? '正在整理选项…' : '该问题已过期，可在下方继续提问')),
                style: ts(11.5, color: C.text3, h: 1.5),
              ),
            ),
        ],
      ),
    );
  }
}

/* AI 文本（无气泡），可选函数图像与失败附注 */
class AiTextBlock extends StatelessWidget {
  final ChatMsg m;
  final bool showPlot;
  final String? note;

  /// 长按 / 右键消息回调（参数为指针全局坐标），由消息列表弹出操作菜单
  final void Function(Offset globalPosition)? onMessageLongPress;

  const AiTextBlock(
    this.m, {
    Key? key,
    this.showPlot = true,
    this.note,
    this.onMessageLongPress,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // 请求失败：显示红色错误卡片，不当作 AI 回复（无图像、无操作栏）
    if (m.error) {
      final errCard = Container(
        key: const ValueKey('ai-error'),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: const Color(0x1AFF6B5E),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: C.redSoft.withOpacity(0.45)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(LucideIcons.circleAlert, size: 16, color: C.redSoft),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(m.text, style: ts(13, color: C.redSoft, h: 1.55)),
            ),
          ],
        ),
      );
      // 思考过程已经生成但正文失败时，保留可展开的思考面板，避免「思考完直接被打断」
      if (m.reasoning.trim().isEmpty) return errCard;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [ThinkingPanel(m), errCard],
      );
    }
    final children = <Widget>[];
    if (m.reasoning.trim().isNotEmpty) {
      children.add(ThinkingPanel(m));
    }
    final cards = showPlot
        ? (List<HtmlCard>.of(m.cards)
            ..sort((a, b) => a.offset.compareTo(b.offset)))
        : <HtmlCard>[];
    void addText(String raw, {bool typing = false}) {
      final t = raw.trim();
      if (t.isEmpty) return;
      final blank = m.pending && m.thinking && t == '正在思考…';
      if (blank) {
        children.add(Text(t, style: ts(14.5, color: C.body, h: 1.78)));
      } else if (typing) {
        // 流式输出中：已完成的段落冻结缓存，只重解析末尾正在输出的部分
        children.add(
          StreamMdText(
            t,
            size: 14.5,
            color: C.body,
            height: 1.78,
            typing: true,
          ),
        );
      } else {
        children.add(
          MdText(t, size: 14.5, color: C.body, height: 1.78, typing: false),
        );
      }
    }

    if (cards.isEmpty) {
      if (m.text.isNotEmpty) addText(m.text, typing: m.typing);
    } else {
      // 卡片按 offset 与正文交错展示：正文 → 卡片 → 正文…
      var pos = 0;
      for (var ci = 0; ci < cards.length; ci++) {
        final c = cards[ci];
        final off = c.offset.clamp(pos, m.text.length);
        addText(m.text.substring(pos, off));
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: InlineHtmlCard(c, key: ValueKey('inline-card-$ci')),
          ),
        );
        pos = off;
      }
      addText(m.text.substring(pos), typing: m.typing);
    }
    if (m.actionUrl.trim().isNotEmpty) {
      final url = m.actionUrl.trim();
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Semantics(
            link: true,
            label: '打开 $url',
            child: GestureDetector(
              key: const ValueKey('moyu-action-link'),
              behavior: HitTestBehavior.opaque,
              onTap: () => AppScope.read(context).openSheet('moyuIntro'),
              child: Text(
                '点击链接',
                style: ts(
                  14,
                  color: AppScope.read(context).accent.hex,
                  h: 1.6,
                ).copyWith(decoration: TextDecoration.underline),
              ),
            ),
          ),
        ),
      );
    }
    if (showPlot &&
        (m.askItems.isNotEmpty || m.askQuestion.trim().isNotEmpty)) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: AskUserCard(m, enabled: !m.typing && !m.pending),
        ),
      );
    }
    if (showPlot && m.html.trim().isNotEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: HtmlCodeBlock(
            m.html,
            key: const ValueKey('ai-html-block'),
            title: m.htmlTitle,
            typing: m.typing,
          ),
        ),
      );
    }
    if (showPlot && m.plot != null && !m.typing) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: PlotCard(m.plot!),
        ),
      );
    }
    if (showPlot && m.reportTool != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: ReportToolCard(m),
        ),
      );
    }
    if (showPlot && m.uploadRequest != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: UploadRequestCard(m),
        ),
      );
    }
    if (note != null && note!.isNotEmpty && !m.typing) {
      // 常驻灰条：例如「本地示例回复（未配置 API）」，避免误当成真实 AI 结果
      children.add(
        Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: C.fill,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: C.lineSoft),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.info, size: 12, color: C.text3),
              const SizedBox(width: 5),
              Flexible(
                child: Text(note!, style: ts(11, color: C.text2, h: 1.5)),
              ),
            ],
          ),
        ),
      );
    }
    if (m.hasTokens && !m.typing && !m.pending) {
      children.add(TokenUsageLine(m));
    }
    // 工具调用 / 自检 / 续写占位：还没有正文内容时也给出明确状态，
    // 避免长时间看不到任何变化、误以为 AI 没有输出
    final status = m.toolStatus.trim();
    if (status.isNotEmpty) {
      if (children.isNotEmpty) {
        children.add(const SizedBox(height: 8));
      }
      children.add(ToolActivityHint(status));
    }
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
    final onLongPress = onMessageLongPress;
    if (onLongPress == null) return body;
    return GestureDetector(
      key: ValueKey('ai-dev-${m.logId.isNotEmpty ? m.logId : m.text.hashCode}'),
      behavior: HitTestBehavior.translucent,
      onLongPressStart: (d) => onLongPress(d.globalPosition),
      onSecondaryTapDown: (d) => onLongPress(d.globalPosition),
      child: body,
    );
  }
}

/// 工具调用 / 自检 / 续写阶段的占位提示：转动的加载图标 + 状态文案。
/// 用定时器分帧旋转（而不是常驻 Ticker），既能明确传达「还在生成」，
/// 又不会像逐帧动画那样持续占用渲染管线。
class ToolActivityHint extends StatefulWidget {
  final String text;
  const ToolActivityHint(this.text, {Key? key}) : super(key: key);

  @override
  State<ToolActivityHint> createState() => _ToolActivityHintState();
}

class _ToolActivityHintState extends State<ToolActivityHint> {
  static const _frames = 8;
  Timer? _timer;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted) return;
      setState(() => _step = (_step + 1) % _frames);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const ValueKey('ai-tool-status'),
      mainAxisSize: MainAxisSize.min,
      children: [
        RepaintBoundary(
          child: Transform.rotate(
            angle: _step * (2 * math.pi / _frames),
            child: Icon(LucideIcons.loaderCircle, size: 13, color: C.text2),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(widget.text, style: ts(13, color: C.text2, h: 1.5)),
        ),
      ],
    );
  }
}

/// 函数图像卡片：右上角角标展示图像信息，点击进入全屏查看（拖动 / 缩放）
class PlotCard extends StatelessWidget {
  final String kind;
  final Color? accent;
  const PlotCard(this.kind, {Key? key, this.accent}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accentHex = accent ?? AppScope.read(context).accent.hex;
    final spec = PlotSpec.tryParse(kind);
    if (spec == null) return const SizedBox.shrink();
    final info = spec.info;
    return Semantics(
      button: true,
      label: '查看函数图像，$info',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showPlotViewer(context, kind, accent: accentHex),
        child: Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: AspectRatio(
              aspectRatio: PlotView.cardAspect(spec),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: PlotView(kind, accentColor: accentHex),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 216),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x8C0A0A0C),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: PlotFormula(
                            spec,
                            key: const ValueKey('plot-formula-card'),
                            fontSize: 10.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
