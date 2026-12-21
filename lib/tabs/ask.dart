import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../chat.dart';
import '../engine.dart';
import '../image_sheet.dart';
import '../image_viewer.dart';
import '../drawer_swipe.dart';
import '../responsive.dart';
import '../state.dart';
import '../theme.dart';
import '../voice_overlay.dart';
import '../widgets.dart';

class AskTab extends StatefulWidget {
  final AppState app;
  const AskTab(this.app, {Key? key}) : super(key: key);

  @override
  State<AskTab> createState() => _AskTabState();
}

class _AskTabState extends State<AskTab> {
  final _scroll = ScrollController();
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _inited = false;
  int _sig = -1;
  int _sigFocus = -1;
  /// 每条消息的 GlobalKey，供抽屉定位使用
  final Map<int, GlobalKey> _msgKeys = <int, GlobalKey>{};

  /// 微信式加号面板是否展开（在输入栏下方内联展开）
  bool _panelOpen = false;

  void _closePanel() {
    if (!_panelOpen) return;
    if (mounted) setState(() => _panelOpen = false);
  }

  @override
  void initState() {
    super.initState();
    // 点输入框聚焦时收起加号面板，和微信一致
    _focus.addListener(() {
      if (_focus.hasFocus && _panelOpen) _closePanel();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (!_inited) {
      _inited = true;
      _input.addListener(() {
        if (app.ask.input != _input.text) {
          app.ask.input = _input.text;
          // 输入内容变化立刻重建：+/发送按钮随文字实时切换，无需等失焦
          if (mounted) setState(() {});
        }
        // 开始打字后加号变成发送按钮，面板随之收起
        if (_panelOpen && _input.text.trim().isNotEmpty) _closePanel();
      });
    }
    if (_input.text != app.ask.input) {
      _input.value = TextEditingValue(
          text: app.ask.input,
          selection: TextSelection.collapsed(offset: app.ask.input.length));
    }
    var s =
        app.ask.messages.length * 7 + (app.ask.pendingImage.isEmpty ? 0 : 3);
    for (final m in app.ask.messages) {
      s += m.text.length + (m.typing ? 1 : 0) + (m.plot != null ? 5 : 0);
    }
    if (_msgKeys.length > app.ask.messages.length) {
      _msgKeys.removeWhere((k, _) => k >= app.ask.messages.length);
    }
    final focus = app.ask.focusIndex;
    if (s != _sig || focus != _sigFocus) {
      _sig = s;
      _sigFocus = focus;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
        if (focus >= 0 && focus < app.ask.messages.length) {
          final key = _msgKeys[focus];
          final ctx = key?.currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(ctx,
                alignment: 0.15,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic);
            return;
          }
        }
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    final listening = app.voice.active && app.voice.target == 'ask';
    final hasText = app.ask.input.trim().isNotEmpty;
    final msgs = app.ask.messages;
    final showPanel =
        _panelOpen && !hasText && app.ask.pendingImage.isEmpty;
    // 内容列宽与「编辑资料」等设置页一致（kSheetMaxWidth = 720），左右留白对称
    return MaxWidthFrame(
      maxWidth: kSheetMaxWidth,
      child: Column(
        children: [
          MHead(
          left: RoundBtn(
            icon: LucideIcons.menu,
            tooltip: '任务列表',
            onTap: () {
              app.drawerOpen = true;
              app.touch();
            },
          ),
          title: '答疑',
          onTitleTap: () => app.openSheet('more'),
          right: RoundBtn(
              icon: LucideIcons.plus, tooltip: '新对话', onTap: app.clearAsk),
        ),
        Expanded(
          child: DrawerSwipeArea(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _closePanel,
              child: ListView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                children: [
                  if (app.needsSetup) SetupBanner(app),
                  if (app.ask.inputError.isNotEmpty)
                    InputErrorNote(
                      app.ask.inputError,
                      title: '无法辨认图片内容',
                      onDismiss: () {
                        app.ask.inputError = '';
                        app.touch();
                      },
                    ),
                  for (var i = 0; i < msgs.length; i++) _buildMsg(app, i),
                  if (msgs.length <= 1) _suggests(app),
                ],
              ),
            ),
          ),
        ),
        const AiDisclaimer(),
        Container(
          color: C.bg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (app.ask.pendingImage.isNotEmpty) _pending(app),
                    Container(
                      constraints: const BoxConstraints(minHeight: 52),
                      padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                      decoration: BoxDecoration(
                        color: C.composer,
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: C.line),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          HoldToTalk(app, 'ask'),
                          Expanded(
                            child: PlainInput(
                              controller: _input,
                              focusNode: _focus,
                              hint: listening ? '正在听…' : '发消息…',
                              // 每次输入（打字/粘贴/语音填入/清空）都立即重建，
                              // +/发送按钮随文字实时切换，绝不等待失焦。
                              onChanged: (_) {
                                if (mounted) setState(() {});
                              },
                              onSubmitted: (_) {
                                _closePanel();
                                app.sendAsk();
                              },
                            ),
                          ),
                          if (!hasText && app.ask.pendingImage.isEmpty)
                            Semantics(
                              button: true,
                              label: showPanel ? '收起添加面板' : '添加图片',
                              child: GestureDetector(
                                key: const ValueKey('ask-add-btn'),
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  FocusManager.instance.primaryFocus
                                      ?.unfocus();
                                  setState(() => _panelOpen = !_panelOpen);
                                },
                                child: SizedBox(
                                  width: 38,
                                  height: 38,
                                  child: AnimatedRotation(
                                    turns: showPanel ? 0.125 : 0,
                                    duration:
                                        const Duration(milliseconds: 180),
                                    curve: Curves.easeOutCubic,
                                    child: Icon(LucideIcons.plus,
                                        size: 24, color: C.strong),
                                  ),
                                ),
                              ),
                            )
                          else
                            Semantics(
                              button: true,
                              enabled: !app.ask.asking,
                              label: '发送',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: app.ask.asking
                                    ? null
                                    : () {
                                        _closePanel();
                                        app.sendAsk();
                                      },
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                      color: accent.hex,
                                      shape: BoxShape.circle),
                                  child: Icon(LucideIcons.arrowUp,
                                      size: 20, color: accent.ink),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // 微信式加号面板：在输入栏正下方展开，消息区被向上压缩
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: showPanel
                    ? AddGridPanel(
                        onPick: (s) {
                          _closePanel();
                          app.pickAskImage(source: s);
                        },
                      )
                    : const SizedBox(width: double.infinity, height: 0),
              ),
            ],
          ),
        ),
      ],
      ),
    );
  }

  Widget _pending(AppState app) {
    final bytes = decodeDataUrl(app.ask.pendingImage);
    return Padding(
      padding: const EdgeInsets.only(left: 6, bottom: 8),
      child: SizedBox(
        width: 58,
        height: 58,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (bytes != null)
              Semantics(
                button: true,
                label: '查看待发送图片',
                child: GestureDetector(
                  key: const ValueKey('ask-pending-image'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => showImageViewer(context, app.ask.pendingImage,
                      tag: '待发送图片'),
                  child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(bytes,
                          width: 58, height: 58, fit: BoxFit.cover)),
                ),
              ),
            Positioned(
              top: -6,
              right: -6,
              child: Semantics(
                button: true,
                label: '移除待发送图片',
                child: GestureDetector(
                  key: const ValueKey('ask-remove-pending-image'),
                  onTap: () {
                    app.ask.pendingImage = '';
                    app.touch();
                  },
                  child: Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration:
                        BoxDecoration(color: C.red, shape: BoxShape.circle),
                    child: const Icon(LucideIcons.x,
                        size: 13, color: Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMsg(AppState app, int i) {
    final m = app.ask.messages[i];
    final msgKey = _msgKeys.putIfAbsent(i, () => GlobalKey(debugLabel: 'ask-msg-$i'));
    if (m.role == 'ai') {
      return Padding(
        key: msgKey,
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AiTextBlock(m, note: m.note),
            if (!m.typing && i > 0)
              MsgOpsRow([
                MsgOp(LucideIcons.copy, () => app.copyMsg(m)),
                MsgOp(LucideIcons.thumbsUp,
                    () => app.setMsgFeedback(m, 'up'),
                    on: m.feedback == 'up'),
                MsgOp(LucideIcons.thumbsDown,
                    () => app.setMsgFeedback(m, 'down'),
                    on: m.feedback == 'down'),
                MsgOp(LucideIcons.share, () => app.shareMsg(m)),
              ]),
          ],
        ),
      );
    }
    return Padding(
        key: msgKey,
        padding: const EdgeInsets.only(bottom: 18), child: UserBubble(m));
  }

  Widget _suggests(AppState app) {
    final accent = app.accent;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: LayoutBuilder(builder: (context, box) {
        // 列宽收窄为 720 后（内容区 688），两列布局断点相应下调
        final twoCol = box.maxWidth >= 600;
        final itemW = twoCol ? (box.maxWidth - 10) / 2 : box.maxWidth;
        final header = Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
          child: Text('推荐提问', style: ts(12, color: C.text3)),
        );
        final cards = <Widget>[
          for (final s in kAskSuggests)
            Semantics(
              button: true,
              label: '${s.tag}：${s.text}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _closePanel();
                  app.sendAsk(s.text);
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  decoration: BoxDecoration(
                    color: C.card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: C.lineSoft),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.tag,
                                style: ts(10.5,
                                    w: FontWeight.w600, color: accent.hex)),
                            const SizedBox(height: 4),
                            Text(s.text,
                                style: ts(14.5, color: C.body, h: 1.45)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Icon(LucideIcons.chevronRight,
                          size: 16, color: C.faint),
                    ],
                  ),
                ),
              ),
            ),
        ];
        if (!twoCol) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              for (final c in cards)
                Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: SizedBox(width: itemW, child: c),
                ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            Wrap(
              spacing: 10,
              runSpacing: 9,
              children: [
                for (final c in cards) SizedBox(width: itemW, child: c),
              ],
            ),
          ],
        );
      }),
    );
  }
}
