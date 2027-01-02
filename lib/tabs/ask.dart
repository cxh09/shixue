import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../chat.dart';
import '../engine.dart';
import '../html_runner.dart';
import '../image_sheet.dart';
import '../image_viewer.dart';
import '../models.dart';
import '../new_tools.dart';
import '../drawer_swipe.dart';
import '../responsive.dart';
import '../share_card.dart';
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

/// 答疑页界面展示快照：基础字段字符串 + 每条消息签名列表。
/// 比较时复用未变化消息的签名字符串实例，绝大多数比较是同一对象引用，开销很低。
class _UiSnap {
  final String base;
  final List<String> sigs;

  const _UiSnap(this.base, this.sigs);

  bool sameAs(_UiSnap other) {
    if (!identical(base, other.base) && base != other.base) return false;
    if (sigs.length != other.sigs.length) return false;
    for (var i = 0; i < sigs.length; i++) {
      final a = sigs[i];
      final b = other.sigs[i];
      if (!identical(a, b) && a != b) return false;
    }
    return true;
  }
}

/// 列表为空时占位用的空消息（仅用于填充定长列表，不会被读取）
final ChatMsg _emptyMsg = ChatMsg(role: 'ai', text: '');

class _AskTabState extends State<AskTab> {
  /// 进入会话后把列表预挂载范围放大，保证消息里的网页卡片全部入队逐个加载；
  /// 流式生成期间收回默认值，避免每帧花时间遍历整段历史消息。
  static const double _allCardsCacheExtent = 200000;

  /// 以底部为锚点的控制器：内容高度变化时在同一帧布局内同步贴底（见文件末尾）
  late final _scroll = _BottomAnchorController(
    shouldPin: () => _stickBottom && !_pinDuringJump,
  );
  final _input = ImeTextController();
  final _focus = FocusNode();
  // 输入内容变化时只通知输入栏右侧的按钮区切换（+ ↔ 发送），
  // 不再重建整个页面（消息列表与其中图片保持不动，避免输入时抖动）。
  final ValueNotifier<int> _inputRev = ValueNotifier<int>(0);

  /// 是否显示「回到底部」悬浮按钮（用户上滑离开底部时出现）
  final ValueNotifier<bool> _showToBottom = ValueNotifier<bool>(false);

  /// 是否把列表预挂载范围放大到整段会话：仅当会话里确实有网页卡片时才为 true，
  /// 让网页卡片挂载并进入加载队列；全部开始加载后收回默认范围。
  /// 没有卡片的会话保持默认预挂载范围，切换会话不会同时解码全部历史图片。
  bool _expandAllCards = false;
  bool _collapseScheduled = false;
  bool _inited = false;
  int _sig = -1;
  // 用于消息缓存指纹的新状态快照（上传卡片收集器 / 单价设置）
  ChatMsg? appUploadTarget;
  int appUploadImagesLen = 0;
  int appUploadDocsLen = 0;
  int _priceHash = 0;
  // 是否跟随最新内容自动滚动到底部：用户手动上滑查看历史后停止跟随，
  // 避免流式输出时每来一个字就把列表拽回底部、打断阅读和滚动手势。
  bool _stickBottom = true;
  bool _scrollScheduled = false;

  /// 切换会话后持续若干帧把列表钉在底部：ListView 对未测量的长消息使用估算高度，
  /// 初次跳到底部后真实高度逐帧修正会带动 maxScrollExtent 变化，若只跳一次就会
  /// 出现先跳到底又停在中间、再跳一次的「上串下跳」。钉住这几帧消除这个抖动；
  /// 用户一旦手动拖动列表立即取消。
  int _pinBottomTicks = 0;
  String _lastSession = '';
  int _lastCount = 0;

  /// 点击「回到底部」的平滑滚动动画期间暂停布局期同步贴底，避免动画被首帧直接拉到底
  bool _pinDuringJump = false;

  /// 微信式加号面板是否展开（在输入栏下方内联展开）
  bool _panelOpen = false;

  AppState? _app;
  bool _active = true;
  bool _dirtyHidden = false;
  _UiSnap? _uiSnap;
  String _themeKey = '';
  List<String> _currentMsgSigs = <String>[];
  List<int> _msgFps = <int>[];
  List<ChatMsg> _sigMsgRefs = <ChatMsg>[];
  List<ChatMsg>? _sigMsgsRef;
  bool _sigAsking = false;

  // 历史消息缓存：流式输出只更新正在变化的那一条，其余消息复用同一 Widget 实例，
  // Flutter 对相同实例会直接跳过更新（避免每 40ms 重排整段历史 Markdown）。
  String _cacheSession = '';
  final List<ChatMsg> _cacheRefs = <ChatMsg>[];
  final List<String> _cacheSigs = <String>[];
  final List<Widget> _cacheViews = <Widget>[];

  // 顶部栏与输入区缓存：流式输出时输入框不重建，焦点与输入状态保持稳定
  Widget? _cachedHeader;
  String _headerSig = '';
  Widget? _cachedComposer;
  String _composerSig = '';

  /// 底部悬浮输入区（含免责声明）的实时高度，用于给消息列表留出底部内边距
  double _bottomH = 0;

  void _onBottomSize(Size s) {
    if (!mounted) return;
    final h = s.height;
    if ((h - _bottomH).abs() < 0.5) return;
    setState(() => _bottomH = h);
  }

  /// 加号面板与底部 Tab 栏状态联动：面板展开时底栏收起
  void _setPanel(bool open) {
    if (_panelOpen == open) return;
    widget.app.setAskPanelOpen(open);
    if (mounted) setState(() => _panelOpen = open);
  }

  void _closePanel() => _setPanel(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScrollChanged);
    htmlCardQueuePending.addListener(_onCardQueueChanged);
    // 点输入框聚焦时收起加号面板，和微信一致
    _focus.addListener(() {
      if (_focus.hasFocus && _panelOpen) _closePanel();
    });
  }

  void _onCardQueueChanged() => _scheduleCollapseCheck();

  /// 队列清空后延迟到帧末检查并收回预挂载范围（避免在布局过程中 setState）
  void _scheduleCollapseCheck() {
    if (!_expandAllCards || _collapseScheduled) return;
    _collapseScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _collapseScheduled = false;
      if (!mounted || !_expandAllCards) return;
      if (htmlCardQueuePending.value > 0 || widget.app.ask.asking) return;
      setState(() => _expandAllCards = false);
    });
  }

  void _onScrollChanged() {
    _updateToBottom();
  }

  /// 距底部较远且不在自动跟随状态时显示按钮；只通知按钮自身重建，不刷新整页。
  void _updateToBottom() {
    var show = false;
    if (!_stickBottom && _scroll.hasClients) {
      final pos = _scroll.position;
      if (pos.hasContentDimensions && pos.hasPixels) {
        show = pos.maxScrollExtent - pos.pixels > 120;
      }
    }
    if (show != _showToBottom.value) _showToBottom.value = show;
  }

  /// 点击悬浮按钮：平滑滚到最新消息，并恢复自动跟随
  void _jumpToBottom() {
    _stickBottom = true;
    _showToBottom.value = false;
    if (_scroll.hasClients && _scroll.position.hasContentDimensions) {
      final pos = _scroll.position;
      final target = pos.maxScrollExtent;
      final dist = (target - pos.pixels).abs();
      if (dist > 0.5) {
        final ms = (dist * 0.18).clamp(160, 320).round();
        _pinDuringJump = true;
        _scroll
            .animateTo(
              target,
              duration: Duration(milliseconds: ms),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              _pinDuringJump = false;
              if (!mounted) return;
              _stickBottom = true;
              _updateToBottom();
            });
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = ActiveScope.of(context);
    final app = AppScope.read(context);
    if (!identical(app, _app)) {
      _app?.removeListener(_onApp);
      _app = app;
      app.addListener(_onApp);
    }
    if (!_inited) {
      _inited = true;
      _input.addListener(_onInput);
    }
    _syncInputFromApp(app);
    if (_active) {
      _dirtyHidden = false;
      _syncThemeKey(app);
      _syncFollow(app, initial: _sig < 0);
      _uiSnap = _computeUiSnap(app);
    }
  }

  void _onInput() {
    final app = _app;
    if (app == null) return;
    final text = _input.text;
    if (app.ask.input != text) {
      app.ask.input = text;
      // 只刷新按钮区：+/发送随文字实时切换，无需等失焦
      _inputRev.value++;
    }
    // 开始打字后加号变成发送按钮，面板随之收起
    if (_panelOpen && text.trim().isNotEmpty) _closePanel();
  }

  void _syncInputFromApp(AppState app) {
    if (_input.text != app.ask.input) {
      _input.value = TextEditingValue(
        text: app.ask.input,
        selection: TextSelection.collapsed(offset: app.ask.input.length),
      );
    }
  }

  /// 应用状态变化：只在当前 Tab 激活且与当前页展示内容有关时才重建，
  /// 其余 Tab / 无关通知（如后台批改进度）直接忽略。
  void _onApp() {
    if (!mounted) return;
    if (!_active) {
      _dirtyHidden = true;
      return;
    }
    final app = _app;
    if (app == null) return;
    _syncInputFromApp(app);
    _syncThemeKey(app);
    _syncFollow(app, initial: false);
    final snap = _computeUiSnap(app);
    if (_uiSnap != null && snap.sameAs(_uiSnap!)) return;
    _uiSnap = snap;
    setState(() {});
  }

  void _syncThemeKey(AppState app) {
    final key =
        '${app.accent.hex.value}|${C.dark}|${app.devMode}|'
        '${app.settings.imeEnabled}|${app.demoMode}|${app.settings.perfMode}';
    if (key == _themeKey) return;
    _themeKey = key;
    _clearMessageCache();
    _cachedHeader = null;
    _cachedComposer = null;
    _composerSig = '';
  }

  void _clearMessageCache() {
    _cacheSession = '';
    _cacheRefs.clear();
    _cacheSigs.clear();
    _cacheViews.clear();
  }

  String _msgSig(
    ChatMsg m, {
    required bool isLast,
    required bool asking,
    AppState? app,
  }) {
    final b = StringBuffer()
      ..write(m.role)
      ..write('|')
      ..write(m.text.length)
      ..write(':')
      ..write(m.text.hashCode)
      ..write('|')
      ..write(m.docId)
      ..write('|')
      ..write(m.docName)
      ..write('|')
      ..write(m.reasoning.length)
      ..write(':')
      ..write(m.reasoning.hashCode)
      ..write('|')
      ..write(m.reasoningActive)
      ..write('|')
      ..write(m.reasoningMs)
      ..write('|')
      ..write(m.thinking)
      ..write('|')
      ..write(m.typing)
      ..write('|')
      ..write(m.pending)
      ..write('|')
      ..write(m.error)
      ..write('|')
      ..write(m.toolStatus)
      ..write('|')
      ..write(m.actionUrl)
      ..write('|')
      ..write(m.feedback)
      ..write('|')
      ..write(m.note)
      ..write('|')
      ..write(m.html.length)
      ..write(':')
      ..write(m.html.hashCode)
      ..write('|')
      ..write(m.htmlTitle)
      ..write('|')
      ..write(m.plot)
      ..write('|')
      ..write(m.askQuestion)
      ..write('|')
      ..write(m.askAnswer)
      ..write('|')
      ..write(m.askOptions.join('\u0001'))
      ..write('|')
      ..write(
        m.askItems
            .map((q) => '${q.text}:${q.multi}:${q.options.join(',')}')
            .join(';'),
      )
      ..write('|')
      ..write(m.logId)
      ..write('|')
      ..write(m.cards.length);
    for (final c in m.cards) {
      b
        ..write('|')
        ..write(c.title)
        ..write(':')
        ..write(c.offset)
        ..write(':')
        ..write(c.html.length)
        ..write(':')
        ..write(c.html.hashCode)
        ..write(':')
        ..write(c.image.hashCode)
        ..write(':')
        ..write(c.url.hashCode);
    }
    if (m.reportTool != null) {
      b
        ..write('|r')
        ..write(m.reportTool!.count)
        ..write(m.reportTool!.isExam)
        ..write(
          m.reportTool!.resolvedItems
              .map((e) => '${e.score}/${e.fullScore}/${e.errors.length}')
              .join(','),
        );
    }
    if (m.uploadRequest != null) {
      b
        ..write('|u')
        ..write(m.uploadRequest!.title)
        ..write(m.uploadRequest!.accept.join(','))
        ..write('|ua')
        ..write(m.uploadAnswer)
        ..write('|uc')
        ..write(m.uploadRequest != null && identical(app?.askUploadTarget, m))
        ..write(app?.askUploadImages.length ?? 0)
        ..write(app?.askUploadDocIds.length ?? 0);
    }
    if (m.toolEvents.isNotEmpty) {
      b
        ..write('|te')
        ..write(m.toolEvents.length)
        ..write(m.toolEvents.map((e) => e.name).join(','));
    }
    b
      ..write('|tk')
      ..write(m.tokPrompt)
      ..write(',')
      ..write(m.tokCompletion)
      ..write(',')
      ..write(m.tokReasoning)
      ..write('|sp')
      ..write(app?.settings.priceIn ?? 0)
      ..write(',')
      ..write(app?.settings.priceOut ?? 0)
      ..write('|uq')
      ..write(app?.askUploadImages.length ?? 0)
      ..write(app?.askUploadDocIds.length ?? 0)
      ..write(app?.askUploadText.text.isEmpty ?? true);
    if (m.askQuestion.trim().isNotEmpty) {
      b
        ..write('|q')
        ..write(asking)
        ..write(isLast);
    }
    // 最后一条消息在生成中 / 生成结束会切换是否显示操作栏，需纳入缓存签名
    if (isLast) {
      b
        ..write('|l')
        ..write(asking);
    }
    return b.toString();
  }

  /// 单条消息的轻量指纹：只做整数混合，不拼接字符串，用于快速判断消息是否变化
  static int _mix(int h, int v) => (h * 31 + v) & 0x3fffffff;

  int _msgFingerprint(ChatMsg m, {required bool isLast, required bool asking}) {
    var h = 17;
    h = _mix(h, m.role.hashCode);
    h = _mix(h, m.text.length);
    h = _mix(h, m.text.hashCode);
    h = _mix(h, m.docId.hashCode);
    h = _mix(h, m.docName.hashCode);
    h = _mix(h, m.reasoning.length);
    h = _mix(h, m.reasoning.hashCode);
    h = _mix(h, m.reasoningActive ? 1 : 0);
    h = _mix(h, m.reasoningMs);
    h = _mix(h, m.thinking ? 1 : 0);
    h = _mix(h, m.typing ? 1 : 0);
    h = _mix(h, m.pending ? 1 : 0);
    h = _mix(h, m.error.hashCode);
    h = _mix(h, m.toolStatus.hashCode);
    h = _mix(h, m.actionUrl.hashCode);
    h = _mix(h, m.feedback.hashCode);
    h = _mix(h, m.note.hashCode);
    h = _mix(h, m.html.length);
    h = _mix(h, m.html.hashCode);
    h = _mix(h, m.htmlTitle.hashCode);
    h = _mix(h, m.plot == null ? 0 : 1);
    h = _mix(h, m.askQuestion.hashCode);
    h = _mix(h, m.askAnswer.hashCode);
    h = _mix(h, m.askOptions.length);
    for (final o in m.askOptions) {
      h = _mix(h, o.hashCode);
    }
    h = _mix(h, m.logId.hashCode);
    h = _mix(h, m.reportTool == null ? 0 : m.reportTool!.count + 1);
    if (m.reportTool != null) {
      for (final e in m.reportTool!.resolvedItems) {
        h = _mix(h, e.score.hashCode);
        h = _mix(h, e.fullScore.hashCode);
        h = _mix(h, e.errors.length);
        h = _mix(h, e.stem.hashCode);
      }
    }
    h = _mix(
      h,
      m.uploadRequest == null
          ? 0
          : m.uploadRequest!.accept.join(',').hashCode + 1,
    );
    h = _mix(h, m.uploadRequest == null ? 0 : 1);
    h = _mix(h, m.uploadAnswer.hashCode);
    h = _mix(h, m.uploadRequest == null ? 0 : (appUploadTarget == m ? 1 : 0));
    h = _mix(h, appUploadImagesLen);
    h = _mix(h, appUploadDocsLen);
    h = _mix(h, m.toolEvents.length);
    h = _mix(h, m.tokPrompt);
    h = _mix(h, m.tokCompletion);
    h = _mix(h, m.tokReasoning);
    h = _mix(h, _priceHash);
    h = _mix(h, m.cards.length);
    for (final c in m.cards) {
      h = _mix(h, c.title.hashCode);
      h = _mix(h, c.offset);
      h = _mix(h, c.html.length);
      h = _mix(h, c.html.hashCode);
      h = _mix(h, c.image.hashCode);
      h = _mix(h, c.url.hashCode);
    }
    if (m.askQuestion.trim().isNotEmpty) {
      h = _mix(h, asking ? 3 : 5);
      h = _mix(h, isLast ? 7 : 11);
    }
    if (isLast) h = _mix(h, asking ? 13 : 17);
    return h;
  }

  /// 计算界面快照：基础字段全量计算；消息部分逐条用指纹比对，
  /// 只有变化的消息才重新生成签名字符串，流式输出时每帧仅重算最后一条，
  /// 不再反复拼接整段历史签名，减少字符串垃圾与主线程开销。
  _UiSnap _computeUiSnap(AppState app) {
    final msgs = app.ask.messages;
    final asking = app.ask.asking;
    final base = StringBuffer()
      ..write(app.currentAskId)
      ..write('|')
      ..write(asking)
      ..write('|')
      ..write(app.ask.inputError)
      ..write('|')
      ..write(app.needsSetup)
      ..write('|')
      ..write(app.demoMode)
      ..write('|')
      ..write(app.ask.pendingImages.length)
      ..write(':')
      ..write(app.ask.pendingImages.fold<int>(0, (h, s) => h ^ s.hashCode))
      ..write('|')
      ..write(
        app.ask.pendingDocs
            .map((d) => '${d.name}:${d.uploading}:${d.fileId}')
            .join(';'),
      )
      ..write('|')
      ..write(app.accent.hex.value)
      ..write('|')
      ..write(C.dark)
      ..write('|')
      ..write(app.devMode)
      ..write('|')
      ..write(app.settings.perfMode)
      ..write('|')
      ..write(app.pcActive)
      ..write('|')
      ..write(app.phoneSyncActive)
      ..write('|')
      ..write(app.settings.imeEnabled)
      ..write('|')
      ..write(app.askUploadText.text.isEmpty)
      ..write(app.askUploadText.text.hashCode)
      ..write('|')
      ..write(app.askUploadTarget == null ? 0 : app.askUploadTarget.hashCode)
      ..write('|')
      ..write(app.voice.active && app.voice.target == 'ask')
      ..write('|')
      ..write(app.settings.priceIn)
      ..write(',')
      ..write(app.settings.priceOut)
      ..write('|')
      ..write(app.ask.input.trim().isEmpty);
    appUploadTarget = app.askUploadTarget;
    appUploadImagesLen = app.askUploadImages.length;
    appUploadDocsLen = app.askUploadDocIds.length;
    _priceHash = Object.hash(
      app.settings.priceIn,
      app.settings.priceOut,
      app.settings.priceOut,
    );
    final n = msgs.length;
    final canReuse =
        identical(msgs, _sigMsgsRef) &&
        _sigAsking == asking &&
        _currentMsgSigs.length == n;
    final sigs = List<String>.filled(n, '');
    final fps = List<int>.filled(n, 0);
    final refs = List<ChatMsg>.filled(n, msgs.isEmpty ? _emptyMsg : msgs.first);
    for (var i = 0; i < n; i++) {
      final m = msgs[i];
      final isLast = i == n - 1;
      final fp = _msgFingerprint(m, isLast: isLast, asking: asking);
      if (canReuse && identical(_sigMsgRefs[i], m) && _msgFps[i] == fp) {
        sigs[i] = _currentMsgSigs[i];
      } else {
        sigs[i] = _msgSig(m, isLast: isLast, asking: asking, app: app);
      }
      fps[i] = fp;
      refs[i] = m;
    }
    _currentMsgSigs = sigs;
    _msgFps = fps;
    _sigMsgRefs = refs;
    _sigMsgsRef = msgs;
    _sigAsking = asking;
    return _UiSnap(base.toString(), sigs);
  }

  static bool _hasCards(List<ChatMsg> msgs) {
    for (final m in msgs) {
      if (m.cards.isNotEmpty || m.html.trim().isNotEmpty) return true;
    }
    return false;
  }

  void _syncFollow(AppState app, {required bool initial}) {
    if (initial || app.currentAskId != _lastSession) {
      _expandAllCards = _hasCards(app.ask.messages);
    }
    var s =
        app.currentAskId.hashCode ^
        (app.ask.messages.length * 7 + (app.ask.pendingImage.isEmpty ? 0 : 3));
    for (final m in app.ask.messages) {
      s +=
          (m.docId.isNotEmpty ? 13 : 0) +
          m.text.length +
          m.reasoning.length +
          m.html.length +
          m.htmlTitle.length +
          m.askQuestion.length +
          m.askAnswer.length +
          m.askOptions.length +
          (m.typing ? 1 : 0) +
          (m.plot != null ? 5 : 0) +
          m.toolStatus.length +
          m.toolStatus.hashCode +
          (m.cards.length > 0 ? 11 : 0) +
          (m.reportTool != null ? 17 : 0) +
          (m.uploadRequest != null ? 19 : 0) +
          m.uploadAnswer.length +
          m.tokPrompt +
          m.tokCompletion;
    }
    if (initial) {
      // 首次构建：欢迎页（只有欢迎语）停在顶部，避免自动滚到底把接入提示
      // 和欢迎语顶部裁掉；恢复的历史会话则直接定位到最新一条消息
      _sig = s;
      _lastSession = app.currentAskId;
      _lastCount = app.ask.messages.length;
      _stickBottom = true;
      if (app.ask.messages.length > 1) {
        _pinBottomTicks = 8;
        _scheduleFollow();
      }
      return;
    }
    // 切换会话或发送新消息：重新回到最新一条
    if (app.currentAskId != _lastSession) {
      _lastSession = app.currentAskId;
      _lastCount = app.ask.messages.length;
      _stickBottom = true;
      _pinBottomTicks = 8;
      _showToBottom.value = false;
    } else if (app.ask.messages.length != _lastCount) {
      _lastCount = app.ask.messages.length;
      _stickBottom = true;
    }
    if (s != _sig) {
      _sig = s;
      // 内容增长后 Markdown 高度可能下一帧才最终确定：钉住 2 帧保证贴底无缝隙
      if (_stickBottom && _pinBottomTicks < 2) _pinBottomTicks = 2;
      _scheduleFollow();
    }
  }

  void _scheduleFollow() {
    if ((!_stickBottom && _pinBottomTicks <= 0) || _scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || (!_stickBottom && _pinBottomTicks <= 0)) return;
      if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
      final pos = _scroll.position;
      if (pos.maxScrollExtent - pos.pixels > 0.5) {
        pos.jumpTo(pos.maxScrollExtent);
      }
      _updateToBottom();
      if (_pinBottomTicks > 0) {
        _pinBottomTicks--;
        // 继续监听下一帧，把估算高度修正带来的位置偏移也拉回底部
        _scheduleFollow();
      }
    });
  }

  bool _nearBottom() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) {
      return true;
    }
    final pos = _scroll.position;
    return pos.maxScrollExtent - pos.pixels <= 64;
  }

  @override
  void dispose() {
    if (_panelOpen) {
      _panelOpen = false;
      widget.app.setAskPanelOpen(false);
    }
    _app?.removeListener(_onApp);
    _app = null;
    htmlCardQueuePending.removeListener(_onCardQueueChanged);
    _scroll.dispose();
    _input.dispose();
    _focus.dispose();
    _inputRev.dispose();
    _showToBottom.dispose();
    super.dispose();
  }

  void _syncMessageCache(AppState app, List<ChatMsg> msgs) {
    if (_cacheSession != app.currentAskId || _cacheRefs.length > msgs.length) {
      _cacheSession = app.currentAskId;
      _cacheRefs.clear();
      _cacheSigs.clear();
      _cacheViews.clear();
      return;
    }
    for (var i = 0; i < _cacheRefs.length; i++) {
      if (!identical(_cacheRefs[i], msgs[i])) {
        _cacheRefs.removeRange(i, _cacheRefs.length);
        _cacheSigs.removeRange(i, _cacheSigs.length);
        _cacheViews.removeRange(i, _cacheViews.length);
        return;
      }
    }
  }

  Widget _cachedMsg(AppState app, int i) {
    final msgs = app.ask.messages;
    final m = msgs[i];
    var sig = i < _currentMsgSigs.length ? _currentMsgSigs[i] : '';
    if (sig.isEmpty) {
      sig = _msgSig(
        m,
        isLast: i == msgs.length - 1,
        asking: app.ask.asking,
        app: app,
      );
    }
    if (i < _cacheViews.length &&
        _cacheSigs[i] == sig &&
        identical(_cacheRefs[i], m)) {
      return _cacheViews[i];
    }
    final view = _buildMsg(app, i);
    if (i < _cacheViews.length) {
      _cacheRefs[i] = m;
      _cacheSigs[i] = sig;
      _cacheViews[i] = view;
    } else {
      _cacheRefs.add(m);
      _cacheSigs.add(sig);
      _cacheViews.add(view);
    }
    return view;
  }

  Widget _buildHeader(AppState app, Accent accent) {
    final key =
        '${accent.hex.value}|${C.dark}|${app.pcActive}|${app.phoneSyncActive}|${C.perfMode}';
    if (_cachedHeader != null && _headerSig == key) return _cachedHeader!;
    _headerSig = key;
    // 四个主 Tab 共用的顶部栏组件：与底部 Tab 栏同款悬浮磨砂胶囊 + 同参数玻璃带
    // （GlassVeil + GlassCapsule）。答疑页多出左侧「任务列表」与右侧手机联动/新对话。
    _cachedHeader = TabTopBar(
      key: const ValueKey('ask-top-bar'),
      capsuleKey: const ValueKey('ask-top-capsule'),
      title: '答疑',
      // 答疑页消息区含 WebView，无法参与 BackdropFilter，半透明底会透出网页白底，
      // 因此顶栏胶囊保持不透明实色底（其余三个 Tab 为真毛玻璃）。
      frosted: false,
      leading: RoundBtn(
        icon: LucideIcons.menu,
        tooltip: '任务列表',
        onTap: () {
          app.drawerOpen = true;
          app.touch();
        },
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 电脑模式：手机联动服务常驻，点按钮显示二维码；关闭窗口不会断开连接
          if (app.pcActive) ...[
            RoundBtn(
              key: const ValueKey('ask-phone-sync'),
              icon: LucideIcons.smartphone,
              tooltip: app.phoneSyncActive ? '手机联动服务已开启' : '手机联动',
              color: app.phoneSyncActive ? accent.hex : null,
              bg: app.phoneSyncActive ? accent.a(0.14) : null,
              semanticLabel: '手机联动',
              onTap: app.openPhoneSync,
            ),
            const SizedBox(width: 8),
          ],
          RoundBtn(
            icon: LucideIcons.plus,
            tooltip: '新对话',
            // 新建会话：旧会话保留，可在侧边栏随时切回
            onTap: app.newAskSession,
          ),
        ],
      ),
    );
    return _cachedHeader!;
  }

  Widget _buildComposer(
    BuildContext context,
    AppState app,
    Accent accent, {
    required bool showPanel,
    required bool listening,
  }) {
    // 不铺不透明底色：输入区整体透明，外层 ask-bottom-glass 渐变毛玻璃
    // 才能作用到免责声明与输入框四周，输入框本身也带半透明磨砂底 + 模糊。
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (app.ask.pendingImages.isNotEmpty ||
                  app.ask.pendingDocs.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (var i = 0; i < app.ask.pendingImages.length; i++)
                        _pending(app, app.ask.pendingImages[i], i),
                      for (var i = 0; i < app.ask.pendingDocs.length; i++)
                        _pendingDoc(app, app.ask.pendingDocs[i], i),
                    ],
                  ),
                ),
              // 大卡片输入框：上方多行文本区，下方工具栏（语音 / 模型 / 加号 / 发送）。
              // 与底部 Tab 栏胶囊同款的磨砂材质：半透明底 + 真实模糊，背后
              // 滚动的消息内容透出来被高斯模糊（性能模式自动降级为半透明底）。
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: C.dark
                      ? null
                      : const [
                          BoxShadow(
                            color: Color(0x12000000),
                            blurRadius: 18,
                            offset: Offset(0, 4),
                          ),
                        ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: GlassBlur(
                    sigma: 3,
                    child: Container(
                      decoration: BoxDecoration(
                        color: glassCapsuleFill(),
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: C.line),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                            child: PlainInput(
                              controller: _input,
                              focusNode: _focus,
                              hint: listening ? '正在聆听…' : '发消息…',
                              onSubmitted: (_) {
                                _closePanel();
                                app.sendAsk();
                              },
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(6, 2, 10, 8),
                            child: Row(
                              children: [
                                HoldToTalk(
                                  app,
                                  'ask',
                                  width: 40,
                                  height: 40,
                                  iconSize: 22,
                                ),
                                const SizedBox(width: 2),
                                const Spacer(),
                                _addButton(showPanel),
                                const SizedBox(width: 8),
                                _sendButton(app, accent),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        // 微信式加号面板：在输入栏正下方展开，消息区被向上压缩
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: showPanel
              ? AddGridPanel(
                  actions: askAddActions(app.pcActive),
                  onPick: (s) {
                    _closePanel();
                    if (s == 'doc') {
                      app.pickAskDoc();
                    } else if (s == 'phone') {
                      app.openPhoneSync();
                    } else {
                      app.pickAskImage(source: s);
                    }
                  },
                )
              : const SizedBox(width: double.infinity, height: 0),
        ),
      ],
    );
  }

  Widget _addButton(bool showPanel) {
    return Semantics(
      button: true,
      label: showPanel ? '收起添加面板' : '添加内容',
      child: GestureDetector(
        key: const ValueKey('ask-add-btn'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          FocusManager.instance.primaryFocus?.unfocus();
          _setPanel(!_panelOpen);
        },
        child: SizedBox(
          width: 40,
          height: 40,
          child: AnimatedRotation(
            turns: showPanel ? 0.125 : 0,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: Icon(LucideIcons.plus, size: 24, color: C.strong),
          ),
        ),
      ),
    );
  }

  /// 右侧发送/停止按钮：常驻圆形按钮，无内容时置灰不可点，有文字或附件后点亮。
  Widget _sendButton(AppState app, Accent accent) {
    if (app.ask.asking) {
      return Semantics(
        button: true,
        label: '停止生成',
        child: GestureDetector(
          key: const ValueKey('ask-stop'),
          behavior: HitTestBehavior.opaque,
          onTap: app.stopAsk,
          child: Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent.hex,
              shape: BoxShape.circle,
            ),
            child: Icon(LucideIcons.square, size: 14, color: accent.ink),
          ),
        ),
      );
    }
    return ValueListenableBuilder<int>(
      valueListenable: _inputRev,
      builder: (context, _, __) {
        final active =
            app.ask.input.trim().isNotEmpty ||
            app.ask.pendingImage.isNotEmpty ||
            app.ask.pendingDoc != null;
        final idleBg = C.dark
            ? const Color(0xFF33343A)
            : const Color(0xFFD7D7DC);
        final idleInk = C.dark ? const Color(0xFF8E8E97) : Colors.white;
        return Semantics(
          button: true,
          enabled: active,
          label: '发送',
          child: GestureDetector(
            key: const ValueKey('ask-send-btn'),
            behavior: HitTestBehavior.opaque,
            onTap: active
                ? () {
                    _closePanel();
                    app.sendAsk();
                  }
                : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? accent.hex : idleBg,
                shape: BoxShape.circle,
              ),
              child: Icon(
                LucideIcons.arrowUp,
                size: 20,
                color: active ? accent.ink : idleInk,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _cachedComposerWidget(
    BuildContext context,
    AppState app,
    Accent accent, {
    required bool showPanel,
    required bool listening,
  }) {
    final sig =
        '${app.ask.asking}|${app.ask.pendingImages.length}:'
        '${app.ask.pendingImages.fold<int>(0, (h, s) => h ^ s.hashCode)}|'
        '$showPanel|$listening|'
        '${app.settings.imeEnabled}|${accent.hex.value}|${C.dark}|${C.perfMode}|'
        '${app.pcActive}|${app.phoneSyncActive}|'
        '${app.settings.llmModel}|'
        '${app.ask.pendingDocs.map((d) => '${d.name}:${d.uploading}:${d.fileId}').join(';')}';
    if (_cachedComposer != null && _composerSig == sig) {
      return _cachedComposer!;
    }
    _composerSig = sig;
    _cachedComposer = _buildComposer(
      context,
      app,
      accent,
      showPanel: showPanel,
      listening: listening,
    );
    return _cachedComposer!;
  }

  @override
  Widget build(BuildContext context) {
    final app = _app ?? AppScope.read(context);
    final accent = app.accent;
    final listening = app.voice.active && app.voice.target == 'ask';
    final msgs = app.ask.messages;
    // 有已选图片 / 文档时仍允许展开加号面板继续追加附件
    final showPanel = _panelOpen;
    if (_expandAllCards && !app.ask.asking) _scheduleCollapseCheck();
    if (_active && _dirtyHidden) {
      _dirtyHidden = false;
      _syncThemeKey(app);
      _uiSnap = _computeUiSnap(app);
    }
    _syncMessageCache(app, msgs);
    // 内容列宽与「个人资料」等设置页一致（kSheetMaxWidth = 720），左右留白对称。
    // 横屏（平板端 UI）时消息列表铺满整屏，左右留白做成 ListView 的 padding，
    // 这样留白区域同样能拖动/惯性滚动；顶栏与输入框仍按内容列限宽居中。
    return LayoutBuilder(
      builder: (context, constraints) {
        // 横屏弹键盘时可用高度很小：优先保留消息列表与输入框，
        // 收起非必要的顶栏与免责声明，避免固定子项把 Column 撑溢出。
        final compactH = constraints.maxHeight < 340;
        final tinyH = constraints.maxHeight < 250;
        final side =
            AppLayout.of(context).isLandscape &&
                constraints.maxWidth > kSheetMaxWidth
            ? (constraints.maxWidth - kSheetMaxWidth) / 2
            : 0.0;
        // 答疑页布局：消息列表铺满整个内容区（上到状态栏背后、下到底部 Tab 栏背后），
        // 底部输入区为悬浮毛玻璃浮层：消息内容可从状态栏、胶囊四周、
        // 输入框与底栏背后穿过；首屏顶部用内边距让出状态栏 + 顶栏胶囊。
        final topPad = statusBarInset(context);
        final barInset = TabBarInset.of(context);
        final listBottom = 14 + _bottomH + barInset;
        return Stack(
          children: [
            Positioned.fill(
              child: ClipRect(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: DrawerSwipeArea(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: _closePanel,
                          child: NotificationListener<ScrollNotification>(
                            onNotification: (n) {
                              // 只在用户手势或惯性滚动时更新跟随状态：
                              // 离开底部即停止自动跟随，回到底部附近则恢复
                              if (n is ScrollUpdateNotification &&
                                  n.dragDetails != null) {
                                _pinBottomTicks = 0;
                              }
                              if ((n is ScrollUpdateNotification &&
                                      n.dragDetails != null) ||
                                  n is ScrollEndNotification) {
                                _stickBottom = _nearBottom();
                                _updateToBottom();
                              }
                              return false;
                            },
                            child: ListView.builder(
                              controller: _scroll,
                              cacheExtent: (app.ask.asking || !_expandAllCards)
                                  ? null
                                  : _allCardsCacheExtent,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: EdgeInsets.fromLTRB(
                                16 + side,
                                topPad + (tinyH ? 6 : kTabTopBarHeight + 6),
                                16 + side,
                                listBottom,
                              ),
                              // ListView.builder：惰性构建可视范围外不挂载，
                              // 配合每项 RepaintBoundary，在 Impeller 无光栅缓存的
                              // 环境下减少滚动时的重绘范围。
                              itemCount:
                                  msgs.length +
                                  (app.needsSetup ? 1 : 0) +
                                  (app.ask.inputError.isNotEmpty ? 1 : 0) +
                                  (msgs.length <= 1 ? 1 : 0),
                              itemBuilder: (context, index) {
                                var i = index;
                                if (app.needsSetup) {
                                  if (i == 0) return SetupBanner(app);
                                  i--;
                                }
                                if (app.ask.inputError.isNotEmpty) {
                                  if (i == 0) {
                                    return InputErrorNote(
                                      app.ask.inputError,
                                      title: '无法辨认图片内容',
                                      onDismiss: () {
                                        app.ask.inputError = '';
                                        app.touch();
                                      },
                                    );
                                  }
                                  i--;
                                }
                                if (i < msgs.length) {
                                  // Impeller 没有光栅缓存，滚动时整棵绘制列表逐帧重放；
                                  // 给每条消息单独包 RepaintBoundary，滚动/局部变更时
                                  // 未变化的兄弟层可以复用上一帧的 layer，不必整页重录。
                                  return RepaintBoundary(
                                    key: ObjectKey(msgs[i]),
                                    child: _cachedMsg(app, i),
                                  );
                                }
                                return _suggests(app);
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    // 回到最新消息：悬浮在输入区上方居中，距底部较远时淡入
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: _bottomH + barInset + 10,
                      child: Center(
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _showToBottom,
                          builder: (context, show, _) {
                            return IgnorePointer(
                              ignoring: !show,
                              child: AnimatedOpacity(
                                opacity: show ? 1 : 0,
                                duration: const Duration(milliseconds: 160),
                                curve: Curves.easeOut,
                                child: AnimatedScale(
                                  scale: show ? 1 : 0.86,
                                  duration: const Duration(milliseconds: 160),
                                  curve: Curves.easeOut,
                                  child: Semantics(
                                    button: true,
                                    label: '回到底部',
                                    child: GestureDetector(
                                      key: const ValueKey('ask-to-bottom'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: _jumpToBottom,
                                      child: Container(
                                        width: 44,
                                        height: 44,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: C.card,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: C.lineSoft,
                                            width: 0.8,
                                          ),
                                          boxShadow: const [
                                            BoxShadow(
                                              color: Color(0x24000000),
                                              blurRadius: 14,
                                              offset: Offset(0, 4),
                                            ),
                                          ],
                                        ),
                                        child: Icon(
                                          LucideIcons.chevronDown,
                                          size: 22,
                                          color: C.strong,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // 底部悬浮毛玻璃输入区（含免责声明）：与底栏同款灰底渐变毛玻璃，
            // 滚动内容穿透到浮层背后被模糊；bottom 让出实时可见的底部 Tab 栏。
            Positioned(
              left: 0,
              right: 0,
              bottom: barInset,
              child: _MeasureSize(
                onChange: _onBottomSize,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: IgnorePointer(
                        child: GlassVeil(
                          key: const ValueKey('ask-bottom-glass'),
                          tint: C.dark ? C.fill : C.card,
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          opacity: 0.55,
                          blur: 3,
                          steps: 6,
                          opaque: false,
                        ),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!compactH) const AiDisclaimer(),
                        MaxWidthFrame(
                          maxWidth: kSheetMaxWidth,
                          child: _cachedComposerWidget(
                            context,
                            app,
                            accent,
                            showPanel: showPanel,
                            listening: listening,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // 顶部悬浮胶囊栏（四个主 Tab 共用 TabTopBar）：悬浮在状态栏下方，
            // 胶囊之外的区域保持透明，滚动内容可直接延伸到状态栏背后。
            if (!tinyH)
              Positioned(
                top: topPad,
                left: 0,
                right: 0,
                child: _buildHeader(app, accent),
              ),
          ],
        );
      },
    );
  }

  Widget _pending(AppState app, String data, int index) {
    final bytes = decodeDataUrl(data);
    final imgKey = index == 0
        ? const ValueKey('ask-pending-image')
        : ValueKey('ask-pending-image-$index');
    final removeKey = index == 0
        ? const ValueKey('ask-remove-pending-image')
        : ValueKey('ask-remove-pending-image-$index');
    return SizedBox(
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
                key: imgKey,
                behavior: HitTestBehavior.opaque,
                onTap: () => showImageViewer(context, data, tag: '待发送图片'),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: DataImage(
                    data,
                    width: 58,
                    height: 58,
                    fit: BoxFit.cover,
                    cacheWidth: 174,
                  ),
                ),
              ),
            ),
          Positioned(
            top: -6,
            right: -6,
            child: Semantics(
              button: true,
              label: '移除待发送图片',
              child: GestureDetector(
                key: removeKey,
                onTap: () {
                  app.ask.pendingImages.remove(data);
                  app.touch();
                },
                child: Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: C.red,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    LucideIcons.x,
                    size: 13,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 待发送文档附件：上传/解析中显示转圈与「解析中…」，完成后显示文件图标
  Widget _pendingDoc(AppState app, DocAttachment d, int index) {
    return Container(
      key: index == 0
          ? const ValueKey('ask-pending-doc')
          : ValueKey('ask-pending-doc-$index'),
      padding: const EdgeInsets.fromLTRB(10, 6, 5, 6),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (d.uploading)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(LucideIcons.fileCheck2, size: 16, color: C.text2),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 168),
            child: Text(
              d.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ts(12.5, color: C.text),
            ),
          ),
          if (d.uploading)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Text(
                '解析中…',
                key: const ValueKey('ask-pending-doc-loading'),
                style: ts(11.5, color: C.text3),
              ),
            ),
          Semantics(
            button: true,
            label: '移除文档',
            child: GestureDetector(
              key: index == 0
                  ? const ValueKey('ask-remove-pending-doc')
                  : ValueKey('ask-remove-pending-doc-$index'),
              behavior: HitTestBehavior.opaque,
              onTap: () => app.removePendingDoc(d),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Icon(LucideIcons.x, size: 14, color: C.text3),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMsg(AppState app, int i) {
    final m = app.ask.messages[i];
    if (m.role == 'ai') {
      // 生成中（含工具调用 / 自检 / 续写）不展示复制点赞等操作栏，
      // 避免工具调用阶段看起来像「已经输出结束」
      final generating = app.ask.asking && i == app.ask.messages.length - 1;
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AiTextBlock(
              m,
              key: ObjectKey(m),
              note: m.note,
              onMessageLongPress: (pos) => _showMsgMenu(app, m, pos),
            ),
            if (!generating &&
                !m.typing &&
                !m.pending &&
                !m.reasoningActive &&
                !m.error &&
                (m.text.trim().isNotEmpty ||
                    m.askQuestion.trim().isNotEmpty ||
                    m.reportTool != null ||
                    m.cards.isNotEmpty) &&
                i > 0)
              MsgOpsRow([
                MsgOp(LucideIcons.copy, () => app.copyMsg(m)),
                MsgOp(
                  LucideIcons.thumbsUp,
                  () => app.setMsgFeedback(m, 'up'),
                  on: m.feedback == 'up',
                ),
                MsgOp(
                  LucideIcons.thumbsDown,
                  () => app.setMsgFeedback(m, 'down'),
                  on: m.feedback == 'down',
                ),
                MsgOp(
                  LucideIcons.share,
                  () => showMessageShareSheet(context, app, m),
                ),
              ], trailing: MsgCostChip(m)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: GestureDetector(
        key: ValueKey('user-msg-$i'),
        behavior: HitTestBehavior.opaque,
        onLongPressStart: (d) => _showMsgMenu(app, m, d.globalPosition),
        onSecondaryTapDown: (d) => _showMsgMenu(app, m, d.globalPosition),
        child: UserBubble(m),
      ),
    );
  }

  /// 长按消息弹出浮动操作菜单（复制 / 节选复制 / 再发送一次 / 分享；
  /// 开发者模式下额外提供「消息调试」）。
  Future<void> _showMsgMenu(AppState app, ChatMsg m, Offset globalPos) async {
    final items = <FloatingMenuItem>[
      FloatingMenuItem(
        id: 'copy',
        key: const ValueKey('msg-action-copy'),
        label: '复制内容',
        icon: LucideIcons.copy,
      ),
      FloatingMenuItem(
        id: 'select',
        key: const ValueKey('msg-action-select'),
        label: '节选复制',
        icon: LucideIcons.textSelect,
      ),
      FloatingMenuItem(
        id: 'resend',
        key: const ValueKey('msg-action-resend'),
        label: '再发送一次',
        icon: LucideIcons.send,
      ),
      FloatingMenuItem(
        id: 'share',
        key: const ValueKey('msg-action-share'),
        label: '分享',
        icon: LucideIcons.share,
      ),
      if (app.devMode && m.role == 'ai')
        FloatingMenuItem(
          id: 'debug',
          key: const ValueKey('msg-action-debug'),
          label: '消息调试',
          icon: LucideIcons.bug,
        ),
    ];
    final action = await showFloatingMenu(
      context,
      globalPos,
      items,
      menuKey: const ValueKey('msg-action-menu'),
      barrierLabel: '消息操作',
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'copy':
        app.copyMsg(m);
        break;
      case 'select':
        _showSelectCopy(app, m);
        break;
      case 'resend':
        await app.resendMessage(m);
        break;
      case 'share':
        await showMessageShareSheet(context, app, m);
        break;
      case 'debug':
        app.openDevMessage(m);
        break;
    }
  }

  /// 节选复制：弹出可滚动选择文本的面板，长按文字选择片段后使用系统复制
  void _showSelectCopy(AppState app, ChatMsg m) {
    final text = m.text.trim().isNotEmpty ? m.text : app.msgPlainText(m);
    trackModalRoute(
      Navigator.of(context, rootNavigator: true),
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (ctx) {
          final maxH = MediaQuery.of(ctx).size.height * 0.62;
          final bottom = MediaQuery.of(ctx).viewPadding.bottom;
          return ScrollConfiguration(
            behavior: const SheetScrollBehavior(),
            child: Container(
              key: const ValueKey('msg-select-copy-sheet'),
              constraints: BoxConstraints(maxHeight: maxH),
              padding: EdgeInsets.fromLTRB(18, 14, 12, 16 + bottom),
              decoration: BoxDecoration(
                color: C.sheetBg,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(18),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        '节选复制',
                        style: ts(16, w: FontWeight.w700, color: C.strong),
                      ),
                      const Spacer(),
                      Semantics(
                        button: true,
                        label: '复制全文',
                        child: GestureDetector(
                          key: const ValueKey('msg-select-copy-all'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            app.copyText(text, '已复制全文');
                            Navigator.of(ctx).pop();
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Text(
                              '复制全文',
                              style: ts(
                                12.5,
                                w: FontWeight.w600,
                                color: app.accent.hex,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Semantics(
                        button: true,
                        label: '关闭',
                        child: GestureDetector(
                          key: const ValueKey('msg-select-copy-close'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => Navigator.of(ctx).pop(),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              LucideIcons.x,
                              size: 17,
                              color: C.text3,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text('长按下方文字选择片段，再点复制', style: ts(11.5, color: C.text3)),
                  const SizedBox(height: 10),
                  Flexible(
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      // SelectionArea + Text 不内嵌 EditableText 的假 Scrollable，
                      // 垂直滑动直接交给外层列表，长按文字仍可框选复制。
                      child: SelectionArea(
                        child: Text(
                          text,
                          key: const ValueKey('msg-select-copy-text'),
                          style: ts(14.5, color: C.text, h: 1.7),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _suggests(AppState app) {
    final accent = app.accent;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: LayoutBuilder(
        builder: (context, box) {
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 13,
                    ),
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
                              Text(
                                s.tag,
                                style: ts(
                                  10.5,
                                  w: FontWeight.w600,
                                  color: accent.hex,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                s.text,
                                style: ts(14.5, color: C.body, h: 1.45),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Icon(
                          LucideIcons.chevronRight,
                          size: 16,
                          color: C.faint,
                        ),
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
        },
      ),
    );
  }
}

/// 以底部为锚点的滚动控制器。
///
/// ListView 对未测量的长消息使用估算高度，切换会话时若等到 postFrameCallback
/// 才 jumpTo 到底部，中间态会被绘制出来，形成「先跳到底、再上串下跳」的抖动。
/// 这里通过 [ScrollPosition.correctForNewDimensions] 在 RenderViewport 的布局
/// 循环内同帧把 offset 修正到新的 maxScrollExtent，返回 false 让同帧重新布局
/// 直到收敛，因此首帧绘制即为最终贴底位置，静态且无弹跳。
class _BottomAnchorController extends ScrollController {
  _BottomAnchorController({required this.shouldPin});

  final bool Function() shouldPin;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _BottomAnchorPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      shouldPin: shouldPin,
    );
  }
}

class _BottomAnchorPosition extends ScrollPositionWithSingleContext {
  _BottomAnchorPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    required this.shouldPin,
  });

  final bool Function() shouldPin;

  @override
  bool correctForNewDimensions(
    ScrollMetrics oldPosition,
    ScrollMetrics newPosition,
  ) {
    if (shouldPin() && newPosition.maxScrollExtent > pixels) {
      // 同帧把滚动位置推到最新底部；返回 false 触发 RenderViewport 立即重排
      correctPixels(newPosition.maxScrollExtent);
      return false;
    }
    return super.correctForNewDimensions(oldPosition, newPosition);
  }
}

/// 量测子树尺寸并在布局后回调（不参与绘制）：用于获取底部输入浮层的实时高度，
/// 供消息列表计算底部内边距，避免最后一条消息被输入区/底栏遮住。
class _MeasureSize extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onChange;
  const _MeasureSize({required this.onChange, required Widget child})
    : super(child: child);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMeasureSize renderObject,
  ) {
    renderObject.onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  ValueChanged<Size> onChange;
  Size? _last;
  _RenderMeasureSize(this.onChange);

  @override
  void performLayout() {
    super.performLayout();
    final s = size;
    if (_last == s) return;
    _last = s;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(s));
  }
}
