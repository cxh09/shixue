import 'dart:async';
import 'safe_log.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_nav.dart';
import 'engine.dart';
import 'ime/ime_controller.dart';
import 'ime/ime_engine.dart';
import 'llm.dart';
import 'models.dart';
import 'native.dart';
import 'phone_sync_html.dart';
import 'phone_sync_io.dart'
    if (dart.library.io) 'phone_sync_io.dart'
    if (dart.library.html) 'phone_sync_stub.dart'
    as phoneSync;
import 'plot.dart';
import 'pricing.dart';
import 'speech.dart';
import 'store.dart';
import 'theme.dart';

/// 请求是否因应用切到后台被打断（后台期间暂停超时、不自动重试）
bool _isInterrupted(Object e) => e is LlmException && e.message == '请求中断';

/// 在后台 isolate 序列化完整存储快照，避免大体积 base64 图片阻塞 UI 帧。
String _encodeSnapshotJson(Map<String, dynamic> snap) => jsonEncode(snap);

class ToastState {
  String text = '';
  String theme = 'default';
  bool show = false;
  int durationMs = 3000;

  /// 每次提示自增，供 UI 层识别「同一文案的重复提示」。
  int seq = 0;
}

class LlmTestState {
  bool loading = false;
  bool? ok;
  String message = '';
  List<String> models = [];
}

class VoiceState {
  /// 本次语音输入流程进行中（遮罩显示，直到取消、识别出错或出结果）
  bool active = false;

  /// 遮罩阶段：ready（已弹出、等待按住说话）| recording（按住收音中）| recognizing（松手等待识别）
  String phase = 'ready';

  /// 手指仍按住遮罩录音区（false 且 active=true 表示已松手、正在等待识别结果）
  bool holding = false;

  String target = '';

  /// 当前松手后执行的动作：cancel（取消）| done（完成，转成文字写入输入框）
  String choice = 'done';
  String preview = '';
}

class SingleState {
  bool loading = false;
  bool similarLoading = false;
  SingleForm form = SingleForm();
  SingleReport? report;
  List<ChatMsg> chat = [];
  String input = '';
  SessionSummary? summary;
  bool summarizing = false;
  bool thinking = false;

  /// AI 反馈「上传内容无法识别」时的说明；非空时不生成假报告，引导重新上传。
  String inputError = '';

  /// 批改请求失败（未配置 API / 调用出错）时的错误说明
  String requestError = '';
}

/// 待发送的文档附件：选择后立即上传到 Files API 解析，
/// 解析完成拿到 file_id 后才能随消息发送。
class DocAttachment {
  String name;
  int size;
  String purpose;
  String fileId;
  bool uploading;
  DocAttachment({
    required this.name,
    this.size = 0,
    this.purpose = '',
    this.fileId = '',
    this.uploading = true,
  });
  bool get ready => fileId.isNotEmpty;
}

class AskState {
  List<ChatMsg> messages = [ChatMsg(role: 'ai', text: kWarmWelcome)];
  String input = '';

  /// 待发送图片（最多 9 张，支持一次多选或连续追加）
  final List<String> pendingImages = <String>[];

  /// 待发送文档（可多个，各自独立上传解析）
  final List<DocAttachment> pendingDocs = <DocAttachment>[];

  /// 单值兼容读写：旧代码与测试仍可用 pendingImage / pendingDoc
  String get pendingImage => pendingImages.isEmpty ? '' : pendingImages.first;
  set pendingImage(String v) {
    pendingImages.clear();
    if (v.isNotEmpty) pendingImages.add(v);
  }

  DocAttachment? get pendingDoc =>
      pendingDocs.isEmpty ? null : pendingDocs.first;
  set pendingDoc(DocAttachment? v) {
    pendingDocs.clear();
    if (v != null) pendingDocs.add(v);
  }

  bool asking = false;

  /// 最近一次 AI 反馈「上传图片无法识别」的说明，用于顶部提示条；发送新消息时清空。
  String inputError = '';
}

class ExamState {
  bool loading = false;
  ExamForm form = ExamForm();
  ExamReport? report;

  /// AI 反馈「上传内容无法识别」时的说明。
  String inputError = '';

  /// 批改请求失败（未配置 API / 调用出错）时的错误说明
  String requestError = '';
}

class DailyState {
  int offset = 0;
  List<DailyQuestion>? ai;
  bool loading = false;

  /// 本次启动内最近两次换批的题干，用于避免连续重复
  final List<String> shownStems = <String>[];
}

class DeviceCap {
  final String name;
  final bool ok;
  final String detail;
  DeviceCap(this.name, this.ok, this.detail);
}

class DeviceInfo {
  String platform = '—';
  String screen = '—';
  String network = '—';
  String env = '—';
  String ua = '';
  List<DeviceCap> caps = [];
  int get okCount => caps.where((c) => c.ok).length;
}

/// 页面栈快照：记录一次进入子页面前的所在位置
class NavSnap {
  final String tab;
  final String mode;
  final String view;
  const NavSnap(this.tab, this.mode, this.view);
  bool same(NavSnap o) => tab == o.tab && mode == o.mode && view == o.view;
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState() {
    _device = DeviceInfo();
    Llm.debugSink = _onLlmLog;
    // AI 请求期间开启 Android 前台服务 + 唤醒锁，尽量保证切到后台后回复继续进行
    Llm.onGeneratingChanged = _syncGeneratingKeepAlive;
    // 上一条 AI 回复快照：供本轮 Show / Modify 工具引用（按当前在看的会话 / 讲题上下文）
    Llm.prevReplyContextProvider = _prevReplySnapshot;
    _initAskSessions();
  }

  /// 最近一条已完成且有内容的 AI 回复快照（答疑会话 / 讲题对话），没有则返回空串
  String _prevReplySnapshot() {
    List<ChatMsg>? list;
    if (tab == 'correct' && correctView == 'tutor' && single.chat.isNotEmpty) {
      list = single.chat;
    } else if (ask.messages.isNotEmpty) {
      list = ask.messages;
    }
    if (list == null) return '';
    for (var i = list.length - 1; i >= 0; i--) {
      final m = list[i];
      if (m.role != 'ai' || m.pending || m.typing || m.error) continue;
      return Llm.buildPrevReplySnapshot(m);
    }
    return '';
  }

  /* ---------------- 全局 UI 状态 ---------------- */
  /// 启动默认进入第一个 Tab「答疑」；返回键的根 Tab 同样是它
  static const String kRootTab = 'ask';
  String tab = kRootTab;
  bool drawerOpen = false;
  String sheet = '';
  final List<String> sheetBack = <String>[]; // 设置类页面的返回栈
  bool clearArmed = false;
  String correctMode = 'single'; // single | exam
  String correctView = 'idle'; // idle | input | report | tutor

  /* 页面栈：进入下一页时入栈，返回时逐层出栈；navSeq 变化驱动切换动画 */
  List<NavSnap> navStack = <NavSnap>[];
  int navSeq = 0;
  bool navBack = false;
  int tabDir = 1;
  String dailySub = 'rec'; // rec | weak
  String introFeedback = '';

  /// 扫码功能：最近一次识别到的原始内容（仅本次会话，关闭即清空）
  String scanRaw = '';

  /// 最近历史：识别成功或从历史点选时记录，最多保留 12 条
  List<String> scanHistoryItems = <String>[];
  static const int _kScanHistoryMax = 12;

  /// 「帮助与反馈」中用户提交的反馈记录（仅保存在本机，最多 30 条）
  List<Map<String, String>> feedbacks = <Map<String, String>>[];
  static const int _kFeedbackMax = 30;

  Profile profile = Profile();
  Profile profileDraft = Profile();

  /// 头像正在从相册选取 / 压缩，期间禁用头像按钮，避免重复弹选择器
  bool profileAvatarBusy = false;
  Memory memory = Memory();
  List<HistoryEntry> history = [];

  /// 错题本：AI show_report 批改报告中用户点「存入错题本」保存的条目
  List<MistakeEntry> mistakes = [];

  /// 收藏的 HTML 交互演示：运行页点星标收藏，在「应用 → 演示收藏」中再次运行
  List<HtmlFavorite> htmlFavs = [];

  /// 用户自己固定的个人描述：描述「我是什么样的人」，AI 每次请求都会阅读，但不可通过工具修改
  String personalDescription = '';

  /// Memory 工具维护的长期记忆：薄弱点（weakness）/ 偏好（preference）/ 其它备注（other）
  /// AI 可通过工具自行补充/修改，作为「薄弱点信息」展示
  List<AgentMemoryItem> agentMemoryNotes = [];
  int _memorySeq = 0;
  String currentId = '';
  int statsBytes = 0;
  String statsKb = '0.0';

  /* ---------------- ask_for_upload 上传卡片（收集用户补充上传的文字/图片/文档） ---------------- */
  /// 当前等待上传卡片提交的 AI 消息（为空表示没有待提交的上传卡片）
  ChatMsg? askUploadTarget;
  final TextEditingController askUploadText = TextEditingController();
  final List<String> askUploadImages = <String>[];

  /// 这些文档的 file_id 已由上传卡片内单独上传完成（不经过输入栏 pendingDocs）
  final List<String> askUploadDocIds = <String>[];
  final List<String> askUploadDocNames = <String>[];

  /// 从上传卡片提交：把文字/图片/文档直接作为下一条用户消息发送
  Future<void> submitUploadCard() async {
    final target = askUploadTarget;
    if (target == null || ask.asking) return;
    final txt = askUploadText.text.trim();
    if (txt.isEmpty && askUploadImages.isEmpty && askUploadDocIds.isEmpty) {
      _toast('请先上传或填写内容', 'warning');
      return;
    }
    final imgs = List<String>.from(askUploadImages);
    final docs = List<String>.from(askUploadDocIds);
    final names = List<String>.from(askUploadDocNames);
    askUploadText.clear();
    askUploadImages.clear();
    askUploadDocIds.clear();
    askUploadDocNames.clear();
    askUploadTarget = null;
    await _sendAsk(
      preset: txt.isEmpty ? (imgs.isNotEmpty ? '' : '请查看这份文档。') : txt,
      directImages: imgs.isEmpty ? null : imgs,
      directDocIds: docs.isEmpty ? null : docs,
      directDocName: names.join('、'),
    );
  }

  /// 上传卡片内选择图片（只收集，不直接发送）
  Future<void> pickUploadCardImage({String source = 'gallery'}) async {
    await pickAskImage(source: source, toComposer: false);
  }

  /// 上传卡片内选择文档：上传解析后收集 file_id
  Future<void> pickUploadCardDoc() async {
    if (ask.asking) {
      _toast('AI回复中', 'warning');
      return;
    }
    if (!settings.llmReady) {
      _toast('未接入模型', 'warning');
      return;
    }
    final List<PickedDoc> pickedList;
    try {
      if (pcActive) {
        final got = <PickedDoc>[];
        final r = await _desktopPhoneSync(
          title: '手机联动 · 上传文档',
          maxImages: 0,
          allowImages: false,
          allowFiles: true,
          allowText: false,
          closeOnFirst: false,
          onItem: (item) {
            if (item.kind == 'file' && item.bytes != null) {
              got.add(PickedDoc(
                item.name ?? 'file',
                Uint8List.fromList(item.bytes!),
              ));
              _ingestPickedDoc(got.last);
            }
          },
          onDelete: _removePhoneSyncItem,
        );
        // 弹层关闭后返回的收集结果只补充尚未处理过的（onItem 已实时处理）
        pickedList = got.isNotEmpty ? const <PickedDoc>[] : (r?.docs ?? const []);
      } else {
        final p = await AppStore.pickDocument();
        pickedList = p == null ? const [] : [p];
      }
    } catch (e) {
      _toast('文件读取失败', 'warning');
      return;
    }
    for (final p in pickedList) {
      if (p.bytes.isEmpty) continue;
      try {
        final up = await Llm.uploadDocument(
          settings,
          name: p.name,
          bytes: p.bytes,
          purpose: Llm.documentPurpose(p.name),
        );
        askUploadDocIds.add(up.id);
        askUploadDocNames.add(up.name);
        _toast('已上传 ${up.name}', 'success');
        _changed();
      } catch (e) {
        _toast(errText(e, max: 45), 'warning');
      }
    }
  }

  void removeUploadCardImage(int i) {
    if (i < 0 || i >= askUploadImages.length) return;
    askUploadImages.removeAt(i);
    _changed();
  }

  void removeUploadCardDoc(int i) {
    if (i < 0 || i >= askUploadDocIds.length) return;
    askUploadDocIds.removeAt(i);
    if (i < askUploadDocNames.length) askUploadDocNames.removeAt(i);
    _changed();
  }

  final VoiceState voice = VoiceState();
  final SingleState single = SingleState();
  final AskState ask = AskState();

  /// 答疑会话列表：每个会话包含多轮对话，侧边栏可切换
  List<AskSession> askSessions = <AskSession>[];
  String currentAskId = '';
  final ExamState exam = ExamState();
  final DailyState daily = DailyState();
  Settings settings = Settings();

  /// 内置输入法控制器（与设置里的 imeEnabled / imeLayout 保持同步）
  late final ImeController ime = ImeController();

  /// 答疑页加号面板是否展开（仅运行态，不参与持久化）。
  /// 展开时底部 Tab 栏同步隐藏，避免面板与底栏同时挤占输入区。
  final ValueNotifier<bool> askPanelOpen = ValueNotifier<bool>(false);

  void setAskPanelOpen(bool open) {
    if (_disposed || askPanelOpen.value == open) return;
    askPanelOpen.value = open;
  }

  /// 模型接入页的草稿副本：编辑期间只改草稿，点「保存设置」才提交
  Settings settingsDraft = Settings();
  LlmTestState llmTest = LlmTestState();
  final ToastState toast = ToastState();
  late DeviceInfo _device;

  int gradIdx = 0;

  /* ---------------- 开发者选项（关于软件页短按版本号 7 次解锁） ---------------- */
  final List<LlmLog> devLogs = [];
  String devSelectedLogId = '';
  ChatMsg? devSelectedMsg;
  int _versionTaps = 0;

  /// 查看「本次消耗」明细的消息（点击消息操作栏价格胶囊时设置）
  ChatMsg? costMsg;

  DeviceInfo get deviceInfo => _device;

  /// 主题固定为青绿色，历史保存的其它强调色也一律按青绿处理
  Accent get accent => Accent.byKey('green');

  /// 跟随系统时读取平台亮度；其余模式沿用原有语义（只有 light 为浅色）。
  bool get isDark {
    if (settings.theme == 'system') {
      return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark;
    }
    return settings.theme != 'light';
  }

  bool get devMode => settings.devMode;
  bool get devFps => settings.devFps;
  bool get devPerfCompact => settings.devPerfCompact;

  /// 演示模式：仅在开发者选项中开启后，未接入模型或调用失败时才使用本地示例数据
  bool get demoMode => settings.demoMode;

  /// 当前模式是否已完成配置（未完成时展示「未配置 API」并给引导）
  bool get needsSetup => !settings.ready;

  /// 能力可用状态：'setup' 表示尚未配置 API；'ok' 为完全可用。
  String capability(String feature) {
    return settings.llmReady ? 'ok' : 'setup';
  }

  String capabilityHint(String feature) {
    switch (capability(feature)) {
      case 'setup':
        return '未配置 API';
      default:
        return '';
    }
  }

  String get modeLabel => settings.statusLabel;
  int get accentIndex => kAccents.indexWhere((a) => a.key == settings.accent);

  /// 最近 7 天练过的题目标识，用于推荐去重
  Set<String> get _recentStems {
    final out = <String>{};
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    for (final h in history) {
      final t = DateTime.tryParse(h.time);
      if (t == null || t.isBefore(cutoff)) continue;
      final q = h.form['question']?.toString() ?? '';
      if (q.isNotEmpty) out.add(q.substring(0, q.length.clamp(0, 12)));
    }
    return out;
  }

  List<DailyQuestion> get dailyList {
    if (daily.ai != null && daily.ai!.isNotEmpty) {
      return daily.ai!.take(3).map((q) {
        final weak = memory.weak.contains(q.kp);
        return DailyQuestion(
          id: q.id,
          kp: q.kp,
          stem: q.stem,
          level: q.level,
          time: q.time,
          weak: weak,
          reason: q.reason.isEmpty ? 'AI 根据你的薄弱点推荐' : q.reason,
          subject: q.subject,
          answer: q.answer,
          analysis: q.analysis,
        );
      }).toList();
    }
    final excluded = _recentStems;
    excluded.addAll(daily.shownStems);
    final picked = pickDaily(
      pool: dailyPool(),
      points: memory.points,
      recentStems: excluded,
    );
    return picked.map((q) {
      final weak = memory.weak.contains(q.kp);
      final reason = weak
          ? '对应你的薄弱点「${q.kp}」，建议优先巩固'
          : '${q.subject} · ${q.kp}，轮换覆盖，避免只练熟悉题型';
      return DailyQuestion(
        id: q.id,
        kp: q.kp,
        stem: q.stem,
        level: q.level,
        time: q.time,
        weak: weak,
        reason: reason,
        subject: q.subject,
        answer: q.answer,
        analysis: q.analysis,
      );
    }).toList();
  }

  String get loadingSub {
    const singlePhrases = ['正在识别题目与作答步骤…', '对照评分细则逐步核对…', '匹配相似题，生成错因分析…'];
    const examPhrases = ['正在逐题核对作答内容…', '按评分回执计算各小题得分…', '汇总错因，生成整卷报告…'];
    final list = single.loading ? singlePhrases : examPhrases;
    return list[gradIdx % list.length];
  }

  bool get showTabbar => !(tab == 'correct' && correctView != 'idle');

  String get currentQuestionText {
    final f = single.form;
    final q = f.question.trim();
    if (q.isNotEmpty) return q.length > 26 ? '${q.substring(0, 26)}…' : q;
    if (f.qImg.isNotEmpty) return '你上传的题目照片';
    return '本次题目';
  }

  String get todayShort {
    final d = DateTime.now();
    String p(int n) => n.toString().padLeft(2, '0');
    return '${p(d.month)}-${p(d.day)}';
  }

  String get sheetTitle {
    const titles = {
      'settings': '模型接入',
      'products': '全部产物',
      'appearance': '外观选项',
      'data': '数据备份',
      'device': '设备检测',
      'profile': '个人资料',
      'about': '关于软件',
      'dev': '开发者选项',
      'devLogs': '请求日志',
      'devLog': '请求详情',
      'devMsg': '消息调试',
    };
    return titles[sheet] ?? '';
  }

  /* ---------------- 生命周期与持久化 ---------------- */
  bool _storageReady = false;
  bool _disposed = false;
  Timer? _toastTimer;
  Timer? _armTimer;
  Timer? _gradTimer;
  Timer? _streamTimer;
  int _streamLastNotify = 0;
  final List<Timer> _typingTimers = [];
  String _voiceBase = '';
  Rect _voiceCancelRect = Rect.zero;
  Rect _voiceDoneRect = Rect.zero;
  LlmCancelToken? _singleCancel;
  LlmCancelToken? _examCancel;
  LlmCancelToken? _tutorCancel;

  /// 正在后台生成的答疑请求：sessionId -> 取消令牌。
  /// 切换会话不取消请求，AI 继续在后台输出并写回原会话。
  final Map<String, LlmCancelToken> _askRunning = {};
  LlmCancelToken? _docCancel;
  int _docSeq = 0;
  String _loadError = '';
  Future<void> _saveQueue = Future<void>.value();

  /// 已排队但尚未开始执行的保存任务；连续调用 _saveAll 时合并为同一次写入
  Future<void>? _pendingSave;
  String _lastSaveError = '';
  Future<void> saveNow() => _saveAll();

  /// 跟随系统时，平台明暗变化由框架经 WidgetsBindingObserver 通知我们。
  @override
  void didChangePlatformBrightness() {
    if (_disposed || settings.theme != 'system') return;
    C.setDark(isDark);
    _changed();
  }

  /// 当前保活通知的上下文：对话标题与阶段（text=生成中 / card=生成卡片中）。
  /// 仅答疑会话会带标题；批改等其他流程走默认的「拾学 AI」。
  String _notiTitle = '';
  String _notiPhase = 'text';

  void _syncGeneratingKeepAlive(bool active) {
    Native.setGenerating(active, title: _notiTitle, phase: _notiPhase);
  }

  /// 生成完毕后的结果通知：标题为对话标题，内容为回答摘要。
  /// 正文为空时按卡片 / 演示 / 函数图像给出占位摘要。
  void _notifyAskResult(String sessionId, ChatMsg m, String body) {
    final title = _askSessionById(sessionId)?.title ?? _notiTitle;
    _notiTitle = '';
    _notiPhase = 'text';
    var text = body.trim();
    if (text.isEmpty || _isAskPlaceholder(text)) {
      if (m.htmlTitle.trim().isNotEmpty) {
        text = '卡片「${m.htmlTitle.trim()}」已生成';
      } else if (m.cards.isNotEmpty) {
        text = '已生成 ${m.cards.length} 张卡片';
      } else if (m.plot != null) {
        text = '已生成函数图像';
      } else {
        text = '回答已生成';
      }
    }
    Native.notifyResult(title, text);
  }

  /// 同步前后台状态给请求层：后台期间暂停超时判定，
  /// 被后台打断的请求不再自动重试（避免切回前台时又发起一次新请求）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        Llm.setAppForeground(true);
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        Llm.setAppForeground(false);
        break;
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (identical(Llm.memoryContextProvider, memoryPromptSummary)) {
      Llm.memoryContextProvider = null;
    }
    if (identical(Llm.onGeneratingChanged, _syncGeneratingKeepAlive)) {
      Llm.onGeneratingChanged = null;
    }
    _toastTimer?.cancel();
    _armTimer?.cancel();
    _gradTimer?.cancel();
    _streamTimer?.cancel();
    _draftTimer?.cancel();
    for (final t in _typingTimers) {
      t.cancel();
    }
    _singleCancel?.cancel();
    _examCancel?.cancel();
    _tutorCancel?.cancel();
    _cancelAllAskRunning();
    _docCancel?.cancel();
    if (voice.active) {
      voice
        ..active = false
        ..phase = 'ready'
        ..holding = false
        ..target = ''
        ..choice = 'cancel'
        ..preview = '';
      Speech.cancel();
    }
    if (Speech.onEvent == _onSpeech) Speech.onEvent = null;
    WidgetsBinding.instance.removeObserver(this);
    askPanelOpen.dispose();
    super.dispose();
  }

  /// 流式输出专用节流：模型增量通常每几十毫秒就到达一条，逐条 notifyListeners
  /// 会让整个应用（所有 Tab 与当前会话的全部消息）持续整帧重建，帧预算被打满后
  /// 表现为整机卡顿、动画掉帧。这里把增量合并为约 25 次/秒刷新，收尾时由
  /// [_changed] 立即刷新并取消未触发的定时器。
  static const int _streamNotifyGapMs = 40;

  void _streamChanged() {
    if (_disposed) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final gap = now - _streamLastNotify;
    if (gap >= _streamNotifyGapMs) {
      _streamLastNotify = now;
      notifyListeners();
      return;
    }
    if (_streamTimer != null) return;
    _streamTimer = Timer(Duration(milliseconds: _streamNotifyGapMs - gap), () {
      _streamTimer = null;
      if (_disposed) return;
      _streamLastNotify = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();
    });
  }

  /// 结束思考并累计思考耗时（毫秒）：多次思考（工具调用续写）时累加，
  /// 供「已深度思考 N 秒」展示。
  void _finishReasoning(ChatMsg m) {
    if (!m.reasoningActive) return;
    final start = m.reasoningStartedAt;
    if (start != null) {
      m.reasoningMs += DateTime.now().difference(start).inMilliseconds;
    }
    m.reasoningStartedAt = null;
    m.reasoningActive = false;
  }

  void _changed() {
    if (_disposed) return;
    _streamTimer?.cancel();
    _streamTimer = null;
    notifyListeners();
  }

  /// 供界面层在直接修改字段后触发刷新
  void touch() => _changed();

  Timer? _draftTimer;

  /// 输入草稿延迟落盘，避免每敲一个字都写文件
  void saveDraftSoon() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 800), () {
      if (!_disposed) _saveAll();
    });
  }

  /// Web 端在首帧前同步预读本地数据（只关心主题等即时状态），避免浅色用户闪深色
  void preloadFromJson(dynamic raw) {
    if (raw is! Map) return;
    try {
      progressFromJson(Map<String, dynamic>.from(raw), initial: true);
    } catch (e) { logIgnored(e); }
  }

  Future<void> init() async {
    Llm.memoryContextProvider = memoryPromptSummary;
    Speech.onEvent = _onSpeech;
    await _load();
    _storageReady = true;
    C.setDark(isDark);
    ime
      ..enabled = settings.imeEnabled
      ..layout = settings.imeLayout;
    WidgetsBinding.instance.addObserver(this);
    _repairStreak();
    await _refreshDevice();
    _changed();
    if (_loadError.isNotEmpty) {
      final msg = _loadError;
      _loadError = '';
      _toast(msg, 'warning');
    }
  }

  Future<void> _load() async {
    try {
      final raw = await AppStore.readData();
      if (raw != null && raw.isNotEmpty) {
        statsBytes = utf8.encode(raw).length;
        statsKb = (statsBytes / 1024).toStringAsFixed(1);
        final decoded = jsonDecode(raw);
        if (decoded is! Map) throw const FormatException('数据格式异常');
        progressFromJson(Map<String, dynamic>.from(decoded), initial: true);
      }
    } catch (_) {
      // 损坏的数据不再静默吞掉：明确告知用户，并以默认配置启动
      _loadError = '数据读取失败';
    }
  }

  void progressFromJson(Map<String, dynamic> data, {bool initial = false}) {
    final st = data['settings'];
    if (st is Map) {
      settings = Settings.fromJson(Map<String, dynamic>.from(st));
      settings.accent = 'green';
      if (settings.theme != 'light' &&
          settings.theme != 'dark' &&
          settings.theme != 'system')
        settings.theme = 'system';
      C.setDark(isDark);
    }
    final mem = data['memory'];
    if (mem is Map) {
      memory = Memory.fromJson(Map<String, dynamic>.from(mem));
    }
    final hist = data['history'];
    if (hist is List) {
      history = hist
          .whereType<Map>()
          .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((h) => h.kind.isNotEmpty && h.report.isNotEmpty)
          .take(settings.historyLimit)
          .toList();
    }
    final pf = data['profile'];
    if (pf is Map) profile = Profile.fromJson(Map<String, dynamic>.from(pf));
    final sh = data['scanHistory'];
    if (sh is List) {
      scanHistoryItems = sh
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .take(_kScanHistoryMax)
          .toList();
    }
    final fb = data['feedbacks'];
    if (fb is List) {
      feedbacks = fb
          .whereType<Map>()
          .map(
            (e) => {
              'text': (e['text'] ?? '').toString(),
              'time': (e['time'] ?? '').toString(),
            },
          )
          .where((e) => e['text']!.isNotEmpty)
          .take(_kFeedbackMax)
          .toList();
    }
    // 收藏的 HTML 交互演示
    final favs = data['htmlFavs'];
    if (favs is List) {
      htmlFavs = favs
          .whereType<Map>()
          .map((e) => HtmlFavorite.fromJson(Map<String, dynamic>.from(e)))
          .where((f) => f.id.isNotEmpty && f.html.trim().isNotEmpty)
          .take(settings.favLimit)
          .toList();
    }
    personalDescription = (data['personalDescription'] ?? '').toString().trim();
    final mks = data['mistakes'];
    if (mks is List) {
      mistakes = mks
          .whereType<Map>()
          .map((e) => MistakeEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.question.trim().isNotEmpty || e.errors.isNotEmpty)
          .take(120)
          .toList();
    }
    final agentMem = data['agentMemory'];
    if (agentMem is List) {
      agentMemoryNotes = agentMem
          .whereType<Map>()
          .map((e) => AgentMemoryItem.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty && e.content.isNotEmpty)
          .take(100)
          .toList();
    }
    // 答疑会话（兼容旧版单条 ask.messages）
    _restoreAskData(data['ask']);
    // AI 生成的每日三题与本地题库偏移
    final dailyData = data['daily'];
    if (dailyData is Map) {
      final ai = dailyData['ai'];
      if (ai is List) {
        final list = <DailyQuestion>[];
        for (final e in ai) {
          if (e is Map) {
            final q = DailyQuestion.fromJson(Map<String, dynamic>.from(e));
            if (q.stem.trim().isNotEmpty) list.add(q);
          }
        }
        daily.ai = list.isEmpty ? null : list;
      }
      final off = dailyData['offset'];
      if (off is num) daily.offset = off.toInt();
    }
    // 输入草稿：重启后恢复未提交的表单
    final drafts = data['drafts'];
    if (drafts is Map) {
      if (drafts['single'] is Map) {
        single.form = SingleForm.fromJson(
          Map<String, dynamic>.from(drafts['single'] as Map),
        );
      }
      if (drafts['exam'] is Map) {
        exam.form = ExamForm.fromJson(
          Map<String, dynamic>.from(drafts['exam'] as Map),
        );
      }
    }
    if (!initial) {
      _refreshStats();
      _refreshDevice();
    }
  }

  Map<String, dynamic> _snapshot() {
    return {
      'v': 1,
      'settings': settings.toJson(),
      'memory': memory.toJson(),
      'history': history.map((e) => e.toJson()).toList(),
      if (mistakes.isNotEmpty)
        'mistakes': mistakes.map((e) => e.toJson()).toList(),
      'profile': profile.toJson(),
      'scanHistory': scanHistoryItems,
      if (feedbacks.isNotEmpty) 'feedbacks': feedbacks,
      'htmlFavs': htmlFavs.map((f) => f.toJson()).toList(),
      'agentMemory': agentMemoryNotes.map((e) => e.toJson()).toList(),
      'personalDescription': personalDescription,
      'ask': _askPayload(),
      'daily': {
        'offset': daily.offset,
        'ai':
            daily.ai?.map((q) => q.toJson()).toList() ??
            <Map<String, dynamic>>[],
      },
      'drafts': {'single': single.form.toJson(), 'exam': exam.form.toJson()},
    };
  }

  /// 所有写入串行排队，避免并发写互相覆盖；
  /// 写入失败会提示用户（不再静默丢数据），超限时优先剥离旧图片。
  Future<void> _saveAll() {
    if (!_storageReady) return Future<void>.value();
    // 短时间内连续触发的保存合并：已有排队中的任务时直接复用，
    // 真正执行时序列化最新状态，避免重复整包 jsonEncode 与写文件。
    final pending = _pendingSave;
    if (pending != null) return pending;
    final done = Completer<void>();
    _pendingSave = done.future;
    _saveQueue = _saveQueue.then((_) async {
      _pendingSave = null;
      if (_disposed) {
        if (!done.isCompleted) done.complete();
        return;
      }
      try {
        final limit = kIsWeb ? 1200000 : 1800000;
        var snap = _snapshot();
        // 快照含 base64 图片时可达 1.8MB，在 UI isolate 同步 jsonEncode
        // 会卡住一帧；大快照交给后台 isolate 编码，小快照直接同步更快。
        var txt = statsBytes > 200000
            ? await compute(_encodeSnapshotJson, snap)
            : jsonEncode(snap);
        var stripped = false;
        var overflowTrimmed = false;
        if (txt.length > limit) {
          for (var i = 2; i < history.length; i++) {
            final h = history[i];
            for (final k in ['qImg', 'aImg']) {
              if (h.form[k] != null) h.form[k] = '';
            }
            if (h.form['pageImages'] is List) {
              h.form['pageImages'] = <String>[];
              stripped = true;
            }
            for (final m in h.chat) {
              if (m.image.isNotEmpty) m.image = '';
            }
          }
          _stripAskSnapshot(snap, images: true);
          snap = _snapshot();
          txt = jsonEncode(snap);
        }
        if (txt.length > limit) {
          // 仍超限：清理旧答疑消息中的图片与 HTML 源码（只影响本次保存的快照）
          _stripAskSnapshot(snap, images: true, html: true);
          // 收藏的演示体积较大时仅保留最近的若干条（不超过用户的保留上限）
          final favCap = math.min(settings.favLimit, 20);
          final favList = snap['htmlFavs'];
          if (favList is List && favList.length > favCap) {
            snap['htmlFavs'] = favList.take(favCap).toList();
            overflowTrimmed = true;
          }
          txt = jsonEncode(snap);
        }
        if (stripped && !_lastSaveError.contains('图片已清理')) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!_disposed) _toast('已清理旧图', 'warning');
          });
        }
        if (txt.length > limit) {
          history = history.take(5).toList();
          _trimAskSessions(5);
          overflowTrimmed = true;
          snap = _snapshot();
          txt = jsonEncode(snap);
        }
        if (overflowTrimmed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!_disposed) _toast('存储空间不足，已精简旧记录与收藏', 'warning');
          });
        }
        await AppStore.writeData(txt);
        statsBytes = utf8.encode(txt).length;
        statsKb = (statsBytes / 1024).toStringAsFixed(1);
        _lastSaveError = '';
      } catch (e) {
        final msg = errText(e, max: 80);
        if (_lastSaveError != msg) {
          _lastSaveError = msg;
          _toast('保存失败', 'warning');
        }
      } finally {
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  /// 超限时清理快照里的旧答疑图片 / HTML（保留当前会话最近 2 条）
  void _stripAskSnapshot(
    Map<String, dynamic> snap, {
    bool images = false,
    bool html = false,
  }) {
    final askSnap = snap['ask'];
    if (askSnap is! Map) return;
    void strip(List? list, {required bool keepTail}) {
      if (list == null) return;
      final n = keepTail ? list.length - 2 : list.length;
      for (var i = 0; i < n; i++) {
        final m = list[i];
        if (m is! Map) continue;
        if (images) {
          m['image'] = '';
          m['extraImages'] = <String>[];
        }
        if (html) {
          m['html'] = '';
          m['htmlTitle'] = '';
          m['cards'] = <Map<String, dynamic>>[];
        }
      }
    }

    strip(askSnap['messages'] as List?, keepTail: true);
    final sessions = askSnap['sessions'];
    if (sessions is List) {
      for (final s in sessions) {
        if (s is Map) {
          strip(s['messages'] as List?, keepTail: s['id'] == currentAskId);
        }
      }
    }
  }

  void _refreshStats() {
    try {
      final txt = jsonEncode({
        'settings': settings.toJson(),
        'memory': memory.toJson(),
        'history': history.map((e) => e.toJson()).toList(),
        'profile': profile.toJson(),
        'ask': _askPayload(),
        'daily': {
          'offset': daily.offset,
          'ai': daily.ai?.map((q) => q.toJson()).toList() ?? [],
        },
      });
      statsBytes = utf8.encode(txt).length;
    } catch (e) { logIgnored(e); }
    statsKb = (statsBytes / 1024).toStringAsFixed(1);
  }

  Future<void> _refreshDevice() async {
    final info = await Native.deviceInfo();
    final w = ui.window;
    final logical = w.physicalSize / w.devicePixelRatio;
    final lang = w.locale.toLanguageTag();
    final platform = '${info['platform'] ?? '未知设备'} · $lang';
    final screen =
        '${logical.width.round()}×${logical.height.round()} · DPR ${w.devicePixelRatio.toStringAsFixed(1)}';
    final online = info['online'] == true;
    final netType = (info['network'] ?? '').toString();
    final network = online
        ? ('在线${netType.isNotEmpty ? ' · $netType' : ''}')
        : '离线';
    final speech = info['speech'] == true;
    final caps = <DeviceCap>[
      DeviceCap('本地存储（记录 / 设置）', true, '可用'),
      DeviceCap('语音输入（语音识别）', speech, speech ? '支持' : '不支持'),
      DeviceCap('系统分享', true, '支持'),
      if (pcActive)
        DeviceCap('手机扫码上传（拍照 / 相册 / 文件）', true, '同 WiFi 扫码同步')
      else
        DeviceCap('拍照 / 相册上传', true, '支持'),
    ];
    final d = DeviceInfo()
      ..platform = platform
      ..screen = screen
      ..network = network
      ..env = '${info['model'] ?? 'Android'} · ${info['release'] ?? ''}'
      ..ua = '${info['ua'] ?? ''}'
      ..caps = caps;
    _device = d;
  }

  void _toast(String text, [String theme = 'default']) {
    toast.text = text;
    toast.theme = theme;
    toast.show = true;
    toast.seq++;
    _toastTimer?.cancel();
    final dur = math.min(4200, math.max(2000, text.length * 70));
    toast.durationMs = dur;
    _toastTimer = Timer(Duration(milliseconds: dur), () {
      toast.show = false;
      _changed();
    });
    _changed();
  }

  void tip(String text, [String theme = 'default']) => _toast(text, theme);

  /* ---------------- 学习记忆 ---------------- */
  String _dateKey(DateTime d) {
    String p(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${p(d.month)}-${p(d.day)}';
  }

  String get _todayKey => _dateKey(DateTime.now());

  void _repairStreak() {
    if (memory.lastDate.isEmpty) {
      memory.days = 0;
      return;
    }
    final today = _todayKey;
    final y = DateTime.now().subtract(const Duration(days: 1));
    if (memory.lastDate != today && memory.lastDate != _dateKey(y))
      memory.days = 0;
  }

  void _touchStudy() {
    final today = _todayKey;
    if (memory.lastDate == today) return;
    if (memory.lastDate.isNotEmpty) {
      final y = DateTime.now().subtract(const Duration(days: 1));
      memory.days = memory.lastDate == _dateKey(y) ? memory.days + 1 : 1;
    } else {
      memory.days = 1;
    }
    memory.lastDate = today;
    _saveAll();
  }

  /// 标记薄弱知识点。ratio 为本次得分率：得分越低，掌握度下调越多。
  void _markWeak(String kp, {double ratio = 0}) {
    final k = kp.trim();
    if (k.isEmpty) return;
    final i = memory.points.indexWhere((p) => p.kp == k);
    if (i < 0) {
      memory.points.insert(
        0,
        WeakPoint(
          kp: k,
          mastery: (1 - ratio).clamp(0.2, 0.7),
          lastAt: DateTime.now().toIso8601String(),
        ),
      );
    } else {
      final p = memory.points[i];
      p.mastery = (p.mastery - (ratio >= 0.85 ? 0.05 : 0.2)).clamp(0.0, 1.0);
      p.seen += 1;
      p.lastAt = DateTime.now().toIso8601String();
      memory.points.removeAt(i);
      memory.points.insert(0, p);
    }
    if (memory.points.length > 12) memory.points.removeLast();
    _saveAll();
  }

  /// 练习有进步：提升掌握度并记录一次做对。
  void _markProgress(String kp, {double delta = 0.3}) {
    final k = kp.trim();
    if (k.isEmpty) return;
    final p = memory.points.where((x) => x.kp == k).firstOrNull;
    if (p == null) return;
    p.mastery = (p.mastery + delta).clamp(0.0, 1.0);
    p.solved += 1;
    p.lastAt = DateTime.now().toIso8601String();
    _saveAll();
  }

  /// 批改完成后更新掌握度：优先用模型给出的 weakPoints，
  /// 否则回退到「错因标题 ∩ 考查知识点」，宁可不标也不乱标。
  void _applyWeakPoints(
    List<String> explicit,
    List<String> knowledge,
    List<ReportError> errors,
    double ratio, {
    List<String>? extra,
  }) {
    var ks = explicit.where((k) => k.trim().isNotEmpty).toList();
    if (ks.isEmpty) {
      final titles = errors.map((e) => e.title).toList();
      ks = knowledge
          .where((k) => titles.any((t) => t.contains(k) || k.contains(t)))
          .toList();
    }
    if (ks.isEmpty && extra != null) {
      ks = extra.where((k) => k.trim().isNotEmpty).toList();
    }
    for (final k in ks.take(2)) {
      _markWeak(k, ratio: ratio);
    }
  }

  String _fmtTime(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    String p(int n) => n.toString().padLeft(2, '0');
    return '${p(d.month)}-${p(d.day)} ${d.hour}:${p(d.minute)}';
  }

  String fmtTime(String iso) => _fmtTime(iso);

  /* ---------------- 通用操作：复制 / 分享 / 语音 ---------------- */
  Future<void> copyText(String text, [String? okMsg]) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      _toast(okMsg ?? '已复制', 'success');
    } catch (_) {
      _toast('复制失败', 'warning');
    }
  }

  void copyIntro() => copyText(kIntroText);

  /// 消息的可复制 / 可分享纯文本：正文、提问卡片与 HTML 演示按展示顺序拼接
  String msgPlainText(ChatMsg m) {
    final parts = <String>[];
    if (m.docName.trim().isNotEmpty) parts.add('【文档】${m.docName.trim()}');
    if (m.text.trim().isNotEmpty) parts.add(m.text);
    final items = m.askItems.isNotEmpty
        ? m.askItems
        : (m.askQuestion.trim().isNotEmpty
              ? [AskItem(m.askQuestion, options: m.askOptions)]
              : const <AskItem>[]);
    if (items.isNotEmpty) {
      final buf = <String>[];
      for (final q in items) {
        buf.add('【向用户提问】${q.text}');
        for (final o in q.options) {
          buf.add('· $o');
        }
      }
      if (m.askAnswer.trim().isNotEmpty) {
        buf.add('【用户回答】${m.askAnswer.trim()}');
      }
      parts.add(buf.join('\n'));
    }
    if (m.reportTool != null) parts.add(_reportPlainText(m.reportTool!));
    if (m.uploadRequest != null) {
      parts.add(
        '【需要上传】${m.uploadRequest!.title}'
        '${m.uploadAnswer.trim().isNotEmpty ? '\n已上传：${m.uploadAnswer.trim()}' : ''}',
      );
    }
    final html = m.html.trim();
    if (m.actionUrl.trim().isNotEmpty) parts.add(m.actionUrl.trim());
    if (html.isNotEmpty) parts.add('```html\n$html\n```');
    for (final c in m.cards) {
      final t = c.title.trim();
      if (c.url.trim().isNotEmpty) {
        parts.add('【卡片${t.isEmpty ? '' : '：$t'}】链接：${c.url.trim()}');
      }
      if (c.image.trim().isNotEmpty &&
          !c.image.trim().startsWith('data:image')) {
        parts.add('【卡片图片】${c.image.trim()}');
      }
      final h = c.html.trim();
      if (h.isEmpty) continue;
      parts.add(t.isEmpty ? '```html\n$h\n```' : '【卡片：$t】\n```html\n$h\n```');
    }
    return parts.join('\n\n');
  }

  String _reportPlainText(ReportToolArgs r) {
    final buf = <String>[];
    if (r.isExam) {
      final e = r.exam!;
      buf.add('【整卷批改】${fmtScore(e.score)} / ${fmtScore(e.fullScore)} 分');
      for (final row in e.rows) {
        buf.add(
          '${row.no} ${row.type}：${fmtScore(row.got)}/${fmtScore(row.full)}${row.reason != '—' ? '（${row.reason}）' : ''}',
        );
      }
      for (final c in e.causes) {
        buf.add('错因 ${c.name}（−${fmtScore(c.lose)}）：${c.desc}');
      }
      for (final a in e.advices) {
        buf.add('建议：$a');
      }
      return buf.join('\n');
    }
    for (final it in r.resolvedItems) {
      final head = it.no.trim().isEmpty ? '【批改报告】' : '【${it.no.trim()}】';
      buf.add(
        it.usesVerdict
            ? '$head判定：${it.gradeLabel}'
            : '$head${fmtScore(it.score)} / ${fmtScore(it.fullScore)} 分',
      );
      if (it.stem.trim().isNotEmpty) buf.add('题目：${it.stem.trim()}');
      if (it.comment.trim().isNotEmpty) buf.add(it.comment.trim());
      for (final e in it.errors) {
        if (e.quote.isNotEmpty) {
          buf.add('错误标注「${e.quote}」：${e.note.isNotEmpty ? e.note : e.detail}');
        } else {
          buf.add('错因 ${e.title}：${e.detail}');
        }
      }
      for (final t in it.tips) {
        buf.add('Tips：$t');
      }
    }
    return buf.join('\n');
  }

  void copyMsg(ChatMsg m) => copyText(msgPlainText(m));

  Future<void> shareText(String title, String text) async {
    if (text.isEmpty) return;
    final ok = await Native.share(text);
    if (ok) return;
    copyText(text, '已复制');
  }

  void shareIntro() => shareText('拾学 AI · 错题批改', kIntroText);
  void shareMsg(ChatMsg m) => shareText('拾学 AI · 回答', msgPlainText(m));

  /* 语音转文字：点麦克风弹出全屏遮罩 → 遮罩内按住说话 → 松手按落点判定「取消 / 完成」。
     手势全部发生在遮罩内，与底层对话区的侧边栏滑动完全隔离。 */
  /// 点击麦克风：只打开遮罩（phase=ready），不启动收音。
  void openVoice(String target) {
    if (voice.active) return;
    // 弹出遮罩前先收起键盘并释放输入框焦点，避免输入法挡住界面
    FocusManager.instance.primaryFocus?.unfocus();
    if (!Speech.available) {
      _toast('仅支持App', 'warning');
      return;
    }
    voice
      ..active = true
      ..phase = 'ready'
      ..holding = false
      ..target = target
      ..choice = 'done'
      ..preview = '';
    HapticFeedback.lightImpact();
    _changed();
  }

  /// 遮罩内按下录音区：开始收音（phase=recording）。
  /// [cancelRect] / [doneRect] 为底部「取消 / 完成」按钮的屏幕区域，松手时按落点判定动作。
  void beginVoice(
    Offset pointer, {
    required Rect cancelRect,
    required Rect doneRect,
  }) {
    if (!voice.active || voice.phase != 'ready' || voice.holding) return;
    final target = voice.target;
    _voiceBase = target == 'ask'
        ? ask.input
        : (target == 'tutor' ? single.input : '');
    _voiceCancelRect = cancelRect;
    _voiceDoneRect = doneRect;
    voice
      ..phase = 'recording'
      ..holding = true
      ..choice = _voiceChoiceAt(pointer)
      ..preview = '';
    HapticFeedback.lightImpact();
    Speech.start();
    _changed();
  }

  /// 按手指落点判定动作：落在「取消」按钮上为取消，落在「完成」按钮或其他位置为完成。
  String _voiceChoiceAt(Offset pointer) {
    if (_voiceCancelRect.inflate(8).contains(pointer)) return 'cancel';
    if (_voiceDoneRect.inflate(8).contains(pointer)) return 'done';
    return 'done';
  }

  /// 手指按住期间移动：按当前位置高亮对应的「取消 / 完成」
  void moveVoice(Offset pointer) {
    if (!voice.active || !voice.holding) return;
    final next = _voiceChoiceAt(pointer);
    if (next != voice.choice) {
      voice.choice = next;
      HapticFeedback.selectionClick();
      _changed();
    }
  }

  /// 松手：判定落点——落在「取消」上直接放弃；落在「完成」上结束收音并等待识别结果
  void endVoice(Offset pointer) {
    if (!voice.active || !voice.holding) return;
    voice.choice = _voiceChoiceAt(pointer);
    if (voice.choice != 'done') {
      cancelVoice();
      return;
    }
    voice
      ..holding = false
      ..phase = 'recognizing';
    _changed();
    Speech.stop();
  }

  /// 放弃本次语音输入（返回键、手势取消、页面销毁等）
  void cancelVoice() {
    if (!voice.active) return;
    voice
      ..active = false
      ..phase = 'ready'
      ..holding = false
      ..target = ''
      ..choice = 'done'
      ..preview = '';
    Speech.cancel();
    _changed();
  }

  void _onSpeech(String type, String text) {
    if (!voice.active) return;
    final target = voice.target;
    if (type == 'partial' || type == 'result') {
      // 录满 30 秒时引擎会自行结束收音并返回结果，此时手指可能还按着：
      // 收到最终结果即进入收尾，不再等待松手。
      if (type == 'result' && voice.holding) voice.holding = false;
      final prefix = _voiceBase.isNotEmpty
          ? (_voiceBase.trim().isNotEmpty ? '$_voiceBase，' : _voiceBase)
          : '';
      final full = prefix + text;
      if (target == 'ask') {
        ask.input = full;
      } else if (target == 'tutor') {
        single.input = full;
      } else {
        voice.preview = full;
      }
      _changed();
    } else if (type == 'error') {
      if (text.isNotEmpty) _toast(text, 'warning');
    } else if (type == 'end') {
      final preview = voice.preview.trim();
      voice
        ..active = false
        ..phase = 'ready'
        ..holding = false
        ..target = ''
        ..preview = '';
      if (target == 'idle' && preview.isNotEmpty) {
        single.form.question = preview;
        goCorrect('single');
        _toast('已识别题目', 'success');
      } else {
        _changed();
      }
    }
  }

  /* ---------------- 页面导航（单 Activity 内的页面栈） ---------------- */
  static const _tabOrder = ['correct', 'home', 'ask', 'mine'];

  NavSnap get _snap => NavSnap(tab, correctMode, correctView);

  /// 把当前页面压栈，然后前进到下一页
  void _pushSnap([NavSnap? snap]) {
    final s = snap ?? _snap;
    if (navStack.isEmpty || !navStack.last.same(s)) {
      navStack.add(s);
      if (navStack.length > 16) navStack.removeAt(0);
    }
    navBack = false;
    navSeq++;
  }

  /// 清空页面栈并回到根页面（栈里只保留 [root]）
  void _resetNav([NavSnap? root]) {
    navStack.clear();
    if (root != null) navStack.add(root);
    navBack = false;
    navSeq++;
  }

  /// 每个 Tab 独立保存页面栈，切走再切回时不丢失子页进度
  final Map<String, List<NavSnap>> _tabNavStacks = <String, List<NavSnap>>{};

  void switchTab(String key) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (key == tab) return;
    _tabNavStacks[tab] = List<NavSnap>.from(navStack);
    navStack = _tabNavStacks.remove(key) ?? <NavSnap>[];
    if (key == 'correct' && correctView == 'tutor') {
      final has = correctMode == 'single'
          ? single.report != null
          : exam.report != null;
      correctView = has ? 'report' : 'idle';
    }
    final a = _tabOrder.indexOf(tab);
    final b = _tabOrder.indexOf(key);
    tabDir = b >= a ? 1 : -1;
    navBack = false;
    navSeq++;
    tab = key;
    _changed();
  }

  void goCorrect(String mode) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!(tab == 'correct' && correctView == 'input' && correctMode == mode)) {
      _pushSnap();
    }
    correctMode = mode;
    correctView = 'input';
    tab = 'correct';
    _changed();
  }

  void setCorrectMode(String mode) {
    if (correctMode == mode) return;
    correctMode = mode;
    correctView = 'input';
    navBack = false;
    navSeq++;
    _changed();
  }

  void fillSampleForCurrent() {
    // 示例数据仅在开发者选项开启演示模式时可用
    if (!demoMode) {
      _toast('演示未开启', 'warning');
      return;
    }
    if (correctMode == 'single') {
      single.form = SingleForm(
        question: kSampleSingle.question,
        answer: kSampleSingle.answer,
        rubric: kSampleSingle.rubric,
        qImg: '',
        aImg: '',
      );
      _toast('示例已填入', 'success');
    } else {
      exam.form = ExamForm(
        answers: kSampleExam.answers,
        rubric: kSampleExam.rubric,
      );
      _toast('示例已填入', 'success');
    }
  }

  void resetCurrent() {
    if (correctMode == 'single') {
      resetSingle();
    } else {
      _examCancel?.cancel();
      _examCancel = null;
      exam.report = null;
      exam.loading = false;
      exam.form = ExamForm();
      exam.inputError = '';
      exam.requestError = '';
    }
    currentId = '';
    tab = 'correct';
    correctView = 'input';
    _resetNav(NavSnap('correct', correctMode, 'idle'));
    navBack = true;
    _changed();
  }

  void backToIdle() {
    tab = 'correct';
    correctView = 'idle';
    _resetNav();
    navBack = true;
    _changed();
  }

  void backToReport() {
    final has = correctMode == 'single'
        ? single.report != null
        : exam.report != null;
    if (has) {
      correctView = 'report';
      while (navStack.isNotEmpty && navStack.last.view == 'tutor') {
        navStack.removeLast();
      }
    } else {
      correctView = 'idle';
      navStack.clear();
    }
    navBack = true;
    navSeq++;
    _changed();
  }

  /// 返回上一页：先关弹层/抽屉/语音，再按页面栈逐层回退
  void goBack() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (sheet == 'scan' && scanRaw.isNotEmpty) {
      // 扫码页有结果时，返回键先收起结果回到取景，再按一次才退出扫码页
      scanRaw = '';
      _changed();
      return;
    }
    if (sheet.isNotEmpty) {
      closeSheet();
      return;
    }
    if (drawerOpen) {
      drawerOpen = false;
      _changed();
      return;
    }
    if (voice.active) {
      cancelVoice();
      return;
    }
    final prevTab = tab;
    if (navStack.isNotEmpty) {
      final s = navStack.removeLast();
      correctMode = s.mode;
      correctView = (tab == 'correct' && s.tab != 'correct') ? 'idle' : s.view;
      tab = s.tab;
    } else if (tab == 'correct' && correctView != 'idle') {
      correctView = 'idle';
      correctMode = 'single';
    } else if (tab != kRootTab) {
      _tabNavStacks[tab] = <NavSnap>[];
      tab = kRootTab;
      navStack = _tabNavStacks.remove(kRootTab) ?? <NavSnap>[];
      correctMode = 'single';
      correctView = 'idle';
    } else {
      return;
    }
    if (tab != prevTab) {
      final a = _tabOrder.indexOf(prevTab);
      final b = _tabOrder.indexOf(tab);
      tabDir = b < a ? -1 : 1;
    }
    navBack = true;
    navSeq++;
    _changed();
  }

  /// 系统返回键：true = 已被应用处理（不退出）；false = 交还系统退出
  bool handleBack() {
    if (single.loading || exam.loading) {
      // 返回键不再被加载遮罩吞掉：直接取消本次批改任务
      if (single.loading) {
        cancelSingle();
      } else {
        cancelExam();
      }
      return true;
    }
    if (sheet.isNotEmpty || drawerOpen || voice.active) {
      goBack();
      return true;
    }
    if (navStack.isNotEmpty || tab != kRootTab || correctView != 'idle') {
      goBack();
      return true;
    }
    return false;
  }

  void newTask() {
    drawerOpen = false;
    goCorrect(correctMode);
  }

  /* ---------------- 历史记录 ---------------- */
  String pushHistory(HistoryEntry entry) {
    entry.id = entry.id.isNotEmpty
        ? entry.id
        : 'h${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${math.Random().nextInt(9999)}';
    history.insert(0, entry);
    var trimmed = false;
    while (history.length > settings.historyLimit) {
      history.removeLast();
      trimmed = true;
    }
    _saveAll();
    if (trimmed) {
      _toast('批改记录已达保留上限（${settings.historyLimit} 条），已移除最早一条', 'warning');
    }
    return entry.id;
  }

  void syncCurrentHistory() {
    if (currentId.isEmpty) return;
    final idx = history.indexWhere((h) => h.id == currentId);
    if (idx < 0) return;
    if (correctMode == 'single') {
      // 进行中的占位 / 逐字输出消息不落盘，避免重启后残留「正在思考…」
      history[idx].chat = single.chat
          .where((m) => !m.typing && !m.pending)
          .map((m) => ChatMsg.fromJson(m.toJson()))
          .toList();
      history[idx].summary = single.summary == null
          ? null
          : SessionSummary.fromJson(single.summary!.toJson());
    }
    _saveAll();
  }

  void openHistoryItem(HistoryEntry h) {
    drawerOpen = false;
    sheet = '';
    sheetBack.clear();
    _clearTyping();
    tab = 'correct';
    if (h.kind == 'single') {
      correctMode = 'single';
      single.form = SingleForm.fromJson(h.form);
      single.report = SingleReport.fromJson(h.report);
      final rep = single.report!;
      single.chat = h.chat.isNotEmpty
          ? h.chat.map((m) => ChatMsg.fromJson(m.toJson())).toList()
          : [
              ChatMsg(
                role: 'ai',
                text:
                    '${rep.usesVerdict ? '批改完成：本题判定为「${rep.gradeLabel}」。' : '批改完成：本题得分 ${fmtScore(rep.score)} / ${fmtScore(rep.fullScore)} 分。'}'
                    '如需追问，可点击下方问题，或直接输入你的疑问。',
              ),
            ];
      single.summary = h.summary == null
          ? null
          : SessionSummary.fromJson(h.summary!.toJson());
      single.input = '';
      single.thinking = false;
      single.summarizing = false;
      single.similarLoading = false;
      currentId = h.id;
      correctView = 'report';
    } else {
      correctMode = 'exam';
      exam.form = ExamForm.fromJson(h.form);
      exam.report = ExamReport.fromJson(h.report);
      currentId = h.id;
      correctView = 'report';
    }
    _resetNav(NavSnap('correct', correctMode, 'idle'));
    _changed();
  }

  void deleteHistory(String id) {
    history.removeWhere((h) => h.id == id);
    _saveAll();
    if (currentId == id) currentId = '';
    _toast('已删除');
  }

  /// 收藏的 HTML 交互演示（按 id 自增，保证同一时刻多次收藏不冲突）
  int _favSeq = 0;

  /* ---------------- 演示收藏（HTML 交互演示） ---------------- */
  /// 判断某个演示（规范化后的 HTML）是否已收藏
  bool isHtmlFav(String html) => htmlFavs.any((f) => f.html == html);

  /// 收藏 / 取消收藏当前演示，返回操作后是否处于已收藏状态
  bool toggleHtmlFav(String title, String html) {
    final code = html.trim();
    if (code.isEmpty) return false;
    final i = htmlFavs.indexWhere((f) => f.html == code);
    if (i >= 0) {
      htmlFavs.removeAt(i);
      _saveAll();
      _toast('已取消收藏');
      return false;
    }
    final name = favoriteLabel(title);
    htmlFavs.insert(
      0,
      HtmlFavorite(
        // 微秒时间戳 + 自增序号，避免同一时刻连续收藏出现重复 id
        id: '${DateTime.now().microsecondsSinceEpoch}-${_favSeq++}',
        title: name,
        html: code,
        createdAt: DateTime.now().toIso8601String(),
      ),
    );
    final favLimit = settings.favLimit;
    if (htmlFavs.length > favLimit) {
      htmlFavs = htmlFavs.take(favLimit).toList();
      _saveAll();
      _toast('收藏已达上限（$favLimit 个），已移除最早收藏', 'warning');
      return true;
    }
    _saveAll();
    _toast('已收藏');
    return true;
  }

  void removeHtmlFav(String id) {
    final i = htmlFavs.indexWhere((f) => f.id == id);
    if (i < 0) return;
    htmlFavs.removeAt(i);
    _saveAll();
    _toast('已移除收藏');
  }

  /// 收藏标题为空时统一显示默认名
  String favoriteLabel(String title) {
    final t = title.trim();
    return t.isEmpty ? 'HTML 交互演示' : t;
  }

  void _clearTyping() {
    for (final t in _typingTimers) {
      t.cancel();
    }
    _typingTimers.clear();
  }

  void _typeMessage(ChatMsg msg, String full, {VoidCallback? onDone}) {
    // 消息里有报告卡/上传卡等结构化内容时，正文直接整段显示（避免打字动画把卡片状态搅乱）
    // 长答案同样直接整段显示，避免用户等待逐字动画
    if (full.length > 600 ||
        msg.reportTool != null ||
        msg.uploadRequest != null) {
      msg.text = full;
      msg.typing = false;
      msg.pending = false;
      _changed();
      onDone?.call();
      return;
    }
    msg.text = '';
    msg.typing = true;
    _changed();
    final runes = full.runes.toList();
    // 40ms 一步（25fps，与流式输出节流保持同一节奏），既顺滑又不会把帧预算打满；
    // 用 String.fromCharCodes 直接按码点切片，避免每步 sublist + join 反复复制列表和字符串。
    final step = math.max(1, (runes.length / 240).ceil());
    var i = 0;
    late Timer timer;
    timer = Timer.periodic(const Duration(milliseconds: 40), (t) {
      i = math.min(runes.length, i + step);
      msg.text = String.fromCharCodes(runes, 0, i);
      _streamChanged();
      if (i >= runes.length) {
        t.cancel();
        _typingTimers.remove(timer);
        msg.typing = false;
        msg.pending = false;
        _changed();
        onDone?.call();
      }
    });
    _typingTimers.add(timer);
  }

  /* ---------------- 图片上传 / 手机扫码同步 ---------------- */
  /// 添加图片后的即时提示：未配置 API 时提醒补充
  void _imageHint() {
    if (!settings.ready) {
      _toast('未接入模型', 'warning');
    }
  }

  /// 电脑模式：不再识别设备信息 / 运行平台，完全由开发者选项中的手动开关
  /// （settings.pcMode）控制。开启后所有拍照 / 选图 / 选文档入口
  /// 统一改为弹二维码，由同 WiFi 下的手机扫码上传。
  bool get pcActive => settings.pcMode;

  /// 手机同步弹层是否打开中（用于答疑顶栏/选图面板的状态提示）
  bool phoneSyncActive = false;
  void setPhoneSyncActive(bool v) {
    if (phoneSyncActive == v) return;
    phoneSyncActive = v;
    _changed();
  }

  /// 电脑端最近对话摘要（供手机扫码页同步展示；不含图片 base64）
  String phoneSyncConversationJson() {
    final src = tab == 'ask'
        ? ask.messages
        : (single.chat.isNotEmpty ? single.chat : ask.messages);
    final recent = src.length > 20 ? src.sublist(src.length - 20) : src;
    final list = <Map<String, String>>[];
    for (final m in recent) {
      var t = m.text.trim();
      if (t.isEmpty) {
        if (m.image.isNotEmpty) {
          t = '[图片]';
        } else if (m.docName.isNotEmpty) {
          t = '[文档] ${m.docName}';
        } else {
          continue;
        }
      }
      if (t.length > 600) t = '${t.substring(0, 600)}…';
      list.add({'role': m.role == 'user' ? 'user' : 'ai', 'text': t});
    }
    return encodePhoneSyncConversation(list);
  }

  /// 电脑端答疑会话列表（供手机联动页「对话切换」抽屉展示）
  String phoneSyncSessionsJson() {
    _syncAskRef();
    final list = askSessions.toList()..sort(_compareAskSession);
    return jsonEncode({
      'sessions': [
        for (final s in list)
          if (AskSession.hasUser(s.messages) || s.id == currentAskId)
            {'id': s.id, 'title': s.title, 'current': s.id == currentAskId},
      ],
    });
  }

  /// 手机联动页选择会话：切换电脑端答疑会话
  void phoneSyncSelectSession(String id) => openAskSession(id);

  /// 手机联动页新建对话
  void phoneSyncNewSession() => newAskSession();

  /// 把手机同步来的文字追加到当前页输入框
  void _appendSyncedText(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return;
    if (tab == 'ask') {
      ask.input = ask.input.trim().isEmpty ? t : '${ask.input.trimRight()}\n$t';
    } else {
      single.input = single.input.trim().isEmpty
          ? t
          : '${single.input.trimRight()}\n$t';
    }
  }

  /// 主动同步模式：手机每上传一项就实时应用到当前页面。
  /// 手机端有撤回时按 kind/key 从当前页面已接收的项中移除（只移除匹配的最后一项）。
  @visibleForTesting
  void applyPhoneSyncItem(phoneSync.PhoneSyncItem item) => _applyPhoneSyncItem(item);

  @visibleForTesting
  void removePhoneSyncItem(String id, String key) =>
      _removePhoneSyncItem(id, key);

  void _applyPhoneSyncItem(phoneSync.PhoneSyncItem item) {
    if (item.kind == 'text' && item.text != null) {
      _appendSyncedText(item.text!);
      _changed();
      _toast('已同步文字到输入框', 'success');
      return;
    }
    final img = item.image;
    final bytes = item.bytes;
    if (item.kind == 'image' && img != null) {
      final added = _addSyncedImage(img);
      if (!added) {
        _toast('图片已满（最多 $kSyncedImageLimit 张）', 'warning');
        return;
      }
      _imageHint();
      _changed();
      _toast('已同步图片', 'success');
      return;
    }
    if (item.kind == 'file' && bytes != null) {
      _ingestPickedDoc(
        PickedDoc(item.name ?? 'file', Uint8List.fromList(bytes)),
      );
    }
  }

  /// 手机端「撤回」：从当前页面移除对应项（key 来自手机端）
  void _removePhoneSyncItem(String id, String key) {
    if (key.isEmpty) return;
    if (key == 'text') {
      // 文字直接追加到输入框，撤回时无法可靠定位，仅提示
      _toast('已撤回（输入框文字请手动删除）', 'default');
      return;
    }
    if (tab == 'ask') {
      final imgs = ask.pendingImages;
      for (var i = imgs.length - 1; i >= 0; i--) {
        if (_syncKeyOfImage(imgs[i]) == key) {
          imgs.removeAt(i);
          _changed();
          _toast('已撤回图片', 'success');
          return;
        }
      }
      for (var i = ask.pendingDocs.length - 1; i >= 0; i--) {
        if (ask.pendingDocs[i].name == key) {
          final d = ask.pendingDocs.removeAt(i);
          _changed();
          _toast('已撤回 ${d.name}', 'success');
          return;
        }
      }
      return;
    }
    if (tab == 'correct') {
      if (single.form.qImg.isNotEmpty && _syncKeyOfImage(single.form.qImg) == key) {
        single.form.qImg = '';
        _saveAll();
        _changed();
        _toast('已撤回题目图片', 'success');
        return;
      }
      if (single.form.aImg.isNotEmpty && _syncKeyOfImage(single.form.aImg) == key) {
        single.form.aImg = '';
        _saveAll();
        _changed();
        _toast('已撤回答作图片', 'success');
        return;
      }
      final pages = exam.form.pageImages;
      for (var i = pages.length - 1; i >= 0; i--) {
        if (_syncKeyOfImage(pages[i]) == key) {
          pages.removeAt(i);
          _saveAll();
          _changed();
          _toast('已撤回整卷照片', 'success');
          return;
        }
      }
    }
  }

  static int get kSyncedImageLimit => 9;

  bool _addSyncedImage(String img) {
    if (tab == 'ask') {
      if (ask.pendingImages.length >= kSyncedImageLimit) return false;
      ask.pendingImages.add(img);
      return true;
    }
    if (tab == 'correct') {
      if (correctMode == 'exam') {
        // 整卷：追加到页面列表（最多 9 张）
        if (exam.form.pageImages.length >= kSyncedImageLimit) return false;
        exam.form.pageImages.add(img);
        _saveAll();
        return true;
      }
      if (single.form.qImg.isEmpty) {
        single.form.qImg = img;
        _saveAll();
        return true;
      }
      // 单题已有题目照片：作答照片补位，都没有才提示
      if (single.form.qImg.isNotEmpty &&
          single.form.aImg.isEmpty &&
          single.form.question.trim().isNotEmpty) {
        single.form.aImg = img;
        _saveAll();
        return true;
      }
      // 已有一张时，不再静默覆盖：提示用户先移除
      return false;
    }
    return true;
  }

  /// 与电脑端 PhoneSyncItem.deleteKey 对齐的内容哈希
  static String _syncKeyOfImage(String dataUrl) {
    var h = 0x811c9dc5;
    for (final c in dataUrl.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16);
  }

  /// 桌面侧边栏「手机联动」入口：弹二维码，手机上传内容实时同步到当前页
  Future<void> openPhoneSync() async {
    final ctx = rootNavKey.currentContext;
    if (ctx == null) return;
    setPhoneSyncActive(true);
    try {
      await phoneSync.showPhoneSyncSheet(
        ctx,
        title: '手机联动',
        maxImages: 9,
        closeOnFirst: false,
        conversationProvider: phoneSyncConversationJson,
        sessionsProvider: phoneSyncSessionsJson,
        onSelectSession: phoneSyncSelectSession,
        onNewSession: phoneSyncNewSession,
        onItem: _applyPhoneSyncItem,
        onDelete: _removePhoneSyncItem,
      );
    } finally {
      setPhoneSyncActive(false);
    }
  }

  /// 桌面端弹二维码并等待手机上传，返回收集结果
  Future<phoneSync.PhoneSyncResult?> _desktopPhoneSync({
    required String title,
    int maxImages = 1,
    bool allowImages = true,
    bool allowFiles = true,
    bool allowText = true,
    bool closeOnFirst = true,
    ValueChanged<phoneSync.PhoneSyncItem>? onItem,
    void Function(String id, String key)? onDelete,
  }) async {
    final ctx = rootNavKey.currentContext;
    if (ctx == null) {
      _toast('无法打开同步窗口', 'warning');
      return null;
    }
    setPhoneSyncActive(true);
    try {
      return await phoneSync.showPhoneSyncSheet(
        ctx,
        title: title,
        maxImages: maxImages,
        allowImages: allowImages,
        allowFiles: allowFiles,
        allowText: allowText,
        closeOnFirst: closeOnFirst,
        conversationProvider: phoneSyncConversationJson,
        sessionsProvider: phoneSyncSessionsJson,
        onSelectSession: phoneSyncSelectSession,
        onNewSession: phoneSyncNewSession,
        onItem: onItem,
        onDelete: onDelete,
      );
    } finally {
      setPhoneSyncActive(false);
    }
  }

  Future<void> pickSingleImage(
    bool isQuestion, {
    String source = 'gallery',
  }) async {
    try {
      String? data;
      phoneSync.PhoneSyncResult? synced;
      if (pcActive) {
        // 手机上传第一张图即写入对应表单并自动关闭弹层（单图场景）
        var handled = false;
        synced = await _desktopPhoneSync(
          title: isQuestion ? '扫码上传题目图片' : '扫码上传作答图片',
          maxImages: 1,
          onItem: (item) {
            if (item.kind == 'image' && item.image != null) {
              if (isQuestion) {
                single.form.qImg = item.image!;
              } else {
                single.form.aImg = item.image!;
              }
              _imageHint();
              _saveAll();
              handled = true;
              _changed();
              _toast('已添加图片', 'success');
            } else if (item.kind == 'text' && item.text != null) {
              _appendSyncedText(item.text!);
              handled = true;
              _changed();
              _toast('已同步文字', 'success');
            }
          },
          onDelete: _removePhoneSyncItem,
        );
        if (handled) return;
        if (synced == null) return;
        if (synced.images.isNotEmpty) data = synced.images.first;
        if (synced.text != null) _appendSyncedText(synced.text!);
        for (final doc in synced.docs) {
          _ingestPickedDoc(doc);
        }
      } else {
        data = await AppStore.pickImage(source);
      }
      if (data != null && data.isNotEmpty) {
        if (isQuestion) {
          single.form.qImg = data;
        } else {
          single.form.aImg = data;
        }
        _imageHint();
        _saveAll();
        _toast('已添加图片', 'success');
      } else if (synced != null &&
          synced.text != null &&
          synced.text!.trim().isNotEmpty) {
        _changed();
        _toast('已同步文字', 'success');
      }
    } catch (e) {
      _toast('图片读取失败', 'warning');
    }
  }

  /// 整卷拍照：最多 9 张，超限提示。
  Future<void> pickExamImages({String source = 'gallery'}) async {
    try {
      if (pcActive) {
        final remain = 9 - exam.form.pageImages.length;
        if (remain <= 0) {
          _toast('最多9张', 'warning');
          return;
        }
        var added = 0;
        final r = await _desktopPhoneSync(
          title: '手机联动 · 整卷拍照',
          maxImages: remain,
          closeOnFirst: false,
          onItem: (item) {
            if (item.kind == 'image' && item.image != null) {
              final pages = exam.form.pageImages;
              if (pages.length >= 9) return;
              pages.add(item.image!);
              added++;
              _imageHint();
              _saveAll();
              _changed();
              _toast('已添加', 'success');
            } else if (item.kind == 'text' && item.text != null) {
              _appendSyncedText(item.text!);
              _changed();
              _toast('已同步文字', 'success');
            } else if (item.kind == 'file' && item.bytes != null) {
              _ingestPickedDoc(
                PickedDoc(item.name ?? 'file', Uint8List.fromList(item.bytes!)),
              );
            }
          },
          onDelete: _removePhoneSyncItem,
        );
        if (added > 0) {
          _changed();
          return;
        }
        if (r == null || r.isEmpty) return;
        for (final img in r.images) {
          if (exam.form.pageImages.length >= 9) break;
          exam.form.pageImages.add(img);
        }
        if (r.text != null) _appendSyncedText(r.text!);
        for (final doc in r.docs) {
          _ingestPickedDoc(doc);
        }
        _imageHint();
        _toast('已添加', 'success');
        _changed();
        return;
      }
      final List<String> data;
      if (source == 'camera' || AppStore.debugPickImage != null) {
        final d = await AppStore.pickImage(source);
        data = d == null || d.isEmpty ? const [] : [d];
      } else {
        data = await AppStore.pickMultiImages();
      }
      if (data.isEmpty) return;
      final remain = 9 - exam.form.pageImages.length;
      if (remain <= 0) {
        _toast('最多9张', 'warning');
        return;
      }
      for (final d in data.take(remain)) {
        exam.form.pageImages.add(d);
      }
      _imageHint();
      _toast(data.length > remain ? '已添加 $remain 张（最多9张）' : '已添加', 'success');
      _changed();
    } catch (e) {
      _toast('图片读取失败', 'warning');
    }
  }

  /// 答疑页上传图片：可选 [toComposer]（默认 true，加入输入栏待发送）；
  /// toComposer=false 时直接加入上传卡片（ask_for_upload）收集器
  Future<void> pickAskImage({
    String source = 'gallery',
    bool toComposer = true,
  }) async {
    // 非输入栏模式：只收集到上传卡片的图片列表
    if (!toComposer) {
      try {
        final List<String> data;
        if (source == 'camera' || AppStore.debugPickImage != null) {
          final d = await AppStore.pickImage(source);
          data = d == null || d.isEmpty ? const [] : [d];
        } else {
          data = await AppStore.pickMultiImages();
        }
        if (data.isEmpty) return;
        final remain = 9 - askUploadImages.length;
        if (remain <= 0) {
          _toast('最多9张', 'warning');
          return;
        }
        askUploadImages.addAll(data.take(remain));
        _toast(
          data.length > 1 ? '已添加 ${data.take(remain).length} 张图片' : '已添加图片',
          'success',
        );
        _changed();
      } catch (e) {
        _toast('图片读取失败', 'warning');
      }
      return;
    }
    try {
      final List<String> data;
      if (source == 'camera' || AppStore.debugPickImage != null) {
        final d = await AppStore.pickImage(source);
        data = d == null || d.isEmpty ? const [] : [d];
      } else {
        data = await AppStore.pickMultiImages();
      }
      if (data.isEmpty) return;
      final remain = 9 - ask.pendingImages.length;
      if (remain <= 0) {
        _toast('最多9张', 'warning');
        return;
      }
      for (final d in data.take(remain)) {
        ask.pendingImages.add(d);
      }
      _imageHint();
      _toast(
        data.length > 1 ? '已添加 ${data.take(remain).length} 张图片' : '已添加图片',
        'success',
      );
      _changed();
    } catch (e) {
      _toast('图片读取失败', 'warning');
    }
  }

  /// 取消耗时中的文档选择/上传并清空待发送文档
  void _clearPendingDoc() {
    _docSeq++;
    _docCancel?.cancel();
    _docCancel = null;
    ask.pendingDocs.clear();
  }

  /// 待发送文档被用户移除；不传参数则清空全部
  void removePendingDoc([DocAttachment? doc]) {
    if (ask.pendingDocs.isEmpty) return;
    if (doc != null && ask.pendingDocs.length > 1) {
      ask.pendingDocs.remove(doc);
    } else {
      _clearPendingDoc();
    }
    _changed();
  }

  /// 选择文档并上传到 Files API 解析（PDF/Word/PPT 走 rich_layout_recognition
  /// 图文混排解析，纯文本/表格走 user_data）；解析成功后作为待发送附件展示。
  Future<void> pickAskDoc() async {
    if (ask.asking) {
      _toast('AI回复中', 'warning');
      return;
    }
    if (!settings.llmReady) {
      _toast('未接入模型', 'warning');
      return;
    }
    final List<PickedDoc> pickedList;
    try {
      final p = await AppStore.pickDocument();
      pickedList = p == null ? const [] : [p];
    } catch (e) {
      _toast('文件读取失败', 'warning');
      return;
    }
    for (final p in pickedList) {
      if (p.bytes.isEmpty) continue;
      await _ingestPickedDoc(p);
    }
  }

  /// 把选中的文档上传到 Files API 解析，成功后作为待发送附件展示
  Future<void> _ingestPickedDoc(PickedDoc picked) async {
    final purpose = Llm.documentPurpose(picked.name);
    final limitMb = purpose == Llm.purposePlain ? 32 : 100;
    if (picked.bytes.length > limitMb * 1024 * 1024) {
      _toast('文件过大（最大 $limitMb MB）', 'warning');
      return;
    }
    _docCancel?.cancel();
    final token = LlmCancelToken();
    _docCancel = token;
    final seq = ++_docSeq;
    final att = DocAttachment(
      name: picked.name,
      size: picked.bytes.length,
      purpose: purpose,
      uploading: true,
    );
    ask.pendingDocs.add(att);
    _changed();
    try {
      final up = await Llm.uploadDocument(
        settings,
        name: picked.name,
        bytes: picked.bytes,
        purpose: purpose,
        cancel: token,
      );
      if (seq != _docSeq || token.isCancelled) return;
      att
        ..fileId = up.id
        ..name = up.name
        ..uploading = false;
      if (!_disposed) _changed();
      _toast('文档解析完成', 'success');
    } catch (e) {
      if (seq != _docSeq || token.isCancelled) return;
      ask.pendingDocs.remove(att);
      if (!_disposed) {
        _changed();
        _toast(errText(e, max: 45), 'warning');
      }
    } finally {
      if (identical(_docCancel, token)) _docCancel = null;
    }
  }

  void _startPulse() {
    _gradTimer?.cancel();
    gradIdx = 0;
    _gradTimer = Timer.periodic(const Duration(milliseconds: 850), (_) {
      gradIdx++;
      if (single.loading || exam.loading) _changed();
    });
  }

  void _stopPulse() {
    _gradTimer?.cancel();
    _gradTimer = null;
  }

  /* ---------------- 单题批改 ---------------- */
  void resetSingle() {
    _clearTyping();
    _singleCancel?.cancel();
    _singleCancel = null;
    _tutorCancel?.cancel();
    _tutorCancel = null;
    single.report = null;
    single.chat = [];
    single.summary = null;
    single.input = '';
    single.inputError = '';
    single.requestError = '';
    single.loading = false;
    single.similarLoading = false;
    single.summarizing = false;
    single.thinking = false;
    single.form = SingleForm();
    _stopPulse();
  }

  void cancelSingle() {
    if (!single.loading) return;
    _singleCancel?.cancel();
    _singleCancel = null;
    single.loading = false;
    _stopPulse();
    _toast('已取消批改');
    _changed();
  }

  Future<void> runSingle() async {
    if (single.loading) return;
    ime.commitPending();
    single.inputError = '';
    single.requestError = '';
    final formSnap = single.form.copy();
    if (formSnap.question.trim().isEmpty && formSnap.qImg.isEmpty) {
      _toast('请填写题目', 'warning');
      return;
    }
    if (formSnap.answer.trim().isEmpty && formSnap.aImg.isEmpty) {
      _toast('请填写作答', 'warning');
      return;
    }
    final token = LlmCancelToken();
    _singleCancel = token;
    single.loading = true;
    _startPulse();
    _changed();
    SingleReport? report;
    // 批改过程中 AI 调用展示类工具产生的富内容
    final toolCards = <HtmlCard>[];
    PlotSpec? toolPlot;
    String toolHtml = '';
    String toolHtmlTitle = '';
    // 演示模式下才在未配置/失败时回退到本地示例；否则直接报错
    var offlineMsg = '';
    String? requestError;
    if (!settings.llmReady) {
      if (demoMode) {
        offlineMsg = '本地示例结果（未配置 API）：请到「模型接入」填写 Base URL / API Key / 模型。';
      } else {
        requestError = '未配置API';
      }
    } else {
      try {
        report = await Llm.single(
          settings,
          formSnap,
          cancel: token,
          onCard: toolCards.add,
          onPlot: (spec) => toolPlot = spec,
          onHtml: (title, html) {
            toolHtml = html;
            toolHtmlTitle = title;
          },
        );
      } on InvalidInputException catch (e) {
        if (token.isCancelled) return;
        return _handleInvalidSingle(e.message, token);
      } catch (e) {
        if (token.isCancelled) return;
        if (demoMode && !_isInterrupted(e)) {
          offlineMsg = '大模型调用失败：${errText(e)}。已回退为本地示例结果。';
        } else {
          requestError = '大模型调用失败：${errText(e)}';
        }
      }
    }
    if (token.isCancelled || !identical(_singleCancel, token)) return;
    if (report == null && requestError == null) {
      await Future.delayed(const Duration(milliseconds: 400));
      if (token.isCancelled || !identical(_singleCancel, token)) return;
      report = mockSingleReport(formSnap);
    }
    _singleCancel = null;
    if (report == null) {
      // 未开启演示模式：不生成示例报告，直接报错并停留在输入页
      single.loading = false;
      _stopPulse();
      single.report = null;
      single.requestError = requestError ?? '批改失败，请稍后重试';
      _toast('批改失败', 'error');
      _changed();
      return;
    }
    final offline = offlineMsg.isNotEmpty;
    single.requestError = '';
    report.offline = offline;
    report.offlineMsg = offlineMsg;
    if (!offline) {
      report.cards = toolCards;
      report.plot = toolPlot?.toStorageString();
      report.html = toolHtml;
      report.htmlTitle = toolHtmlTitle;
    }
    single.report = report;
    single.similarLoading = false;
    single.summary = null;
    single.summarizing = false;
    single.thinking = false;
    single.input = '';
    single.chat = [
      ChatMsg(
        role: 'ai',
        feedback: '',
        text:
            '${report.usesVerdict ? '批改完成：本题判定为「${report.gradeLabel}」（未提供评分细则，按全对 / 半对 / 全错三档判定）。' : '批改完成：这道题得 ${fmtScore(report.score)} / ${fmtScore(report.fullScore)} 分（按评分细则给分）。'}'
            '\n已查看你的作答${report.errors.isEmpty ? '' : '与上方错因分析'}。如需追问，可点击下方问题，或直接输入你的疑问。',
      ),
    ];
    // 离线示例不进入真实学习统计与历史，避免污染 Memory 与连续天数。
    if (!offline) {
      memory.checked += 1;
      _touchStudy();
      _applyWeakPoints(
        report.weakPoints,
        report.knowledge,
        report.errors,
        report.ratio,
      );
    }
    final q = formSnap.question.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (!offline) {
      report.originId = formSnap.originId;
      report.originKind = formSnap.originKind;
      final entry = HistoryEntry(
        kind: 'single',
        title: q.isNotEmpty ? shortStem(q, 18) : '拍照批改',
        originId: formSnap.originId,
        originKind: formSnap.originKind,
        time: DateTime.now().toIso8601String(),
        report: report.toJson(),
        form: formSnap.toJson(),
        chat: single.chat.map((m) => ChatMsg.fromJson(m.toJson())).toList(),
      );
      currentId = pushHistory(entry);
      if (formSnap.originId != null && report.ratio >= 0.3) {
        _markProgress(
          report.knowledge.isNotEmpty ? report.knowledge.first : '',
          delta: report.ratio >= 0.85 ? 0.35 : 0.1,
        );
      }
    }
    if (offline) {
      // 示例报告不关联任何历史，避免自评/讲题回写到上一条真实记录
      currentId = '';
    }
    single.loading = false;
    _stopPulse();
    correctMode = 'single';
    _pushSnap();
    correctView = 'report';
    if (offline) {
      _toast('已用示例结果', 'warning');
    } else {
      _toast('批改完成', 'success');
    }
  }

  /// AI 明确反馈上传内容无法识别：保留说明、回到输入页，绝不生成假报告或写入历史。
  void _handleInvalidSingle(String msg, LlmCancelToken token) {
    if (!identical(_singleCancel, token)) return;
    _singleCancel = null;
    single.loading = false;
    _stopPulse();
    single.inputError = msg.trim().isEmpty
        ? '无法辨认上传的内容，请重新上传清晰的题目与作答照片。'
        : msg.trim();
    single.report = null;
    single.chat = [];
    correctView = 'input';
    _toast('无法识别内容', 'warning');
    _changed();
  }

  /* ---------------- 整卷批改 ---------------- */
  void cancelExam() {
    if (!exam.loading) return;
    _examCancel?.cancel();
    _examCancel = null;
    exam.loading = false;
    _stopPulse();
    _toast('已取消批改');
    _changed();
  }

  Future<void> runExam() async {
    if (exam.loading) return;
    ime.commitPending();
    exam.inputError = '';
    exam.requestError = '';
    final f = exam.form;
    if (f.answers.trim().isEmpty && f.pageImages.isEmpty) {
      _toast('请填写作答', 'warning');
      return;
    }
    if (f.rubric.trim().isEmpty) {
      _toast('请填写标准', 'warning');
      return;
    }
    final formSnap = ExamForm(
      answers: f.answers,
      rubric: f.rubric,
      pageImages: List<String>.from(f.pageImages),
    );
    final token = LlmCancelToken();
    _examCancel = token;
    exam.loading = true;
    _startPulse();
    _changed();
    ExamReport? report;
    final toolCards = <HtmlCard>[];
    PlotSpec? toolPlot;
    String toolHtml = '';
    String toolHtmlTitle = '';
    // 演示模式下才在未配置/失败时回退到本地示例；否则直接报错
    var offlineMsg = '';
    String? requestError;
    if (!settings.llmReady) {
      if (demoMode) {
        offlineMsg = '本地示例结果（未配置 API）：请到「模型接入」填写 Base URL / API Key / 模型。';
      } else {
        requestError = '未配置API';
      }
    } else {
      try {
        report = await Llm.exam(
          settings,
          formSnap,
          cancel: token,
          onCard: toolCards.add,
          onPlot: (spec) => toolPlot = spec,
          onHtml: (title, html) {
            toolHtml = html;
            toolHtmlTitle = title;
          },
        );
      } on InvalidInputException catch (e) {
        if (token.isCancelled) return;
        return _handleInvalidExam(e.message, token);
      } catch (e) {
        if (token.isCancelled) return;
        if (demoMode && !_isInterrupted(e)) {
          offlineMsg = '大模型调用失败：${errText(e)}。已回退为本地示例结果。';
        } else {
          requestError = '大模型调用失败：${errText(e)}';
        }
      }
    }
    if (token.isCancelled || !identical(_examCancel, token)) return;
    if (report == null && requestError == null) {
      await Future.delayed(const Duration(milliseconds: 900));
      if (token.isCancelled || !identical(_examCancel, token)) return;
      report = defaultExamReport();
    }
    _examCancel = null;
    if (report == null) {
      // 未开启演示模式：不生成示例报告，直接报错并停留在输入页
      exam.loading = false;
      _stopPulse();
      exam.report = null;
      exam.requestError = requestError ?? '整卷批改失败，请稍后重试';
      _toast('批改失败', 'error');
      _changed();
      return;
    }
    final offline = offlineMsg.isNotEmpty;
    exam.requestError = '';
    report.offline = offline;
    report.offlineMsg = offlineMsg;
    if (!offline) {
      report.cards = toolCards;
      report.plot = toolPlot?.toStorageString();
      report.html = toolHtml;
      report.htmlTitle = toolHtmlTitle;
    }
    exam.report = report;
    exam.loading = false;
    _stopPulse();
    if (!offline) {
      memory.checked += report.count > 0 ? report.count : 1;
      _touchStudy();
      for (final c in report.causes.take(2)) {
        _markWeak(c.name, ratio: 1 - report.rate / 100);
      }
      final entry = HistoryEntry(
        kind: 'exam',
        title: report.title.isEmpty ? '整卷批改' : report.title,
        time: DateTime.now().toIso8601String(),
        report: report.toJson(),
        form: formSnap.toJson(),
      );
      currentId = pushHistory(entry);
    } else {
      currentId = '';
    }
    correctMode = 'exam';
    _pushSnap();
    correctView = 'report';
    if (offline) {
      _toast('已用示例结果', 'warning');
    } else {
      _toast('批改完成', 'success');
    }
  }

  /// AI 明确反馈整卷内容无法识别：保留说明、回到输入页，绝不生成假报告或写入历史。
  void _handleInvalidExam(String msg, LlmCancelToken token) {
    if (!identical(_examCancel, token)) return;
    _examCancel = null;
    exam.loading = false;
    _stopPulse();
    exam.inputError = msg.trim().isEmpty
        ? '无法辨认上传的作答内容，请重新填写或重新上传。'
        : msg.trim();
    exam.report = null;
    correctView = 'input';
    _toast('无法识别内容', 'warning');
    _changed();
  }

  void practiceExamAdvice() {
    dailySub = 'rec';
    tab = 'home';
    tabDir = 1;
    _resetNav();
    _changed();
    _toast('已返回推荐');
  }

  /* ---------------- 讲题 ---------------- */
  String buildTutorContext() {
    final f = single.form;
    final r = single.report;
    String cut(String s, int n) {
      final t = s.trim();
      return t.length > n ? '${t.substring(0, n)}…' : t;
    }

    final lines = <String>[];
    final q = cut(f.question, 800);
    final a = cut(f.answer, 1000);
    lines.add('题目：${q.isEmpty ? '（图片题目，文字未提供）' : q}');
    lines.add('学生作答：${a.isEmpty ? '（图片作答，文字未提供）' : a}');
    if (f.rubric.isNotEmpty) lines.add('评分细则：${cut(f.rubric, 600)}');
    if (r != null) {
      lines.add(
        r.usesVerdict
            ? '批改报告：判定 ${r.gradeLabel}（无评分细则，三档判定）'
            : '批改报告：得分 ${fmtScore(r.score)}/${fmtScore(r.fullScore)}（按评分细则）',
      );
      if (r.comment.isNotEmpty) lines.add('总评：${r.comment}');
      for (var i = 0; i < r.errors.length; i++) {
        lines.add('错因${i + 1}：${r.errors[i].title} —— ${r.errors[i].detail}');
      }
      for (var i = 0; i < r.similar.length; i++) {
        lines.add('相似题${i + 1}：${r.similar[i].stem}');
      }
      for (var i = 0; i < r.tips.length; i++) {
        lines.add('建议${i + 1}：${r.tips[i]}');
      }
    }
    return lines.join('\n');
  }

  /// 讲题上下文：文字 + 题目/作答原图（多模态）。
  /// 纯图片批改时，讲题模型必须能看到原图，否则只能空谈错因。
  List<Map<String, dynamic>> buildTutorParts() {
    final parts = <Map<String, dynamic>>[
      {'type': 'text', 'text': buildTutorContext()},
    ];
    if (single.form.qImg.isNotEmpty) {
      parts.add(const {'type': 'text', 'text': '下面是原题照片，请以图中题目为准：'});
      parts.add({
        'type': 'image_url',
        'image_url': {'url': single.form.qImg},
      });
    }
    if (single.form.aImg.isNotEmpty) {
      parts.add(const {'type': 'text', 'text': '下面是学生的手写作答照片：'});
      parts.add({
        'type': 'image_url',
        'image_url': {'url': single.form.aImg},
      });
    }
    return parts;
  }

  void startTutor() {
    _pushSnap();
    correctView = 'tutor';
    _changed();
  }

  Future<void> askTutor([String? preset]) async {
    ime.commitPending();
    if (single.thinking) {
      _toast('AI回复中', 'warning');
      return;
    }
    final text = (preset ?? single.input).trim();
    if (text.isEmpty) {
      _toast('请输入问题', 'warning');
      return;
    }
    if (single.report == null) {
      _toast('暂无报告', 'warning');
      return;
    }
    if (single.summary != null) single.summary = null;
    single.chat.add(ChatMsg(role: 'user', text: text));
    single.input = '';
    final aiMsg = ChatMsg(
      role: 'ai',
      text: '正在思考…',
      typing: true,
      pending: true,
      thinking: true,
    );
    single.chat.add(aiMsg);
    single.thinking = true;
    syncCurrentHistory();
    _changed();
    final logSince = DateTime.now();
    final token = LlmCancelToken();
    _tutorCancel = token;
    MockReply? res;
    String? fallbackNote;
    String? errMsg;
    var streamed = false;
    final usage = <int>[0, 0, 0, 0];
    // Show / Modify 改写的对象：本轮之前最近一条 AI 回复
    ChatMsg? lastAi;
    for (var i = single.chat.length - 1; i >= 0; i--) {
      final m = single.chat[i];
      if (identical(m, aiMsg)) continue;
      if (m.role == 'ai' && !m.pending && !m.error) {
        lastAi = m;
        break;
      }
    }
    // 思考结束：累计耗时，界面自动折叠为「已深度思考 N 秒」
    void endReasoning() {
      _finishReasoning(aiMsg);
    }

    String cleanPlot(String full) => PlotSpec.stripTags(
      full.replaceFirst(RegExp(r'^\s*\[INPUT_ERROR\]'), ''),
    );

    final useDemo = demoMode;
    if (!settings.llmReady) {
      if (useDemo) {
        fallbackNote = '本地示例回复（未配置 API）';
        await Future.delayed(const Duration(milliseconds: 300));
        res = MockReply(mockTutorReply(text, single.report), null);
      } else {
        errMsg = '未配置API';
      }
    } else {
      try {
        final prior = single.chat.length >= 2
            ? single.chat.sublist(0, single.chat.length - 2)
            : <ChatMsg>[];
        res = await Llm.tutor(
          settings,
          buildTutorParts(),
          prior,
          text,
          cancel: token,
          onReasoning: (full) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            if (full.trim().isEmpty) return;
            if (!aiMsg.reasoningActive) {
              aiMsg.reasoningActive = true;
              aiMsg.reasoningStartedAt = DateTime.now();
              aiMsg.pending = false;
              aiMsg.thinking = false;
              aiMsg.typing = false;
              if (aiMsg.text == '正在思考…') aiMsg.text = '';
            }
            aiMsg.reasoning = full;
            _streamChanged();
          },
          onDelta: (full) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            streamed = true;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.typing = false;
            aiMsg.toolStatus = '';
            aiMsg.text = cleanPlot(full);
            _streamChanged();
          },
          onActivity: (activity) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            final hint = _activityHint(activity);
            if (aiMsg.toolStatus == hint) return;
            final produced =
                (activity == 'render_html' && aiMsg.html.isNotEmpty) ||
                (activity == 'render_plot' && aiMsg.plot != null) ||
                (activity == 'ask_user' && aiMsg.askQuestion.trim().isNotEmpty);
            if (produced && aiMsg.toolStatus.isEmpty) return;
            aiMsg.toolStatus = hint;
            if (hint.isNotEmpty &&
                aiMsg.text.trim().isNotEmpty &&
                _isAskPlaceholder(aiMsg.text)) {
              aiMsg.text = '';
            }
            _streamChanged();
          },
          onHtml: (title, html) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            final t = title.trim();
            if (t.isNotEmpty) aiMsg.htmlTitle = t;
            if (html.isNotEmpty) {
              if (aiMsg.text == '正在思考…' || aiMsg.text == '正在生成交互演示…') {
                aiMsg.text = '';
              }
              aiMsg.html = html;
              aiMsg.typing = true;
              aiMsg.toolStatus = '';
            } else if (aiMsg.toolStatus.isEmpty) {
              aiMsg.toolStatus = '正在生成交互演示…';
            }
            _streamChanged();
          },
          onCard: (card) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.typing = false;
            aiMsg.toolStatus = '';
            aiMsg.cards = [...aiMsg.cards, card];
            _streamChanged();
          },
          onPlot: (spec) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.toolStatus = '';
            if (aiMsg.text == '正在思考…' || aiMsg.text == '正在绘制函数图像…') {
              aiMsg.text = '';
            }
            aiMsg.plot = spec.toStorageString();
            _streamChanged();
          },
          onAskItems: (items) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            if (items.isNotEmpty) {
              if (aiMsg.text == '正在思考…' || aiMsg.text == '正在向你确认…') {
                aiMsg.text = '';
              }
              aiMsg.askItems = items;
              aiMsg.askQuestion = items.first.text;
              aiMsg.askOptions = items.first.options;
              aiMsg.typing = true;
              aiMsg.toolStatus = '';
            } else if (aiMsg.toolStatus.isEmpty) {
              aiMsg.toolStatus = '正在整理问题…';
              aiMsg.typing = true;
            }
            _streamChanged();
          },
          onAskUser: (question, options) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            final q = question.trim();
            if (q.isNotEmpty) {
              if (aiMsg.text == '正在思考…' || aiMsg.text == '正在向你确认…') {
                aiMsg.text = '';
              }
              aiMsg.askQuestion = q;
              aiMsg.askOptions = options.take(4).toList();
              aiMsg.typing = true;
              aiMsg.toolStatus = '';
            } else if (aiMsg.toolStatus.isEmpty) {
              aiMsg.toolStatus = '正在整理问题…';
              aiMsg.typing = true;
            }
            _streamChanged();
          },
          onMemory: (args) => runMemoryTool(args),
          onReport: (r) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            _applyReport(aiMsg, r);
          },
          onUploadRequest: (req) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            _applyUploadRequest(aiMsg, req);
          },
          onDeveloperMode: () {
            if (!token.isCancelled) requestDevModePrompt();
          },
          onToolEvent: (ev) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            _applyLlmTool(single.chat, aiMsg, null, ev, lastAi: lastAi);
          },
          usageSink: usage,
        );
      } catch (e) {
        if (token.isCancelled) return;
        if (useDemo && !_isInterrupted(e)) {
          fallbackNote = '大模型调用失败，以上为本地示例回复';
          _toast('已用示例回复', 'warning');
          res = MockReply(mockTutorReply(text, single.report), null);
        } else {
          errMsg = _isInterrupted(e) ? '请求中断' : '请求失败';
        }
      }
    }
    if (identical(_tutorCancel, token)) {
      _tutorCancel = null;
      // 仅当本次仍是最新请求时复位，避免旧请求覆盖新请求的状态
      single.thinking = false;
    }
    if (token.isCancelled || !single.chat.contains(aiMsg)) return; // 会话已被重置
    {
      // 流式未带 usage 时，用本次日志兜底（整段响应已在日志里）
      if (usage[0] + usage[1] + usage[2] == 0) {
        final lid = recentLogId(logSince);
        final lg = lid == null ? null : devLog(lid);
        if (lg != null) {
          final u = Llm.extractUsageFromRaw(lg.response);
          usage.addAll(u);
        }
      }
    }
    aiMsg.tokPrompt += usage[0];
    aiMsg.tokCompletion += usage[1];
    aiMsg.tokReasoning += usage[2];
    if (usage.length > 3) aiMsg.tokCacheHit += usage[3];
    aiMsg.pending = false;
    aiMsg.thinking = false;
    aiMsg.toolStatus = '';
    endReasoning();
    aiMsg.logId = recentLogId(logSince) ?? '';
    if (errMsg != null) {
      aiMsg.typing = false;
      aiMsg.html = '';
      aiMsg.htmlTitle = '';
      aiMsg.plot = null;
      aiMsg.askQuestion = '';
      aiMsg.askOptions = [];
      aiMsg.askItems = [];
      aiMsg.reportTool = null;
      aiMsg.uploadRequest = null;
      // 未开启演示模式：不生成示例回复，直接显示错误
      if (streamed && aiMsg.text.trim().isNotEmpty && aiMsg.text != '正在思考…') {
        aiMsg.note = '生成中断：$errMsg';
      } else {
        aiMsg.error = true;
        aiMsg.text = errMsg;
      }
      _toast(errMsg == '请求中断' ? '请求中断' : '请求失败', 'error');
      // 用户问题与错误提示一并落盘，重启后仍可看到失败原因
      syncCurrentHistory();
      _changed();
      return;
    }
    if (res == null) return;
    if (res.plot != null) aiMsg.plot = res.plot;
    if (res.html.isNotEmpty) {
      aiMsg.html = res.html;
      if (res.htmlTitle.isNotEmpty) aiMsg.htmlTitle = res.htmlTitle;
    }
    if (res.cards.isNotEmpty) aiMsg.cards = List<HtmlCard>.from(res.cards);
    if (res.askItems.isNotEmpty) aiMsg.askItems = res.askItems;
    if (res.askQuestion.trim().isNotEmpty) {
      aiMsg.askQuestion = res.askQuestion.trim();
      if (res.askOptions.isNotEmpty)
        aiMsg.askOptions = List<String>.from(res.askOptions);
    }
    if (res.report != null) _applyReport(aiMsg, res.report!);
    if (res.uploadRequest != null)
      _applyUploadRequest(aiMsg, res.uploadRequest!);
    if (fallbackNote != null) aiMsg.note = fallbackNote;
    final finalText = cleanPlot(res.text);
    final hasRichTool =
        aiMsg.html.isNotEmpty ||
        aiMsg.cards.isNotEmpty ||
        aiMsg.plot != null ||
        aiMsg.askQuestion.trim().isNotEmpty ||
        aiMsg.reportTool != null ||
        aiMsg.uploadRequest != null;
    if (streamed || hasRichTool) {
      // 流式输出或工具结果已实时展示，收尾时写回最终文本并落盘
      aiMsg.typing = false;
      aiMsg.text = finalText;
      _changed();
      syncCurrentHistory();
      return;
    }
    _changed();
    Future.delayed(const Duration(milliseconds: 60), () {
      if (!single.chat.contains(aiMsg)) return;
      _typeMessage(aiMsg, finalText, onDone: syncCurrentHistory);
    });
  }

  /// 停止正在生成的讲题回复：保留已输出内容，清理占位与未完成状态
  void stopTutor() {
    if (!single.thinking) return;
    _tutorCancel?.cancel();
    _tutorCancel = null;
    single.thinking = false;
    final m = single.chat.isNotEmpty && single.chat.last.role == 'ai'
        ? single.chat.last
        : null;
    if (m != null &&
        (m.pending ||
            m.typing ||
            m.reasoningActive ||
            _isAskPlaceholder(m.text))) {
      final incompleteTool = m.typing;
      m.pending = false;
      m.thinking = false;
      m.typing = false;
      m.toolStatus = '';
      _finishReasoning(m);
      if (incompleteTool) {
        m.html = '';
        m.htmlTitle = '';
        m.askQuestion = '';
        m.askOptions = [];
        m.plot = null;
      }
      if (_isAskPlaceholder(m.text)) m.text = '';
      final hasContent =
          m.text.trim().isNotEmpty ||
          m.reasoning.trim().isNotEmpty ||
          m.html.isNotEmpty ||
          m.cards.isNotEmpty ||
          m.plot != null ||
          m.askQuestion.trim().isNotEmpty;
      if (!hasContent) {
        single.chat.remove(m);
      } else {
        m.note = '已停止生成';
      }
    }
    syncCurrentHistory();
    _changed();
    _toast('已停止');
  }

  Future<void> endSession() async {
    if (single.summary != null || single.summarizing || single.report == null)
      return;
    final r = single.report!;
    single.summarizing = true;
    _changed();
    SessionSummary? sum;
    if (settings.llmReady && single.chat.length > 1) {
      try {
        sum = await Llm.summary(settings, buildTutorContext(), single.chat);
      } catch (e) {
        _toast('摘要生成失败', 'warning');
      }
    }
    if (sum == null) {
      final firstErr = r.errors.isNotEmpty ? r.errors.first.title : '关键步骤不熟练';
      final ratio = r.fullScore > 0 ? r.score / r.fullScore : 0.0;
      sum = SessionSummary(
        solved: '厘清「$firstErr」等 ${r.errors.length} 个问题',
        level: r.usesVerdict
            ? (r.gradeLabel == '全对'
                  ? '已掌握，可以用变式题检验'
                  : (r.gradeLabel == '半对'
                        ? '有思路但关键步骤不稳，建议再做 1 道同型题'
                        : '需巩固：${r.knowledge.isNotEmpty ? r.knowledge[0] : '本题核心方法'}'))
            : (ratio >= 0.8
                  ? '已基本掌握，可以用变式题检验'
                  : '需巩固：${r.knowledge.isNotEmpty ? r.knowledge[0] : '本题核心方法'}'),
        next: r.similar.isNotEmpty
            ? '先做相似题：${shortStem(r.similar[0].stem)}'
            : '回看错因，把本题重做一遍',
      );
    }
    single.summarizing = false;
    single.summary = sum;
    // 摘要的掌握判断只作展示，真正的掌握度由练习回写/用户自评决定。
    syncCurrentHistory();
    _toast('摘要已生成', 'success');
  }

  /// 用户对本次批改的自评：直接更新掌握度，优先于 AI 摘要判断。
  void rateReport(String value) {
    final r = single.report;
    if (r == null || r.offline || r.rated) return;
    final kp = r.weakPoints.isNotEmpty
        ? r.weakPoints.first
        : (r.knowledge.isNotEmpty ? r.knowledge.first : '');
    if (kp.isEmpty) return;
    if (value == 'mastered') {
      _markProgress(kp, delta: 0.3);
      _toast('已记为掌握', 'success');
    } else {
      _markWeak(kp, ratio: r.ratio);
      _toast('已记为待巩固');
    }
    r.rated = true;
    syncCurrentHistory();
    _changed();
  }

  void goHomeAfterSession() {
    correctView = 'report';
    dailySub = 'rec';
    tab = 'home';
    tabDir = 1;
    _resetNav();
    _changed();
  }

  /// 点击底部「举一反三」后按需生成相似题（批改时不再一并生成）
  Future<void> generateSimilar() async {
    final r = single.report;
    if (r == null || single.similarLoading) return;
    single.similarLoading = true;
    _changed();
    List<SimilarQuestion>? got;
    String? err;
    if (settings.llmReady) {
      try {
        got = await Llm.similar(settings, r, single.form);
      } catch (e) {
        err = errText(e);
      }
    }
    if (single.report != r) return;
    if (got == null || got.isEmpty) {
      if (!demoMode) {
        // 未开启演示模式：不生成示例题，直接报错
        single.similarLoading = false;
        final msg = !settings.llmReady ? '未配置API' : '生成失败';
        _toast(msg, 'error');
        _changed();
        return;
      }
      got = mockSimilarList(r);
      if (err != null) {
        _toast('已用示例题', 'warning');
      } else if (!settings.llmReady) {
        _toast('未配置API', 'warning');
      }
    } else {
      _toast('已生成相似题', 'success');
    }
    r.similar = got;
    single.similarLoading = false;
    _persistSingleReport(r);
    _changed();
  }

  void _persistSingleReport(SingleReport r) {
    if (currentId.isEmpty) return;
    final idx = history.indexWhere((h) => h.id == currentId);
    if (idx < 0) return;
    history[idx].report = r.toJson();
    _saveAll();
  }

  void practiceSimilar(SimilarQuestion s) => _fillSingleWithStem(
    s.stem,
    '已填入题目',
    originId: s.stem,
    originKind: 'similar',
  );

  void practiceDaily(DailyQuestion q) =>
      _fillSingleWithStem(q.stem, '已填入题目', originId: q.id, originKind: 'daily');

  void practiceWeak(String w) {
    // 包含匹配优先，避免旧库知识点措辞略有差异导致「去练习」无反应
    DailyQuestion? match;
    for (final q in dailyPool()) {
      if (q.kp == w || q.kp.contains(w) || w.contains(q.kp)) {
        match = q;
        break;
      }
    }
    if (match != null) {
      practiceDaily(match);
    } else {
      _fillSingleWithStem(
        '请针对薄弱知识点「$w」自编一道题，或直接在下方输入题目后作答。',
        '暂无该题',
        originId: 'weak-$w',
        originKind: 'weak',
      );
    }
  }

  void _fillSingleWithStem(
    String stem,
    String tipText, {
    String? originId,
    String? originKind,
  }) {
    resetSingle();
    currentId = '';
    single.form = SingleForm(
      question: stem,
      originId: originId,
      originKind: originKind,
    );
    correctMode = 'single';
    correctView = 'input';
    tab = 'correct';
    _resetNav(NavSnap('correct', 'single', 'idle'));
    _toast(tipText, 'success');
  }

  /* ---------------- 自主答疑 ---------------- */
  static const int _kAskMaxMsgs = 24;
  static int _askSeq = 0;

  String _newAskId() {
    _askSeq++;
    return 's${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}$_askSeq';
  }

  String _nowIso() => DateTime.now().toIso8601String();

  AskSession? get _currentAskSession {
    for (final s in askSessions) {
      if (s.id == currentAskId) return s;
    }
    return null;
  }

  /// 初始化一个空白会话（启动 / 清空数据 / 删除当前会话后）
  void _initAskSessions() {
    final now = _nowIso();
    final s = AskSession(
      id: _newAskId(),
      createdAt: now,
      updatedAt: now,
      messages: [ChatMsg(role: 'ai', text: kWarmWelcome)],
    );
    askSessions = [s];
    currentAskId = s.id;
    _clearPendingDoc();
    ask.messages = s.messages;
    askUploadTarget = null;
    askUploadText.clear();
    askUploadImages.clear();
    askUploadDocIds.clear();
    askUploadDocNames.clear();
    ask.input = '';
    ask.pendingImage = '';
    ask.inputError = '';
    ask.asking = false;
  }

  /// 当前展示的会话是否仍在生成（切换会话后 UI 据此显示停止按钮/光标）
  bool get _currentAskIsRunning => _askRunning.containsKey(currentAskId);

  /// 同步 ask.asking 为「当前展示会话是否在生成」
  void _syncAskRunning() {
    ask.asking = _currentAskIsRunning;
  }

  /// 指定会话是否仍在生成（含后台会话，供侧边栏显示生成中标识）
  bool isAskRunning(String sessionId) => _askRunning.containsKey(sessionId);

  /// 取消所有仍在后台生成的答疑请求（退出 / 清档时）
  void _cancelAllAskRunning() {
    for (final t in _askRunning.values) {
      t.cancel();
    }
    _askRunning.clear();
    ask.asking = false;
  }

  /// 让当前会话对象的 messages 始终指向当前实时消息列表
  void _syncAskRef() {
    final s = _currentAskSession;
    if (s != null) {
      if (!identical(s.messages, ask.messages)) s.messages = ask.messages;
      return;
    }
    final now = _nowIso();
    final ns = AskSession(
      id: currentAskId.isEmpty ? _newAskId() : currentAskId,
      createdAt: now,
      updatedAt: now,
      messages: ask.messages,
    );
    currentAskId = ns.id;
    askSessions.insert(0, ns);
  }

  void _touchAsk() {
    _syncAskRef();
    _currentAskSession?.updatedAt = _nowIso();
  }

  /// 侧边栏展示的会话列表：过滤空白会话，并按最近活跃时间倒序
  List<AskSession> get askSessionList {
    final out = <AskSession>[];
    for (final s in askSessions) {
      final msgs = s.id == currentAskId ? ask.messages : s.messages;
      if (!AskSession.hasUser(msgs)) continue;
      if (identical(msgs, s.messages)) {
        out.add(s);
      } else {
        out.add(
          AskSession(
            id: s.id,
            createdAt: s.createdAt,
            updatedAt: s.updatedAt,
            pinned: s.pinned,
            alias: s.alias,
            messages: msgs,
          ),
        );
      }
    }
    out.sort(_compareAskSession);
    return out;
  }

  /// 会话排序：置顶优先，其余按最近活跃时间倒序
  static int _compareAskSession(AskSession a, AskSession b) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    return b.updatedAt.compareTo(a.updatedAt);
  }

  /// 最多保留 max 个有内容的会话（当前会话始终保留）
  /// 按保留上限裁剪答疑会话；返回是否真的删掉了会话
  bool _trimAskSessions(int max) {
    final active =
        askSessions
            .where(
              (s) => AskSession.hasUser(
                s.id == currentAskId ? ask.messages : s.messages,
              ),
            )
            .toList()
          ..sort(_compareAskSession);
    if (active.length <= max) return false;
    final keep = active.take(max).map((s) => s.id).toSet();
    final before = askSessions.length;
    askSessions.removeWhere(
      (s) =>
          s.id != currentAskId &&
          AskSession.hasUser(s.messages) &&
          !keep.contains(s.id),
    );
    return askSessions.length < before;
  }

  void _ensureWelcome(AskSession s) {
    if (s.messages.isEmpty) {
      s.messages.insert(0, ChatMsg(role: 'ai', text: kWarmWelcome));
    }
  }

  /// 切换答疑会话：当前输入清空，历史会话保留。
  /// 若原会话仍有 AI 正在输出，不取消它——继续在后台生成并写回原会话。
  void _retargetUploadCard() {
    askUploadTarget = null;
    for (var i = ask.messages.length - 1; i >= 0; i--) {
      final m = ask.messages[i];
      if (m.uploadRequest != null && m.uploadAnswer.trim().isEmpty) {
        askUploadTarget = m;
        break;
      }
    }
  }

  void openAskSession(String id) {
    _syncAskRef();
    final i = askSessions.indexWhere((s) => s.id == id);
    if (i < 0) return;
    if (id != currentAskId) {
      final target = askSessions[i];
      _ensureWelcome(target);
      currentAskId = id;
      target.updatedAt = _nowIso();
      _clearPendingDoc();
      ask.messages = target.messages;
      ask.input = '';
      ask.pendingImage = '';
      ask.inputError = '';
      _retargetUploadCard();
      _syncAskRunning();
      _saveAll();
    }
    drawerOpen = false;
    sheet = '';
    sheetBack.clear();
    tab = 'ask';
    navStack.clear();
    navBack = false;
    navSeq++;
    _changed();
  }

  /// 新建会话：旧会话自动保留在侧边栏，可随时切回；
  /// 旧会话若仍在生成，不取消，继续在后台输出。
  void newAskSession() {
    closeSheet();
    _syncAskRef();
    if (!AskSession.hasUser(ask.messages)) {
      // 当前就是空白会话：只清掉输入内容
      _clearPendingDoc();
      ask.input = '';
      ask.pendingImage = '';
      ask.inputError = '';
      _changed();
      return;
    }
    final now = _nowIso();
    final s = AskSession(
      id: _newAskId(),
      createdAt: now,
      updatedAt: now,
      messages: [ChatMsg(role: 'ai', text: kWarmWelcome)],
    );
    askSessions.insert(0, s);
    currentAskId = s.id;
    _clearPendingDoc();
    ask.messages = s.messages;
    ask.input = '';
    ask.pendingImage = '';
    ask.inputError = '';
    _syncAskRunning();
    final sessionTrimmed = _trimAskSessions(settings.sessionLimit);
    _saveAll();
    _changed();
    if (sessionTrimmed) {
      _toast('会话已达保留上限（${settings.sessionLimit} 个），已移除最早会话', 'warning');
    }
  }

  /// 删除整个会话；删除当前会话时自动切到最近的其他会话
  void deleteAskSession(String id) {
    final i = askSessions.indexWhere((s) => s.id == id);
    if (i < 0) return;
    final wasCurrent = id == currentAskId;
    // 被删会话可能正在后台生成，先取消它的请求
    _askRunning.remove(id)?.cancel();
    askSessions.removeAt(i);
    if (wasCurrent) {
      _clearTyping();
      _syncAskRunning();
      final rest =
          askSessions.where((s) => AskSession.hasUser(s.messages)).toList()
            ..sort(_compareAskSession);
      if (rest.isNotEmpty) {
        final t = rest.first;
        _ensureWelcome(t);
        currentAskId = t.id;
        t.updatedAt = _nowIso();
        _clearPendingDoc();
        ask.messages = t.messages;
        ask.input = '';
        ask.pendingImage = '';
        ask.inputError = '';
        _retargetUploadCard();
      } else {
        _initAskSessions();
      }
    }
    _saveAll();
    _changed();
    _toast('已删除');
  }

  AskSession? _askSessionById(String id) {
    for (final s in askSessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// 侧边栏长按「置顶 / 取消置顶」
  void toggleAskSessionPin(String id) {
    final s = _askSessionById(id);
    if (s == null) return;
    s.pinned = !s.pinned;
    _saveAll();
    _changed();
    _toast(s.pinned ? '已置顶' : '已取消置顶', 'success');
  }

  /// 侧边栏长按「重命名」：传空字符串恢复自动生成的标题
  void renameAskSession(String id, String name) {
    final s = _askSessionById(id);
    if (s == null) return;
    var t = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length > 30) t = t.substring(0, 30);
    s.alias = t;
    _saveAll();
    _changed();
    _toast(t.isEmpty ? '已恢复默认标题' : '已重命名', 'success');
  }

  /// 序列化消息列表（保留工具结果类消息，限制条数并清理旧图片）
  List<Map<String, dynamic>> _encodeAskMsgs(
    List<ChatMsg> src, {
    bool stripImages = false,
  }) {
    final usable = src
        .where(
          (m) =>
              !m.pending &&
              !m.typing &&
              (m.text.isNotEmpty ||
                  m.image.isNotEmpty ||
                  m.html.isNotEmpty ||
                  m.cards.isNotEmpty ||
                  m.plot != null ||
                  m.askQuestion.trim().isNotEmpty),
        )
        .toList();
    final keep = usable.length > _kAskMaxMsgs
        ? usable.sublist(usable.length - _kAskMaxMsgs)
        : usable;
    final maps = keep.map((m) => m.toJson()).toList();
    var imageLeft = 2;
    for (var i = maps.length - 1; i >= 0; i--) {
      final j = maps[i];
      final img = j['image'];
      if (img is String && img.isNotEmpty) {
        if (stripImages || imageLeft <= 0) {
          j['image'] = '';
        } else {
          imageLeft--;
        }
      }
      final extras = j['extraImages'];
      if (extras is List) {
        final keepExtras = stripImages ? 0 : math.max(0, imageLeft);
        final trimmed = extras.take(keepExtras).toList();
        j['extraImages'] = trimmed;
        imageLeft -= trimmed.length;
      }
    }
    return maps;
  }

  /// 持久化 / 备份用的答疑数据：保留旧版 messages 字段兼容，同时写入会话列表
  Map<String, dynamic> _askPayload({bool stripImages = false}) {
    _syncAskRef();
    final curMsgs = _encodeAskMsgs(ask.messages, stripImages: stripImages);
    final ordered = List<AskSession>.from(askSessions)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final sessions = <Map<String, dynamic>>[];
    for (final s in ordered) {
      final isCur = s.id == currentAskId;
      final msgs = isCur ? ask.messages : s.messages;
      if (!AskSession.hasUser(msgs)) continue;
      sessions.add({
        'id': s.id,
        'createdAt': s.createdAt,
        'updatedAt': s.updatedAt,
        // 会话置顶与重命名标题必须随快照持久化，否则重启后会丢失
        if (s.pinned) 'pinned': true,
        if (s.alias.isNotEmpty) 'alias': s.alias,
        // 当前会话复用已编码的消息列表，避免每次保存重复编码两遍
        'messages': isCur
            ? curMsgs
            : _encodeAskMsgs(msgs, stripImages: stripImages),
      });
    }
    return {
      'messages': curMsgs,
      'sessions': sessions,
      'currentId': currentAskId,
    };
  }

  /// 从本地快照 / 备份恢复会话（兼容旧版仅含 ask.messages 的数据）
  /// 当前答疑会话的导出文本（含工具调用记录与 token 消耗）
  String showSessionData() {
    final buf = StringBuffer();
    buf.writeln('【拾学 AI · 会话导出】');
    buf.writeln('会话：${_askSessionById(currentAskId)?.title ?? ''}');
    for (final m in ask.messages) {
      if (m.role == 'user') {
        buf.writeln('\n[用户] ${m.text}');
        continue;
      }
      if (m.text.trim().isNotEmpty) buf.writeln('\n[AI] ${m.text.trim()}');
      if (m.cards.isNotEmpty) buf.writeln('  · 网页卡片 x${m.cards.length}');
      if (m.plot != null) buf.writeln('  · 函数图像');
      if (m.html.isNotEmpty) buf.writeln('  · 交互演示「${m.htmlTitle}」');
      if (m.reportTool != null)
        buf.writeln('  · 批改报告（${m.reportTool!.count} 题）');
      if (m.uploadRequest != null)
        buf.writeln('  · 上传请求：${m.uploadRequest!.title}');
      if (m.askQuestion.trim().isNotEmpty)
        buf.writeln('  · 提问：${m.askQuestion}');
      if (m.toolEvents.isNotEmpty) {
        buf.writeln('  · 工具调用：${m.toolEvents.map((e) => e.name).join(' / ')}');
      }
      if (m.hasTokens) {
        buf.writeln(
          '  · Tokens：输入 ${m.tokPrompt} · 输出 ${m.tokCompletion}${m.tokReasoning > 0 ? ' · 思考 ${m.tokReasoning}' : ''}',
        );
      }
    }
    return buf.toString().trim();
  }

  bool _restoreAskData(dynamic data) {
    if (data is! Map) return false;
    List<ChatMsg> clean(List<ChatMsg> msgs) {
      final usable = msgs
          .where(
            (m) =>
                !m.pending &&
                !m.typing &&
                (m.text.isNotEmpty ||
                    m.image.isNotEmpty ||
                    m.html.isNotEmpty ||
                    m.cards.isNotEmpty ||
                    m.plot != null ||
                    m.reportTool != null ||
                    m.uploadRequest != null ||
                    m.askQuestion.trim().isNotEmpty),
          )
          .toList();
      final keep = usable.length > _kAskMaxMsgs
          ? usable.sublist(usable.length - _kAskMaxMsgs)
          : usable;
      if (!keep.any((m) => m.role == 'ai' && m.text == kWarmWelcome)) {
        keep.insert(0, ChatMsg(role: 'ai', text: kWarmWelcome));
      }
      return keep;
    }

    final parsed = <AskSession>[];
    if (data['sessions'] is List) {
      for (final e in (data['sessions'] as List).whereType<Map>()) {
        final s = AskSession.fromJson(Map<String, dynamic>.from(e));
        if (s.messages.isEmpty) continue;
        s.messages = clean(s.messages);
        if (s.id.isEmpty) s.id = _newAskId();
        if (s.createdAt.isEmpty) s.createdAt = _nowIso();
        if (s.updatedAt.isEmpty) s.updatedAt = s.createdAt;
        parsed.add(s);
      }
    } else if (data['messages'] is List) {
      final msgs = (data['messages'] as List)
          .whereType<Map>()
          .map((e) => ChatMsg.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final usable = msgs
          .where(
            (m) =>
                !m.pending &&
                !m.typing &&
                (m.text.isNotEmpty || m.image.isNotEmpty),
          )
          .toList();
      if (usable.isNotEmpty) {
        final now = _nowIso();
        parsed.add(
          AskSession(
            id: _newAskId(),
            createdAt: now,
            updatedAt: now,
            messages: clean(msgs),
          ),
        );
      }
    }
    if (parsed.isEmpty) return false;

    final seen = <String>{};
    var kept = parsed.where((s) => seen.add(s.id)).toList();
    if (kept.length > settings.sessionLimit) {
      kept.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      kept = kept.take(settings.sessionLimit).toList();
    }
    final curId = data['currentId'];
    AskSession current = kept.first;
    if (curId is String && curId.isNotEmpty) {
      for (final s in kept) {
        if (s.id == curId) {
          current = s;
          break;
        }
      }
    }
    askSessions = kept;
    currentAskId = current.id;
    _clearPendingDoc();
    ask.messages = current.messages;
    ask.input = '';
    ask.pendingImage = '';
    ask.inputError = '';
    ask.asking = false;
    _retargetUploadCard();
    return true;
  }

  /// 占位提示文案（生成中的临时正文），停止或失败时应清掉而不是当作回答
  static bool _isAskPlaceholder(String t) {
    final s = t.trim();
    return s.isEmpty ||
        s == '正在思考…' ||
        s == '正在生成交互演示…' ||
        s == '正在绘制函数图像…' ||
        s == '正在向你确认…' ||
        s == '正在生成卡片…';
  }

  /// 工具调用 / 自检 / 续写阶段的占位提示文案（展示在正文末尾的临时状态行）
  static String _normMemoryKind(dynamic raw) {
    final k = raw?.toString().trim().toLowerCase() ?? '';
    if (k == 'preference' || k == 'pref') return 'preference';
    if (k == 'weakness' || k == 'weak') return 'weakness';
    return 'other';
  }

  static String _memoryKindLabel(String kind) => switch (kind) {
    'weakness' => '薄弱点',
    'preference' => '偏好',
    _ => '备注',
  };

  /// 用户自己设定的个人描述（AI 只读、不可通过工具修改）
  void setPersonalDescription(String v) {
    personalDescription = v.trim();
    // 先落盘：保证设置后紧接着读取/重启恢复时一定读到最新值
    final p = _saveAll();
    _changed();
    p.catchError((_) {});
  }

  /// 给系统提示词的完整记忆上下文（两段）：
  /// ① 个人描述 —— 用户自己固定，AI 只能阅读、不可修改；
  /// ② 薄弱点信息 —— AI 可通过 Memory 工具补充/修改，带条目 id 便于精确操作。
  String memoryPromptSummary() {
    final sections = <String>[];
    final desc = personalDescription.trim();
    if (desc.isNotEmpty) {
      sections.add('【用户个人描述（用户自己设定，AI 只能阅读，严禁通过 Memory 工具修改）】\n$desc');
    }
    if (agentMemoryNotes.isNotEmpty) {
      final lines = <String>[];
      for (final e in agentMemoryNotes.take(30)) {
        final c = e.content.length > 80
            ? '${e.content.substring(0, 80)}…'
            : e.content;
        lines.add('  - id=${e.id} [${_memoryKindLabel(e.kind)}] $c');
      }
      sections.add(
        '【薄弱点信息（AI 可通过 Memory 工具补充/修改，含条目 id）】\n${lines.join('\n')}',
      );
    }
    return sections.join('\n\n');
  }

  /// 执行 Memory 工具调用：读取（read）/ 新增（add）/ 更新（update）/ 删除（remove）。
  /// 返回 JSON 字符串作为 tool 消息结果回传给模型。
  String runMemoryTool(String rawArgs) {
    Map<String, dynamic> j = <String, dynamic>{};
    try {
      final decoded = jsonDecode(rawArgs);
      if (decoded is Map) j = Map<String, dynamic>.from(decoded);
    } catch (e) { logIgnored(e); }
    final actionRaw = (j['action'] ?? 'read').toString().trim().toLowerCase();
    final action = switch (actionRaw) {
      'write' => 'add',
      'edit' => 'update',
      'delete' => 'remove',
      _ => actionRaw,
    };
    // 个人描述由用户自己设定，AI 只读，禁止通过 Memory 工具修改
    final rawKind = (j['kind'] ?? '').toString().trim().toLowerCase();
    if (action != 'read' &&
        (rawKind == 'personal' ||
            rawKind == 'profile' ||
            rawKind == 'description' ||
            rawKind == '个人描述' ||
            (j['target'] ?? '').toString().trim().toLowerCase() ==
                'personaldescription')) {
      return jsonEncode({
        'ok': false,
        'action': action,
        'error': '用户个人描述为只读，AI 不能修改；只能通过 Memory 工具补充薄弱点信息',
      });
    }
    final hasKindFilter =
        j['kind'] != null && j['kind'].toString().trim().isNotEmpty;
    final kind = _normMemoryKind(j['kind']);
    final id = (j['id'] ?? '').toString().trim();
    final content = (j['content'] ?? j['text'] ?? '').toString().trim();
    final nowIso = DateTime.now().toIso8601String();

    Map<String, dynamic> itemJson(AgentMemoryItem e) => {
      'id': e.id,
      'kind': e.kind,
      'kindLabel': _memoryKindLabel(e.kind),
      'content': e.content,
    };

    String finish(Map<String, dynamic> res, {bool changed = false}) {
      if (changed) {
        if (agentMemoryNotes.length > 100) {
          agentMemoryNotes = agentMemoryNotes.take(100).toList();
        }
        _saveAll();
        _changed();
      }
      return jsonEncode({'ok': true, ...res, 'count': agentMemoryNotes.length});
    }

    switch (action) {
      case 'read':
        final list = agentMemoryNotes
            .where((e) => !hasKindFilter || e.kind == kind)
            .map(itemJson)
            .toList();
        return finish({'action': 'read', 'items': list});
      case 'add':
        if (content.isEmpty) {
          return jsonEncode({
            'ok': false,
            'action': 'add',
            'error': '缺少 content，无法新增记忆',
          });
        }
        final existing = agentMemoryNotes.where(
          (e) => e.kind == kind && e.content == content,
        );
        if (existing.isNotEmpty) {
          existing.first.updatedAt = nowIso;
          return finish({
            'action': 'add',
            'deduplicated': true,
            'item': itemJson(existing.first),
          });
        }
        final idNew =
            'm${DateTime.now().millisecondsSinceEpoch}_${_memorySeq++}';
        final item = AgentMemoryItem(
          id: idNew,
          kind: kind,
          content: content,
          updatedAt: nowIso,
        );
        agentMemoryNotes.insert(0, item);
        return finish({'action': 'add', 'item': itemJson(item)}, changed: true);
      case 'update':
        int idx = id.isEmpty
            ? -1
            : agentMemoryNotes.indexWhere((e) => e.id == id);
        if (idx < 0) {
          final oldC = (j['oldContent'] ?? '').toString().trim();
          if (oldC.isNotEmpty) {
            idx = agentMemoryNotes.indexWhere(
              (e) => e.content == oldC && (!hasKindFilter || e.kind == kind),
            );
          }
        }
        if (idx < 0 && content.isNotEmpty) {
          // 未找到指定 id：按新增写入，避免模型漏先 read 时更新丢失
          final idNew =
              'm${DateTime.now().millisecondsSinceEpoch}_${_memorySeq++}';
          final item = AgentMemoryItem(
            id: idNew,
            kind: hasKindFilter ? kind : 'weakness',
            content: content,
            updatedAt: nowIso,
          );
          agentMemoryNotes.insert(0, item);
          return finish({
            'action': 'update',
            'upsertAdded': true,
            'item': itemJson(item),
          }, changed: true);
        }
        if (idx < 0) {
          return jsonEncode({
            'ok': false,
            'action': 'update',
            'error': '未找到对应的记忆条目（请先用 read 获取 id）',
          });
        }
        final target = agentMemoryNotes[idx];
        if (content.isNotEmpty) target.content = content;
        if (hasKindFilter) target.kind = kind;
        target.updatedAt = nowIso;
        return finish({
          'action': 'update',
          'item': itemJson(target),
        }, changed: true);
      case 'remove':
        int idx = id.isEmpty
            ? -1
            : agentMemoryNotes.indexWhere((e) => e.id == id);
        if (idx < 0 && content.isNotEmpty) {
          idx = agentMemoryNotes.indexWhere((e) => e.content == content);
        }
        if (idx < 0) {
          return jsonEncode({
            'ok': false,
            'action': 'remove',
            'error': '未找到要删除的记忆条目',
          });
        }
        final removed = agentMemoryNotes.removeAt(idx);
        return finish({
          'action': 'remove',
          'removed': itemJson(removed),
        }, changed: true);
      default:
        return jsonEncode({
          'ok': false,
          'error': '不支持的 Memory action：$action（支持 read/add/update/remove）',
        });
    }
  }

  static String _activityHint(String? activity) {
    switch (activity) {
      case 'render_card':
        return '正在生成卡片…';
      case 'render_html':
        return '正在生成交互演示…';
      case 'render_plot':
        return '正在绘制函数图像…';
      case 'ask_user':
        return '正在整理问题…';
      case 'memory':
        return '正在读取/更新记忆…';
      case 'show':
        return '正在展示上一条内容…';
      case 'modify':
        return '正在修改上一条内容…';
      case 'report':
        return '正在上传批改报告…';
      case 'upload':
        return '正在整理上传请求…';
      case 'dev_mode':
        return '正在打开开发者选项…';
      case 'probe':
        return '正在检查生成内容…';
      case 'continue':
        return '正在继续讲解…';
      case 'tool':
        // 模型调用未识别的工具时也给出占位，避免界面像直接输出结束
        return '正在调用工具…';
      default:
        return '';
    }
  }

  /// 停止正在生成的答疑回复：保留已输出的正文 / 思考过程，清理不完整的工具结果
  void stopAsk() {
    if (!ask.asking) return;
    // 只停止当前展示会话的请求，其他会话的后台生成不受影响
    _askRunning.remove(currentAskId)?.cancel();
    ask.asking = false;
    final m = ask.messages.isNotEmpty && ask.messages.last.role == 'ai'
        ? ask.messages.last
        : null;
    if (m != null &&
        (m.pending ||
            m.typing ||
            m.reasoningActive ||
            _isAskPlaceholder(m.text))) {
      // typing=true 表示工具参数仍在流式写入（HTML / 选项不完整），不可保留
      final incompleteTool = m.typing;
      m.pending = false;
      m.thinking = false;
      m.typing = false;
      m.toolStatus = '';
      _finishReasoning(m);
      if (incompleteTool) {
        m.html = '';
        m.htmlTitle = '';
        m.askQuestion = '';
        m.askOptions = [];
        m.plot = null;
      }
      if (_isAskPlaceholder(m.text)) m.text = '';
      final hasContent =
          m.text.trim().isNotEmpty ||
          m.reasoning.trim().isNotEmpty ||
          m.html.isNotEmpty ||
          m.cards.isNotEmpty ||
          m.plot != null ||
          m.askQuestion.trim().isNotEmpty;
      if (!hasContent) {
        ask.messages.remove(m);
      } else {
        m.note = '已停止生成';
      }
    }
    _touchAsk();
    _changed();
    _saveAll();
    _toast('已停止');
  }

  /// 兼容旧调用：新建会话（旧会话保留，可在侧边栏切回）
  void clearAsk() => newAskSession();

  Future<void> sendAsk([String? preset]) => _sendAsk(preset: preset);

  /// 长按消息「再发送一次」：
  /// 用户消息重发其内容（文本/图片/文档）；AI 回复则重发它前面最近一条用户提问以重新生成。
  Future<void> resendMessage(ChatMsg m) async {
    if (ask.asking) {
      _toast('AI回复中', 'warning');
      return;
    }
    var target = m;
    if (m.role != 'user') {
      ChatMsg? prev;
      final idx = ask.messages.indexOf(m);
      for (var i = idx - 1; i >= 0; i--) {
        if (ask.messages[i].role == 'user') {
          prev = ask.messages[i];
          break;
        }
      }
      if (prev == null) {
        _toast('没有可重发的提问', 'warning');
        return;
      }
      target = prev;
    }
    final img = target.image;
    final raw = target.text.trim();
    // 纯图片消息的展示文本为「（图片）」，重发时按空文本 + 图片处理
    final text = (raw == '（图片）' && img.isNotEmpty) ? '' : raw;
    await _sendAsk(
      preset: text,
      resend: true,
      resendImage: img,
      resendDocId: target.docId.isEmpty ? null : target.docId,
      resendDocName: target.docName,
    );
  }

  Future<void> _sendAsk({
    String? preset,
    bool resend = false,
    String? resendImage,
    String? resendDocId,
    String? resendDocName,
    // 上传卡片提交：直接携带已上传中的图片与文档 id，不经过输入栏
    List<String>? directImages,
    List<String>? directDocIds,
    String? directDocName,
  }) async {
    ime.commitPending();
    if (ask.asking) {
      _toast('AI回复中', 'warning');
      return;
    }
    final text = (preset ?? ask.input).trim();
    final imgs = resendImage != null
        ? [resendImage]
        : (directImages != null
              ? List<String>.from(directImages)
              : List<String>.from(ask.pendingImages));
    final docs =
        resendDocId != null || directImages != null || directDocIds != null
        ? <DocAttachment>[]
        : List<DocAttachment>.from(ask.pendingDocs);
    final docIds = resendDocId != null
        ? [resendDocId]
        : (directDocIds != null
              ? List<String>.from(directDocIds)
              : docs.map((d) => d.fileId).where((e) => e.isNotEmpty).toList());
    final docName =
        resendDocName ??
        (directDocName != null && directDocName.isNotEmpty
            ? directDocName
            : docs.map((d) => d.name).join('、'));
    if (docs.any((d) => d.uploading || !d.ready)) {
      _toast('文档还在解析中，请稍候', 'warning');
      return;
    }
    if (text.isEmpty && imgs.isEmpty && docIds.isEmpty) {
      _toast('请输入问题', 'warning');
      return;
    }
    // 用户没有点选项而是直接输入：把最近一条等待回答的提问卡片标记为已回复
    for (var i = ask.messages.length - 1; i >= 0; i--) {
      final m = ask.messages[i];
      if (m.role == 'user') break;
      if (m.askQuestion.trim().isNotEmpty) {
        if (m.askAnswer.isEmpty) {
          m.askAnswer = text.isEmpty ? '（图片）' : text;
        }
        break;
      }
    }
    // 彩蛋：新对话的第一句话是「摸鱼一刻」时，不请求大模型，直接回复并附超链接
    if (text == '摸鱼一刻' &&
        imgs.isEmpty &&
        docIds.isEmpty &&
        !AskSession.hasUser(ask.messages)) {
      ask.messages.add(ChatMsg(role: 'user', text: '摸鱼一刻'));
      ask.messages.add(
        ChatMsg(role: 'ai', text: '懂你意思😉', actionUrl: kMoyuUrl),
      );
      if (!resend) {
        ask.input = '';
        ask.pendingImages.clear();
        ask.pendingDocs.clear();
        _docSeq++;
      }
      ask.inputError = '';
      _touchAsk();
      _changed();
      _saveAll();
      return;
    }
    final shownText = text.isEmpty
        ? (docIds.isNotEmpty ? '请查看这份文档。' : '（图片）')
        : text;
    final userMsg = ChatMsg(
      role: 'user',
      text: shownText,
      image: imgs.isNotEmpty ? imgs.first : '',
      extraImages: imgs.skip(1).toList(),
      docId: docIds.isNotEmpty ? docIds.first : '',
      docName: docName,
      extraDocIds: docIds.skip(1).toList(),
    );
    ask.messages.add(userMsg);
    // 记录上一条 AI 提问 / 上传请求卡片对应的用户回复（不用直接改消息文本的交互）
    // 上一条 AI 消息（此时最新一条是刚加入的用户消息）
    if (ask.messages.length >= 2) {
      final m = ask.messages[ask.messages.length - 2];
      if (m.role != 'user') {
        if (m.uploadRequest != null && m.uploadAnswer.isEmpty) {
          m.uploadAnswer = shownText;
        }
        if (m.askQuestion.trim().isNotEmpty && m.askAnswer.isEmpty) {
          m.askAnswer = shownText;
        }
      }
    }
    if (!resend) {
      ask.input = '';
      ask.pendingImages.clear();
      ask.pendingDocs.clear();
      _docSeq++;
    }
    ask.inputError = '';
    final aiMsg = ChatMsg(
      role: 'ai',
      text: '正在思考…',
      typing: true,
      pending: true,
    );
    // 捕获发起请求时的会话及其消息列表：切换会话后流回调仍写回这里，
    // 而不是写到当前展示的新会话去。
    final sessionId = currentAskId;
    final sessionMsgs = ask.messages;
    // Show / Modify 改写的对象：本轮之前最近一条 AI 回复
    ChatMsg? lastAi;
    for (var i = sessionMsgs.length - 1; i >= 0; i--) {
      final m = sessionMsgs[i];
      if (identical(m, userMsg)) continue;
      if (m.role == 'ai' && !m.pending && !m.error) {
        lastAi = m;
        break;
      }
    }
    sessionMsgs.add(aiMsg);
    _touchAsk();
    // 保活通知上下文：标题用对话标题，阶段初始为「生成中」
    _notiTitle = _askSessionById(sessionId)?.title ?? '';
    _notiPhase = 'text';
    ask.asking = true;
    _changed();
    final logSince = DateTime.now();
    final token = LlmCancelToken();
    _askRunning[sessionId] = token;
    MockReply? res;
    String? fallbackNote;
    String? errMsg;
    var streamed = false;
    final usage = <int>[0, 0, 0, 0];
    // 思考结束：累计耗时，界面自动折叠为「已深度思考 N 秒」
    void endReasoning() {
      _finishReasoning(aiMsg);
    }

    final useDemo = demoMode;
    String cleanPlot(String full) {
      // AI 反馈上传内容无法识别时，以 [INPUT_ERROR] 开头：剥离标记并记录提示
      if (full.trimLeft().startsWith('[INPUT_ERROR]')) {
        // 仅当用户仍停留在该会话时才写入顶部提示，避免污染别的会话
        if (sessionId == currentAskId && ask.inputError.isEmpty) {
          ask.inputError = full
              .trimLeft()
              .replaceFirst('[INPUT_ERROR]', '')
              .trim()
              .replaceAll(RegExp(r'\s+'), ' ');
        }
      }
      return PlotSpec.stripTags(
        full.replaceFirst(RegExp(r'^\s*\[INPUT_ERROR\]'), ''),
      );
    }

    if (!settings.llmReady) {
      if (useDemo) {
        fallbackNote = '本地示例回复（未配置 API）';
        await Future.delayed(const Duration(milliseconds: 280));
        res = mockAskReply(text, imgs.isNotEmpty);
      } else {
        errMsg = '未配置API';
      }
    } else {
      try {
        final prior = sessionMsgs.length >= 2
            ? sessionMsgs.sublist(0, sessionMsgs.length - 2)
            : <ChatMsg>[];
        res = await Llm.ask(
          settings,
          prior,
          text,
          imgs.isNotEmpty ? imgs.first : '',
          docId: docIds.isNotEmpty ? docIds.first : '',
          imgs: imgs.skip(1).toList(),
          docIds: docIds.skip(1).toList(),
          cancel: token,
          onReasoning: (full) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            if (full.trim().isEmpty) return;
            if (!aiMsg.reasoningActive) {
              aiMsg.reasoningActive = true;
              aiMsg.reasoningStartedAt = DateTime.now();
              aiMsg.pending = false;
              aiMsg.thinking = false;
              aiMsg.typing = false;
              aiMsg.toolStatus = '';
              if (aiMsg.text == '正在思考…') aiMsg.text = '';
            }
            aiMsg.reasoning = full;
            _streamChanged();
          },
          onDelta: (full) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            streamed = true;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.typing = false;
            aiMsg.toolStatus = '';
            aiMsg.text = cleanPlot(full);
            _streamChanged();
          },
          // 工具调用 / 自检 / 续写阶段的占位提示：还没有任何可展示内容时
          // 也明确告诉用户 AI 正在做什么，避免看起来像没有输出
          onActivity: (activity) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            final hint = _activityHint(activity);
            if (aiMsg.toolStatus == hint) return;
            // 同一工具的参数仍在流式写入时会反复回调：若该工具的结果已经
            // 展示出来且占位已清空，就不要再把占位加回去，避免闪烁
            final produced =
                (activity == 'render_html' && aiMsg.html.isNotEmpty) ||
                (activity == 'render_plot' && aiMsg.plot != null) ||
                (activity == 'ask_user' && aiMsg.askQuestion.trim().isNotEmpty);
            if (produced && aiMsg.toolStatus.isEmpty) return;
            aiMsg.toolStatus = hint;
            if (hint.isNotEmpty &&
                aiMsg.text.trim().isNotEmpty &&
                _isAskPlaceholder(aiMsg.text)) {
              aiMsg.text = '';
            }
            // 保活通知同步阶段：卡片 / 演示生成期间显示「生成卡片中…」
            final nextPhase =
                (activity == 'render_card' || activity == 'render_html')
                ? 'card'
                : 'text';
            if (nextPhase != _notiPhase) {
              _notiPhase = nextPhase;
              Native.setGenerating(true, title: _notiTitle, phase: _notiPhase);
            }
            _streamChanged();
          },
          // render_html 工具调用：流式预览正在生成的 HTML 演示卡片
          onHtml: (title, html) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            final t = title.trim();
            if (t.isNotEmpty) aiMsg.htmlTitle = t;
            if (html.isNotEmpty) {
              if (aiMsg.text == '正在思考…' || aiMsg.text == '正在生成交互演示…') {
                aiMsg.text = '';
              }
              aiMsg.html = html;
              aiMsg.typing = true;
              aiMsg.toolStatus = '';
            } else if (aiMsg.toolStatus.isEmpty) {
              // 还没有可用 HTML：保留占位提示（工具仍在流式生成）
              aiMsg.toolStatus = '正在生成交互演示…';
            }
            _streamChanged();
          },
          // render_card 工具调用：卡片完成后立即按当前位置插入正文
          onCard: (card) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.typing = false;
            aiMsg.toolStatus = '';
            aiMsg.cards = [...aiMsg.cards, card];
            _streamChanged();
          },
          // render_plot 工具调用：参数可解析后立即展示函数图像卡片
          onPlot: (spec) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.toolStatus = '';
            if (aiMsg.text == '正在思考…' || aiMsg.text == '正在绘制函数图像…') {
              aiMsg.text = '';
            }
            aiMsg.plot = spec.toStorageString();
            _streamChanged();
          },
          onAskItems: (items) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            if (items.isNotEmpty) {
              if (aiMsg.text == '正在思考…' || aiMsg.text == '正在向你确认…') {
                aiMsg.text = '';
              }
              aiMsg.askItems = items;
              aiMsg.askQuestion = items.first.text;
              aiMsg.askOptions = items.first.options;
              aiMsg.typing = true;
              aiMsg.toolStatus = '';
            } else if (aiMsg.toolStatus.isEmpty) {
              aiMsg.toolStatus = '正在整理问题…';
              aiMsg.typing = true;
            }
            _streamChanged();
          },
          // ask_user 工具调用：实时展示问题与选项，用户点击后作为下一条回复发送
          onAskUser: (question, options) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            final q = question.trim();
            if (q.isNotEmpty) {
              if (aiMsg.text == '正在思考…' || aiMsg.text == '正在向你确认…') {
                aiMsg.text = '';
              }
              aiMsg.askQuestion = q;
              aiMsg.askOptions = options.take(4).toList();
              aiMsg.typing = true;
              aiMsg.toolStatus = '';
            } else if (aiMsg.toolStatus.isEmpty) {
              aiMsg.toolStatus = '正在整理问题…';
              aiMsg.typing = true;
            }
            _streamChanged();
          },
          onMemory: (args) => runMemoryTool(args),
          onReport: (r) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            _applyReport(aiMsg, r);
          },
          onUploadRequest: (req) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            _applyUploadRequest(aiMsg, req);
          },
          onDeveloperMode: () {
            if (!token.isCancelled) requestDevModePrompt();
          },
          onToolEvent: (ev) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            _applyLlmTool(sessionMsgs, aiMsg, userMsg, ev, lastAi: lastAi);
          },
          usageSink: usage,
        );
      } catch (e) {
        if (token.isCancelled) {
          if (sessionMsgs.contains(aiMsg)) aiMsg.toolStatus = '';
          if (identical(_askRunning[sessionId], token)) {
            _askRunning.remove(sessionId);
            _syncAskRunning();
          }
          return;
        }
        if (useDemo && !_isInterrupted(e)) {
          fallbackNote = '大模型调用失败，以上为本地示例回复';
          _toast('已用示例回复', 'warning');
          res = mockAskReply(text, imgs.isNotEmpty);
        } else {
          errMsg = _isInterrupted(e) ? '请求中断' : '请求失败';
        }
      }
    }
    if (identical(_askRunning[sessionId], token)) {
      _askRunning.remove(sessionId);
      // 只复位当前展示会话的状态：后台会话完成时不影响用户正在看的新会话
      _syncAskRunning();
    }
    if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
    {
      // 流式未带 usage 时，用本次日志兜底（整段响应已在日志里）
      if (usage[0] + usage[1] + usage[2] == 0) {
        final lid = recentLogId(logSince);
        final lg = lid == null ? null : devLog(lid);
        if (lg != null) {
          final u = Llm.extractUsageFromRaw(lg.response);
          usage.addAll(u);
        }
      }
    }
    aiMsg.tokPrompt += usage[0];
    aiMsg.tokCompletion += usage[1];
    aiMsg.tokReasoning += usage[2];
    if (usage.length > 3) aiMsg.tokCacheHit += usage[3];
    aiMsg.pending = false;
    aiMsg.thinking = false;
    aiMsg.toolStatus = '';
    endReasoning();
    aiMsg.logId = recentLogId(logSince) ?? '';
    if (errMsg != null) {
      // 本轮异常结束：工具参数可能被截断，统一清理不完整的演示 / 图像 / 提问
      aiMsg.typing = false;
      aiMsg.html = '';
      aiMsg.htmlTitle = '';
      aiMsg.plot = null;
      aiMsg.askQuestion = '';
      aiMsg.askOptions = [];
      aiMsg.askItems = [];
      // 未开启演示模式：不生成示例回复，直接显示错误
      if (streamed && aiMsg.text.trim().isNotEmpty && aiMsg.text != '正在思考…') {
        aiMsg.note = '生成中断：$errMsg';
      } else {
        aiMsg.error = true;
        aiMsg.text = errMsg;
      }
      _toast(errMsg == '请求中断' ? '请求中断' : '请求失败', 'error');
      _notifyAskResult(sessionId, aiMsg, '回答未生成：$errMsg');
      _saveAll();
      _changed();
      return;
    }
    if (res == null) return;
    if (res.plot != null) aiMsg.plot = res.plot;
    if (res.html.isNotEmpty) {
      aiMsg.html = res.html;
      if (res.htmlTitle.isNotEmpty) aiMsg.htmlTitle = res.htmlTitle;
    }
    if (res.cards.isNotEmpty) {
      aiMsg.cards = List<HtmlCard>.from(res.cards);
    }
    if (res.askItems.isNotEmpty) {
      aiMsg.askItems = res.askItems;
    }
    if (res.askQuestion.trim().isNotEmpty) {
      aiMsg.askQuestion = res.askQuestion.trim();
      if (res.askOptions.isNotEmpty) {
        aiMsg.askOptions = List<String>.from(res.askOptions);
      }
    }
    if (res.report != null) _applyReport(aiMsg, res.report!);
    if (res.uploadRequest != null)
      _applyUploadRequest(aiMsg, res.uploadRequest!);
    if (fallbackNote != null) aiMsg.note = fallbackNote;
    final finalText = cleanPlot(res.text);
    final hasRichTool =
        res.html.isNotEmpty ||
        res.cards.isNotEmpty ||
        res.plot != null ||
        aiMsg.plot != null ||
        res.askQuestion.trim().isNotEmpty ||
        aiMsg.askQuestion.trim().isNotEmpty ||
        aiMsg.reportTool != null ||
        aiMsg.uploadRequest != null;
    if (streamed || hasRichTool) {
      // 已流式展示或已生成工具结果：替换为最终文本并持久化答疑记录
      aiMsg.typing = false;
      aiMsg.pending = false;
      aiMsg.thinking = false;
      aiMsg.text = finalText;
      _changed();
      _notifyAskResult(sessionId, aiMsg, finalText);
      _saveAll();
      return;
    }
    // 非流式：同样检测并剥离上传异常标记
    _changed();
    _notifyAskResult(sessionId, aiMsg, finalText);
    Future.delayed(const Duration(milliseconds: 60), () {
      if (!sessionMsgs.contains(aiMsg)) return;
      _typeMessage(aiMsg, finalText, onDone: _saveAll);
    });
  }

  /// 把 ShowReport 解析结果合并到消息：同一回复中多次调用会合并成一张可切换题目的报告卡
  void _applyReport(ChatMsg m, ReportToolArgs r) {
    final prev = m.reportTool;
    if (r.isExam) {
      m.reportTool = r;
    } else if (prev == null) {
      m.reportTool = r;
    } else if (prev.isExam) {
      if (prev.exam!.rows.isEmpty) m.reportTool = r;
    } else {
      final items = <ReportItem>[...prev.resolvedItems, ...r.resolvedItems];
      m.reportTool = ReportToolArgs(
        items: items,
        note: r.note.trim().isNotEmpty ? r.note.trim() : prev.note,
      );
    }
    if (m.text == '正在思考…' || _isAskPlaceholder(m.text)) m.text = '';
    m.pending = false;
    m.thinking = false;
    m.typing = true;
    m.toolStatus = '';
  }

  /// 记录 ask_for_upload 上传请求
  void _applyUploadRequest(ChatMsg m, UploadRequest req) {
    m.uploadRequest = req;
    if (m.uploadAnswer.trim().isEmpty) askUploadTarget = m;
    if (m.text == '正在思考…' || _isAskPlaceholder(m.text)) m.text = '';
    m.pending = false;
    m.thinking = false;
    m.typing = true;
    m.toolStatus = '';
  }

  /// 处理 LLM 工具事件（Show / Modify / AskForUpload / ShowReport / Memory）
  /// - Show：把上一条 AI 消息的正文/卡片/函数图像/交互演示/提问/报告按参数再展示一遍，不重新生成；
  /// - Modify：就地修改上一条 AI 消息的某些字段；若上一轮只有 Show（内容属于更早的一条），则新建消息承载修改结果；
  /// - AskForUpload / ShowReport：由对应回调处理，这里只记录调试事件
  void _applyLlmTool(
    List<ChatMsg> list,
    ChatMsg current,
    ChatMsg? userMsg,
    ToolEvent ev, {
    ChatMsg? lastAi,
  }) {
    final name = Llm.canonToolName(ev.name);
    current.toolEvents = [
      ...current.toolEvents,
      ToolEvent(name, ev.arguments, ev.result),
    ];
    if (name == 'Show') {
      final shown = _buildShownMsg(lastAi, ev.arguments);
      if (shown == null) return;
      if (_isAskPlaceholder(current.text) || current.text == '正在展示上一条内容…')
        current.text = '';
      current.text = shown.text;
      current.cards = shown.cards;
      current.plot = shown.plot;
      current.html = shown.html;
      current.htmlTitle = shown.htmlTitle;
      current.askQuestion = shown.askQuestion;
      current.askOptions = shown.askOptions;
      current.askItems = shown.askItems;
      current.reportTool = shown.reportTool;
      current.uploadRequest = shown.uploadRequest;
      current.pending = false;
      current.thinking = false;
      current.typing = true;
      current.toolStatus = '';
      return;
    }
    if (name == 'Modify') {
      dynamic j;
      try {
        j = jsonDecode(ev.arguments);
      } catch (_) {
        return;
      }
      if (j is! Map) return;
      final fields = j['fields'] is Map ? (j['fields'] as Map) : j;
      // 上一条回复只是 Show（内容来自更早的消息）：修改结果用新消息承载，避免改动更早的回复
      ChatMsg? target = lastAi;
      if (target != null && target.toolEvents.any((e) => e.name == 'Show')) {
        target = null;
      }
      if (target == null) {
        final fresh = _buildShownMsg(lastAi, '{}');
        if (fresh == null) return;
        current.text = fresh.text;
        current.cards = fresh.cards;
        current.plot = fresh.plot;
        current.html = fresh.html;
        current.htmlTitle = fresh.htmlTitle;
        current.askQuestion = fresh.askQuestion;
        current.askOptions = fresh.askOptions;
        current.askItems = fresh.askItems;
        current.reportTool = fresh.reportTool;
        current.uploadRequest = fresh.uploadRequest;
        target = current;
      }
      _applyModifyFields(target, fields);
      // 同步到正在展示的消息（同一条时内容已更新；新建时 current 已复制）
      if (!identical(target, current)) {
        current.text = target.text;
        current.cards = target.cards;
        current.plot = target.plot;
        current.html = target.html;
        current.htmlTitle = target.htmlTitle;
        current.askQuestion = target.askQuestion;
        current.askOptions = target.askOptions;
        current.askItems = target.askItems;
        current.reportTool = target.reportTool;
      }
      current.pending = false;
      current.thinking = false;
      current.typing = true;
      current.toolStatus = '';
      // Show 的来源（更早的 AI 消息）标记为已被修改，避免下次 Modify 又误改它
      if (lastAi != null && lastAi.toolEvents.isNotEmpty) {
        lastAi.toolEvents = [
          ...lastAi.toolEvents,
          const ToolEvent('Modify', '', '内容已被后续 Modify 修改'),
        ];
      }
      return;
    }
    if (name == 'Memory') {
      return;
    }
  }

  /// 按 Show 参数从上一条 AI 消息构建展示内容
  ChatMsg? _buildShownMsg(ChatMsg? prev, String raw) {
    if (prev == null) return null;
    Map params = const {};
    try {
      final j = jsonDecode(raw.trim().isEmpty ? '{}' : raw);
      if (j is Map) {
        final inner = j['params'] ?? j['arguments'] ?? j['options'];
        if (inner is Map) {
          params = Map<String, dynamic>.from(inner);
        } else {
          params = Map<String, dynamic>.from(j);
        }
        // 兼容流式被截断的半截 JSON：宽松查找参数后缀
        if (params.isEmpty && raw.contains('params')) {
          final m = RegExp(r'"params"\s*:\s*(\{[^}]*\})').firstMatch(raw);
          if (m != null) {
            try {
              final p = jsonDecode(m.group(1)!);
              if (p is Map) params = Map<String, dynamic>.from(p);
            } catch (e) { logIgnored(e); }
          }
        }
      }
    } catch (_) {
      // 参数无法解析：按「全部再展示」处理
    }
    bool flag(String k) {
      final v = params[k];
      if (v is bool) return v;
      if (v is String) return v.toLowerCase() != 'false';
      return v == null || v != 0;
    }

    final hasCardSel =
        params['cards'] is List && (params['cards'] as List).isNotEmpty;
    final hasTextSel =
        params['texts'] is List && (params['texts'] as List).isNotEmpty;
    final wantText = params.containsKey('text') ? flag('text') : true;
    final wantPlot = params.containsKey('plot') ? flag('plot') : true;
    final wantHtml = params.containsKey('html') ? flag('html') : true;
    final wantCards = params.containsKey('cards')
        ? (params['cards'] == true || hasCardSel)
        : true;
    final wantReport = params.containsKey('report') ? flag('report') : true;
    final wantAsk = params.containsKey('ask') ? params['ask'] : null;
    final out = ChatMsg(role: 'ai');
    // 正文
    if (hasTextSel) {
      final paras = prev.text
          .split(RegExp(r'\n\s*\n'))
          .where((p) => p.trim().isNotEmpty)
          .toList();
      final sel = <String>[];
      for (final e in (params['texts'] as List)) {
        final idx = e is num ? e.toInt() : int.tryParse('$e');
        if (idx != null && idx >= 1 && idx <= paras.length)
          sel.add(paras[idx - 1].trim());
      }
      out.text = sel.join('\n\n');
    } else if (wantText) {
      out.text = prev.text;
    }
    // 卡片
    if (wantCards) {
      if (hasCardSel) {
        for (final e in (params['cards'] as List)) {
          final idx = e is num ? e.toInt() : int.tryParse('$e');
          if (idx != null && idx >= 1 && idx <= prev.cards.length) {
            out.cards.add(prev.cards[idx - 1]);
          }
        }
      } else {
        out.cards.addAll(prev.cards);
      }
    }
    if (wantPlot) out.plot = prev.plot;
    if (wantHtml) {
      out.html = prev.html;
      out.htmlTitle = prev.htmlTitle;
    }
    if (wantReport) out.reportTool = prev.reportTool;
    // 提问 / 上传请求：只有用户还没回复时才再次显示
    if ((wantAsk == null || wantAsk == true) &&
        prev.askQuestion.trim().isNotEmpty &&
        prev.askAnswer.trim().isEmpty) {
      out.askItems = prev.askItems;
      out.askQuestion = prev.askQuestion;
      out.askOptions = prev.askOptions;
    }
    if ((wantAsk == null || wantAsk == true) &&
        prev.uploadRequest != null &&
        prev.uploadAnswer.trim().isEmpty) {
      out.uploadRequest = prev.uploadRequest;
    }
    final order = params['order'] is List
        ? (params['order'] as List).map((e) => '$e').toList()
        : null;
    if (order != null && order.isNotEmpty) {
      // 按 order 组合：仅保留 order 中出现的部件（text / plot / html / card:序号 / report）
      final cardsInOrder = <HtmlCard>[];
      var takeText = false,
          takePlot = false,
          takeHtml = false,
          takeReport = false;
      for (final o in order) {
        if (o == 'text') takeText = true;
        if (o == 'plot') takePlot = true;
        if (o == 'html') takeHtml = true;
        if (o == 'report') takeReport = true;
        if (o.startsWith('card:')) {
          final idx = int.tryParse(o.substring(5));
          if (idx != null && idx >= 1 && idx <= prev.cards.length) {
            cardsInOrder.add(prev.cards[idx - 1]);
          }
        }
      }
      if (!takeText) out.text = '';
      if (!takePlot) out.plot = null;
      if (!takeHtml) {
        out.html = '';
        out.htmlTitle = '';
      }
      if (!takeReport) out.reportTool = null;
      out.cards = cardsInOrder;
    }
    final title = params['title'];
    if (title is String && title.trim().isNotEmpty) {
      if (out.html.isNotEmpty) out.htmlTitle = title.trim();
      if (out.cards.isNotEmpty) {
        out.cards = [
          for (final c in out.cards)
            HtmlCard(
              title: title.trim(),
              html: c.html,
              image: c.image,
              url: c.url,
              aspect: c.aspect,
              offset: c.offset,
            ),
        ];
      }
    }
    return out;
  }

  /// Modify：按 fields 就地修改消息的正文 / 卡片 / 函数图像 / 交互演示
  void _applyModifyFields(ChatMsg target, Map fields) {
    // 正文
    final hasText =
        fields['text'] is String &&
        (fields['text'] as String).trim().isNotEmpty;
    final hasTexts = fields['texts'] is List;
    if (hasTexts) {
      target.text = (fields['texts'] as List).whereType<String>().join('\n\n');
    } else if (hasText) {
      final t = (fields['text'] as String);
      final mode = '${fields['replace'] ?? 'whole'}';
      if (mode == 'append') {
        final sep = target.text.trim().isEmpty ? '' : '\n\n';
        target.text = '${target.text.trimRight()}$sep${t.trim()}';
      } else {
        target.text = t.trim();
      }
    }
    // 交互演示 / 网页卡片
    final html = fields['html'] is String
        ? (fields['html'] as String).trim()
        : '';
    if (html.isNotEmpty) {
      final title = fields['title'] is String
          ? (fields['title'] as String).trim()
          : '';
      final idxRaw = fields['card_index'] ?? fields['index'] ?? fields['card'];
      final idx = idxRaw is num
          ? idxRaw.toInt()
          : int.tryParse('${idxRaw ?? ''}');
      final isHtmlTarget =
          fields['target'] == 'html' || fields['target'] == 'demo';
      if (isHtmlTarget ||
          (target.html.isNotEmpty &&
              (idx == null || idx <= 0) &&
              target.cards.isEmpty)) {
        target.html = html;
        if (title.isNotEmpty) target.htmlTitle = title;
      } else if (idx != null && idx >= 1 && idx <= target.cards.length) {
        final old = target.cards[idx - 1];
        target.cards = [
          ...target.cards.sublist(0, idx - 1),
          HtmlCard(
            title: title.isNotEmpty ? title : old.title,
            html: html,
            image: old.image,
            url: old.url,
            aspect: old.aspect,
            offset: old.offset,
          ),
          ...target.cards.sublist(idx),
        ];
      } else if (idx != null && idx == target.cards.length + 1) {
        target.cards = [
          ...target.cards,
          HtmlCard(title: title, html: html, offset: target.text.length),
        ];
      } else if (target.html.isNotEmpty) {
        // 无法判断时优先当作交互演示更新
        target.html = html;
        if (title.isNotEmpty) target.htmlTitle = title;
      }
    } else if (fields['title'] is String &&
        (fields['title'] as String).trim().isNotEmpty) {
      final title = (fields['title'] as String).trim();
      final idxRaw = fields['card_index'] ?? fields['index'];
      final idx = idxRaw is num
          ? idxRaw.toInt()
          : int.tryParse('${idxRaw ?? ''}');
      if (idx != null && idx >= 1 && idx <= target.cards.length) {
        final old = target.cards[idx - 1];
        target.cards = [
          ...target.cards.sublist(0, idx - 1),
          HtmlCard(
            title: title,
            html: old.html,
            image: old.image,
            url: old.url,
            aspect: old.aspect,
            offset: old.offset,
          ),
          ...target.cards.sublist(idx),
        ];
      } else if (target.html.isNotEmpty) {
        target.htmlTitle = title;
      }
    }
    // 函数图像
    if (fields['plot'] != null) {
      final raw = fields['plot'] is String
          ? fields['plot'] as String
          : jsonEncode(fields['plot']);
      final spec = PlotSpec.tryParse(raw);
      if (spec != null) target.plot = spec.toStorageString();
    }
    // 批改报告：整体替换，或按题号合并修改
    if (fields['report'] is Map) {
      final patch = ReportToolArgs.parse(jsonEncode(fields['report']));
      final old = target.reportTool;
      if (old != null && !old.isExam && !patch.isExam && patch.count == 1) {
        final p = patch.resolvedItems.first;
        final items = [
          for (final e in old.resolvedItems)
            if ((e.no == p.no && p.no.isNotEmpty) ||
                p.no.isEmpty && identical(e, old.resolvedItems.first))
              p
            else
              e,
        ];
        target.reportTool = ReportToolArgs(items: items, note: old.note);
      } else {
        target.reportTool = patch;
      }
    }
  }

  /// 用户点击 ask_user 提问卡片的选项：记录回答并作为下一条用户消息发送
  /// 同时支持答疑页（ask.messages）与 AI 讲题页（single.chat）。
  void answerAsk(ChatMsg m, String answer) {
    final a = answer.trim();
    if (a.isEmpty || m.askAnswer.isNotEmpty) return;
    if (ask.messages.contains(m)) {
      if (ask.asking) {
        _toast('AI回复中', 'warning');
        return;
      }
      m.askAnswer = a;
      sendAsk(a);
      return;
    }
    if (single.chat.contains(m)) {
      if (single.thinking) {
        _toast('AI回复中', 'warning');
        return;
      }
      m.askAnswer = a;
      askTutor(a);
    }
  }

  String askTranscript() {
    return ask.messages
        .where(
          (m) =>
              !m.pending &&
              !m.typing &&
              !m.error &&
              (m.text.isNotEmpty ||
                  m.html.isNotEmpty ||
                  m.cards.isNotEmpty ||
                  m.askQuestion.trim().isNotEmpty),
        )
        .map((m) => (m.role == 'ai' ? '拾学 AI：' : '我：') + msgPlainText(m))
        .join('\n\n');
  }

  void setIntroFeedback(String v) {
    introFeedback = introFeedback == v ? '' : v;
    if (introFeedback.isNotEmpty) {
      _toast(v == 'up' ? '感谢反馈' : '已记录', 'success');
    } else {
      _toast('已取消');
    }
  }

  void setMsgFeedback(ChatMsg m, String v) {
    m.feedback = m.feedback == v ? '' : v;
    if (m.feedback.isNotEmpty) {
      _toast(v == 'up' ? '感谢反馈' : '已记录', 'success');
    } else {
      _toast('已取消');
    }
    if (tab == 'correct') {
      syncCurrentHistory();
    } else if (tab == 'ask') {
      _saveAll();
    }
    _changed();
  }

  /* ---------------- 每日一题 ---------------- */
  Future<void> nextDaily() async {
    if (daily.loading) return;
    // 把当前三题加入排除集，保证「换一批」真的换题
    for (final q in dailyList) {
      final k = q.stem.substring(0, q.stem.length.clamp(0, 12));
      if (!daily.shownStems.contains(k)) daily.shownStems.add(k);
    }
    if (daily.shownStems.length > 12) {
      daily.shownStems.removeRange(0, daily.shownStems.length - 12);
    }
    if (settings.llmReady) {
      daily.loading = true;
      _changed();
      try {
        daily.ai = await Llm.daily(settings, memory.weak, dailyPool());
        _toast('已生成新题', 'success');
      } catch (e) {
        daily.ai = null;
        _toast('已用本地题库', 'warning');
      }
      daily.loading = false;
      await _saveAll();
      _changed();
      return;
    }
    _toast('已用本地题库', 'warning');
    daily.ai = null;
    await _saveAll();
    _changed();
  }

  /* ---------------- 设置类页面（独立路由页） ---------------- */
  void openSheet(String name) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (name == 'settings') {
      llmTest = LlmTestState();
      // 编辑设置时只改草稿，保存时才整体提交，返回不生效
      settingsDraft = Settings.fromJson(settings.toJson());
    }
    if (name == 'profile') {
      profileDraft = Profile(name: profile.name, avatar: profile.avatar);
    }
    if (name == 'data') _refreshStats();
    if (name == 'device') _refreshDevice();
    _armTimer?.cancel();
    clearArmed = false;
    drawerOpen = false;
    if (sheet.isNotEmpty && sheet != name) sheetBack.add(sheet);
    sheet = name;
    _changed();
  }

  void closeSheet() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (sheet == 'scan') scanRaw = '';
    _armTimer?.cancel();
    clearArmed = false;
    if (sheetBack.isNotEmpty) {
      sheet = sheetBack.removeLast();
    } else {
      sheet = '';
    }
    _changed();
  }

  void openSettings() => openSheet('settings');
  void openAppearance() => openSheet('appearance');

  /// 提交一条帮助与反馈记录（本地保存，方便用户回看）
  void submitFeedback(String text) {
    final t = text.trim();
    if (t.isEmpty) {
      _toast('请先填写反馈内容', 'warning');
      return;
    }
    final now = DateTime.now();
    final time =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}';
    feedbacks.insert(0, {'text': t, 'time': time});
    if (feedbacks.length > _kFeedbackMax) {
      feedbacks = feedbacks.take(_kFeedbackMax).toList();
    }
    _toast('反馈已提交，感谢你的反馈', 'success');
    _changed();
    _saveAll();
  }

  void clearFeedbacks() {
    if (feedbacks.isEmpty) return;
    feedbacks.clear();
    _toast('已清空反馈记录', 'success');
    _changed();
    _saveAll();
  }

  /* ---------------- 扫码 ---------------- */
  void openScan() {
    scanRaw = '';
    openSheet('scan');
  }

  void onScanDetect(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return;
    if (scanRaw == t) return;
    scanRaw = t;
    // 写入历史：去重后置顶，超出上限截断
    scanHistoryItems.remove(t);
    scanHistoryItems.insert(0, t);
    if (scanHistoryItems.length > _kScanHistoryMax) {
      scanHistoryItems.removeRange(_kScanHistoryMax, scanHistoryItems.length);
    }
    _saveAll();
    _changed();
  }

  void clearScan() {
    if (scanRaw.isEmpty) return;
    scanRaw = '';
    _changed();
  }

  /// 从历史记录点选一条，重新作为当前扫码结果显示
  void pickScanHistory(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return;
    scanRaw = t;
    _changed();
  }

  /// 移除一条历史（长按删除）
  void removeScanHistory(String raw) {
    if (scanHistoryItems.remove(raw)) {
      _saveAll();
      _changed();
    }
  }

  void clearScanHistory() {
    if (scanHistoryItems.isEmpty) return;
    scanHistoryItems = <String>[];
    _saveAll();
    _changed();
  }

  void scanCopy() {
    if (scanRaw.isEmpty) return;
    copyText(scanRaw, '已复制');
  }

  Future<void> scanOpenLink() async {
    final raw = scanRaw;
    if (raw.isEmpty) return;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https')) {
      _toast('不是网页链接');
      return;
    }
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) throw 'launch failed';
    } catch (_) {
      copyText(raw, '已复制');
    }
  }

  void scanToAsk() {
    final raw = scanRaw;
    if (raw.isEmpty) return;
    scanRaw = '';
    if (sheet.isNotEmpty) closeSheet();
    drawerOpen = false;
    ask.input = raw;
    switchTab('ask');
    _toast('已带入输入框', 'success');
  }

  /// 明文 HTTP 且不是本机 / 局域网地址：API Key 会以明文传输，需要提示风险
  static bool isInsecureUrl(String url) {
    // 明文 HTTP 仅允许本机回环地址（模拟器 / 本地模型）；局域网与公网地址都会被系统拦截
    final u = url.trim().toLowerCase();
    if (!u.startsWith('http://')) return false;
    final host = Uri.tryParse(u)?.host ?? '';
    if (host.isEmpty) return false;
    const localHosts = {'localhost', '127.0.0.1', '::1', '0.0.0.0', '10.0.2.2'};
    return !localHosts.contains(host);
  }

  void saveSettings() {
    final s = settingsDraft;
    if (s.llmBaseUrl.trim().isEmpty) {
      _toast('请填写地址', 'warning');
      return;
    }
    if (s.llmKey.trim().isEmpty) {
      _toast('请填写Key', 'warning');
      return;
    }
    if (s.llmModel.trim().isEmpty) {
      _toast('请填模型名', 'warning');
      return;
    }
    final insecure = isInsecureUrl(s.llmBaseUrl);
    settings = Settings.fromJson(s.toJson());
    _saveAll();
    _refreshStats();
    closeSheet();
    if (insecure) {
      _toast('已保存，但明文 HTTP 仅允许本机回环地址，其余地址会被系统拦截', 'warning');
    } else {
      _toast('已保存', 'success');
    }
  }

  /// 保存 Token 单价（从「Token 单价」设置页调用）
  void saveTokenPrices() {
    _saveAll();
    closeSheet();
    _toast('已保存单价', 'success');
  }

  /// 调整批改记录保留上限：立即裁剪超出部分并明确提示
  void setHistoryLimit(int v) {
    if (!kHistoryLimitOptions.contains(v) || v == settings.historyLimit) return;
    settings.historyLimit = v;
    var trimmed = false;
    while (history.length > v) {
      history.removeLast();
      trimmed = true;
    }
    _saveAll();
    _changed();
    _toast(trimmed ? '已设为 $v 条，并清理超出记录' : '已设为 $v 条', 'success');
  }

  /// 调整答疑会话保留上限：立即裁剪超出部分并明确提示
  void setSessionLimit(int v) {
    if (!kSessionLimitOptions.contains(v) || v == settings.sessionLimit) return;
    settings.sessionLimit = v;
    final trimmed = _trimAskSessions(v);
    _saveAll();
    _changed();
    _toast(trimmed ? '已设为 $v 个，并清理超出会话' : '已设为 $v 个', 'success');
  }

  /// 调整演示收藏保留上限：立即裁剪超出部分并明确提示
  void setFavLimit(int v) {
    if (!kFavLimitOptions.contains(v) || v == settings.favLimit) return;
    settings.favLimit = v;
    var trimmed = false;
    if (htmlFavs.length > v) {
      htmlFavs = htmlFavs.take(v).toList();
      trimmed = true;
    }
    _saveAll();
    _changed();
    _toast(trimmed ? '已设为 $v 个，并清理超出收藏' : '已设为 $v 个', 'success');
  }

  void setTheme(String theme) {
    final next = (theme == 'light' || theme == 'system') ? theme : 'dark';
    if (settings.theme == next) return;
    settings.theme = next;
    C.setDark(isDark);
    _saveAll();
    _changed();
    _toast(
      next == 'light'
          ? '已换浅色'
          : next == 'system'
          ? '已跟随系统'
          : '已换深色',
      'success',
    );
  }

  /// 是否使用随应用打包的 HarmonyOS Sans SC 字体；立即生效并持久化。
  void setUseBuiltinFont(bool on) {
    if (settings.useBuiltinFont == on) return;
    settings.useBuiltinFont = on;
    setAppFontFamily(fontFamilyFor(useBuiltin: on));
    _saveAll();
    _changed();
    _toast(on ? '已使用内置字体' : '已使用系统字体', 'success');
  }

  /// 界面字号倍率：只接受约定档位，立即生效并持久化。
  void setFontScale(double scale) {
    final next = normalizeFontScale(scale);
    if (settings.fontScale == next) return;
    settings.fontScale = next;
    _saveAll();
    _changed();
    _toast('字号已调为${fontScaleLabel(next)}', 'success');
  }

  /* ---------------- 内置输入法 ---------------- */
  void setImeEnabled(bool on) {
    if (settings.imeEnabled == on) return;
    settings.imeEnabled = on;
    ime.setEnabled(on);
    // 关闭内置输入法后释放词库 Isolate，避免十几 MB 解码词库常驻内存
    if (!on) ImeEngine.instance.release();
    _saveAll();
    _changed();
    _toast(on ? '输入法已开' : '输入法已关', 'success');
  }

  void setImeLayout(String layout) {
    final next = layout == 't9' ? 't9' : 'qwerty';
    if (settings.imeLayout == next) return;
    settings.imeLayout = next;
    ime.setLayout(next);
    _saveAll();
    _changed();
  }

  /* ---------------- 开发者选项 ---------------- */
  void _onLlmLog(LlmLog log) {
    // 无论是否开发者模式，都从响应里提取 usage 的 token 计数（用于消息底部消耗展示）
    if (log.promptTokens == 0 &&
        log.completionTokens == 0 &&
        log.reasoningTokens == 0) {
      final u = Llm.extractUsageFromRaw(log.response);
      if (u[0] + u[1] + u[2] > 0) {
        log
          ..promptTokens = u[0]
          ..completionTokens = u[1]
          ..reasoningTokens = u[2]
          ..cacheHitTokens = u.length > 3 ? u[3] : 0;
      }
    }
    if (!devMode) return;
    devLogs.insert(0, log);
    if (devLogs.length > 80) devLogs.length = 80;
    if (sheet.startsWith('dev')) _changed();
  }

  LlmLog? devLog(String id) {
    for (final l in devLogs) {
      if (l.id == id) return l;
    }
    return null;
  }

  String? recentLogId(DateTime since) {
    final t = since.subtract(const Duration(seconds: 2));
    for (final l in devLogs) {
      final at = DateTime.tryParse(l.at);
      if (at != null && at.isAfter(t)) return l.id;
    }
    return null;
  }

  /// 返回 true 表示已点满 7 次，调用方应弹出开发者选项选择框，
  /// 由用户确认「开启」后才真正开启。
  bool tapVersion() {
    if (devMode) {
      _toast('开发者已开启', 'default');
      return false;
    }
    _versionTaps++;
    if (_versionTaps >= 7) {
      _versionTaps = 0;
      return true;
    } else if (_versionTaps >= 4) {
      _toast('还需点击${7 - _versionTaps}次', 'default');
    }
    return false;
  }

  /* ---------------- 每日页：错题本开关 ---------------- */
  void openMistakes() {
    dailySub = 'mistakes';
    _changed();
  }

  void closeMistakes() {
    dailySub = 'rec';
    _changed();
  }

  /* ---------------- 错题本 ---------------- */
  String mistakeKey(ReportItem item) =>
      '${item.stem.trim().replaceAll(RegExp(r'\s+'), ' ')}|${item.score}-${item.fullScore}';

  bool inMistakes(ReportItem item) {
    final k = mistakeKey(item);
    return mistakes.any((e) => mistakeKeyFromEntry(e) == k);
  }

  String mistakeKeyFromEntry(MistakeEntry e) {
    final stem = e.report['stem'];
    final s = stem is String && stem.trim().isNotEmpty ? stem : e.question;
    return '${s.trim().replaceAll(RegExp(r'\s+'), ' ')}|${e.score}-${e.fullScore}';
  }

  /// 把报告中的一道题存入错题本（重复题目不重复添加）
  bool saveMistake(ReportItem item, {String? fromId}) {
    if (inMistakes(item)) {
      _toast('已在错题本中', 'warning');
      return false;
    }
    final now = _nowIso();
    final reportMap = item.toJson();
    // 题目兜底：没有题干时用来源表单的题目，再不行用知识点/错因
    var q = item.stem.trim();
    if (q.isEmpty && fromId != null && fromId.isNotEmpty) {
      final idx = history.indexWhere((h) => h.id == fromId);
      if (idx >= 0) q = '${history[idx].form['question'] ?? ''}'.trim();
    }
    if (q.isEmpty && single.form.question.trim().isNotEmpty) {
      q = single.form.question.trim();
    }
    if (q.isEmpty)
      q = shortStem(item.comment.isNotEmpty ? item.comment : '（无题干）', 80);
    mistakes.insert(
      0,
      MistakeEntry(
        id: 'mk-${DateTime.now().microsecondsSinceEpoch}-${mistakes.length}',
        savedAt: now,
        no: item.no.trim(),
        question: q,
        knowledge: item.knowledge.join('、'),
        weakPoint: item.weakPoints.isNotEmpty ? item.weakPoints.first : '',
        score: item.score,
        fullScore: item.fullScore,
        comment: item.comment,
        errors: item.errors,
        tips: item.tips,
        report: reportMap,
      ),
    );
    if (mistakes.length > 120) mistakes.removeLast();
    _saveAll();
    _changed();
    _toast('已存入错题本', 'success');
    return true;
  }

  void saveMistakesBatch(List<ReportItem> items, {String? fromId}) {
    var n = 0;
    for (final it in items) {
      if (saveMistake(it, fromId: fromId)) n++;
      if (mistakes.length >= 120) break;
    }
    if (n > 0) _toast('已存入错题本 $n 题', 'success');
  }

  void removeMistake(MistakeEntry e) {
    mistakes.removeWhere((x) => x.id == e.id);
    _saveAll();
    _changed();
    _toast('已移出错题本');
  }

  /// 错题重做：把错题题干带入单题批改表单
  void redoMistake(MistakeEntry e) {
    _toast('请写下你的新作答后批改', 'default');
    practiceMistake(e);
  }

  /// 错题重做：带上答案区（学生作答）空着，先讲题
  void practiceMistake(MistakeEntry e) {
    _fillSingleWithStem(
      e.question.trim().isEmpty ? '请重做这道错题' : e.question,
      '已带入错题，请写下新作答',
      originId: e.id,
      originKind: 'mistake',
    );
  }

  /// 举一反三：进入答疑，让 AI 根据错题现场出一道同类变式题
  Future<void> analogizeMistake(MistakeEntry e) async {
    closeSheet();
    if (tab != 'ask') {
      switchTab('ask');
    }
    newAskSession();
    final kp = e.primaryKp;
    final errs = e.errors.isEmpty
        ? ''
        : '\n我的错因：${e.errors.map((x) => '${x.title}：${x.detail}').join('；')}';
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await sendAsk(
      '请根据下面这道错题，出 1 道同类变式题考考我（只给题目，不给答案）：\n\n【错题】${e.question}$errs\n【知识点】$kp',
    );
  }

  /// 标记一次错题重练结果：对则累计「练对次数」
  void markMistakeReview(MistakeEntry e, {required bool correct}) {
    final idx = mistakes.indexWhere((x) => x.id == e.id);
    if (idx < 0) return;
    final m = mistakes[idx];
    m.reviewCount += 1;
    if (correct) m.correctCount += 1;
    m.lastReviewAt = _nowIso();
    _saveAll();
    _changed();
    _toast(correct ? '已记录：这次做对了' : '已记录：再练一次', 'success');
  }

  /* ---------------- 工具调用 / 报告 / 消息调试 ---------------- */

  /// 消息调试：关联请求的完整原始数据
  String devLogRaw(LlmLog l) => l.response.isEmpty ? l.error : l.response;

  /// 本次消息的费用明细（自定义单价优先，否则按 DeepSeek 官方价与当前时段）
  PriceBreakdown priceBreakdown(ChatMsg m) => estimateRequestBreakdown(
        settings,
        model: settings.llmModel,
        prompt: m.tokPrompt,
        completion: m.tokCompletion,
        reasoning: m.tokReasoning,
        cacheHit: m.tokCacheHit,
      );

  /// 本次消息的预估费用（自定义单价优先，否则按 DeepSeek 官方价与当前时段）
  PriceEstimate priceEstimate(ChatMsg m) => priceBreakdown(m).estimate;

  /// 打开某条消息的消耗明细页
  void openMsgCost(ChatMsg m) {
    costMsg = m;
    openSheet('msgCost');
  }

  /// 消息 token 估算费用文本（消息调试用）
  String estimateCostText(ChatMsg m) {
    final e = priceEstimate(m);
    return e.available ? formatPrice(e.yuan) : '未设单价';
  }

  /// AI 调用 DeveloperMode 工具时自增，由壳层监听后弹出「开发者选项」开关确认框。
  /// 只负责弹框请求，绝不在此处直接改变 devMode。
  int devModePromptSeq = 0;

  void requestDevModePrompt() {
    devModePromptSeq++;
    _changed();
  }

  void toggleDevMode({bool? value}) {
    final next = value ?? !devMode;
    if (devMode == next) return;
    settings.devMode = next;
    if (!next) {
      settings.devFps = false;
      settings.demoMode = false;
      devLogs.clear();
      devSelectedLogId = '';
      devSelectedMsg = null;
    }
    _versionTaps = 0;
    _saveAll();
    _changed();
    _toast(next ? '开发者已开启' : '开发者已关闭', next ? 'success' : 'default');
  }

  void toggleDevFps() => setDevFps(!settings.devFps);

  /// 显式设置性能浮窗紧凑模式（开发者选项中切换，立即生效并持久化）
  void setDevPerfCompact(bool on) {
    if (settings.devPerfCompact == on) return;
    settings.devPerfCompact = on;
    _saveAll();
    _changed();
  }

  /// 显式设置性能浮层开关（供选择面板调用）
  void setDevFps(bool on) {
    if (settings.devFps == on) return;
    settings.devFps = on;
    _saveAll();
    _changed();
    _toast(on ? '浮层已开启' : '浮层已关闭', 'success');
  }

  /// 显式设置演示模式开关（供开发者选项调用）
  void setDemoMode(bool on) {
    if (settings.demoMode == on) return;
    settings.demoMode = on;
    _saveAll();
    _changed();
    _toast(on ? '演示已开启' : '演示已关闭', on ? 'success' : 'default');
  }

  /// 显式设置电脑模式开关（开发者选项中切换，立即生效并持久化）。
  /// 开启后：隐藏拍摄、提供「手机联动」扫码入口，侧边栏出现「手机联动」。
  void setPcMode(bool on) {
    if (settings.pcMode == on) return;
    settings.pcMode = on;
    _saveAll();
    _changed();
    _toast(on ? '电脑模式已开启' : '电脑模式已关闭', on ? 'success' : 'default');
  }

  void openDevLog(String id) {
    devSelectedLogId = id;
    openSheet('devLog');
  }

  void openDevMessage(ChatMsg m) {
    devSelectedMsg = m;
    openSheet('devMsg');
  }

  void clearDevLogs() {
    if (devLogs.isEmpty) {
      _toast('暂无日志');
      return;
    }
    devLogs.clear();
    devSelectedLogId = '';
    _changed();
    _toast('日志已清空', 'success');
  }

  void copyDevLog([String? id]) {
    final log =
        devLog(id ?? devSelectedLogId) ??
        (devLogs.isEmpty ? null : devLogs.first);
    if (log == null) {
      _toast('暂无日志');
      return;
    }
    copyText(log.fullText, '已复制');
  }

  void copyAllDevLogs() {
    if (devLogs.isEmpty) {
      _toast('暂无日志');
      return;
    }
    copyText(
      devLogs.reversed.map((l) => l.fullText).join('\n\n=====\n\n'),
      '已复制',
    );
  }

  /// 从相册选择头像图片（压缩到最长边 512 的 JPEG data URL），只写入草稿
  Future<void> pickProfileAvatar() async {
    if (profileAvatarBusy) return;
    profileAvatarBusy = true;
    _changed();
    try {
      final raw = await AppStore.pickImage('gallery');
      if (raw == null) return;
      profileDraft.avatar = await _compressAvatar(raw);
    } catch (_) {
      _toast('头像读取失败，请重试', 'error');
    } finally {
      profileAvatarBusy = false;
      _changed();
    }
  }

  void clearProfileAvatar() {
    profileDraft.avatar = '';
    _changed();
  }

  void saveProfile() {
    final name = profileDraft.name.trim();
    if (name.isEmpty) {
      _toast('请填用户名', 'warning');
      return;
    }
    profile = Profile(
      name: name.length > 16 ? name.substring(0, 16) : name,
      avatar: profileDraft.avatar.trim(),
    );
    _saveAll();
    closeSheet();
    _toast('已保存', 'success');
  }

  /// 头像压缩：最长边 512、PNG，避免把大图 base64 存进本地数据
  Future<String> _compressAvatar(String dataUrl) async {
    if (dataUrl.length <= 80 * 1024) return dataUrl;
    try {
      final comma = dataUrl.indexOf(',');
      final raw = comma >= 0 ? dataUrl.substring(comma + 1) : dataUrl;
      final bytes = base64Decode(raw);
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final img = frame.image;
      const maxSide = 512.0;
      final longest = math.max(img.width, img.height).toDouble();
      final scale = longest > maxSide ? maxSide / longest : 1.0;
      final w = math.max(1, (img.width * scale).round());
      final h = math.max(1, (img.height * scale).round());
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      final out = await picture.toImage(w, h);
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      picture.dispose();
      out.dispose();
      if (data == null) return dataUrl;
      return 'data:image/png;base64,${base64Encode(data.buffer.asUint8List())}';
    } catch (_) {
      return dataUrl;
    }
  }

  Future<void> testLlm() async {
    if (llmTest.loading) return;
    final s = settingsDraft;
    final base = s.llmBaseUrl.trim();
    final key = s.llmKey.trim();
    if (base.isEmpty) {
      _toast('请填写地址', 'warning');
      return;
    }
    if (key.isEmpty) {
      _toast('请填写Key', 'warning');
      return;
    }
    llmTest = LlmTestState()
      ..loading = true
      ..message = '正在测试连接…';
    _changed();
    var models = <String>[];
    try {
      models = await Llm.fetchModels(s);
    } catch (e) { logIgnored(e); }
    if (s.llmModel.trim().isEmpty && models.isNotEmpty)
      s.llmModel = models.first;
    final top = models.take(12).toList();
    if (s.llmModel.trim().isEmpty) {
      llmTest = LlmTestState()
        ..loading = false
        ..ok = false
        ..message = '连接到了服务，但还没有填写模型名；请从列表中选择或手动填写。'
        ..models = top;
      _changed();
      return;
    }
    final model = s.llmModel.trim();
    final reasoning = Llm.isReasoningModel(model);
    final sw = Stopwatch()..start();
    try {
      // 不设输出上限：推理模型的思考过程会消耗大量 token，限制长度会把它拦腰截断；
      // 推理模型适当延长超时即可
      final reply = await Llm.chat(
        s,
        [
          {'role': 'user', 'content': '请只回复两个字：正常'},
        ],
        temperature: 0,
        timeout: reasoning ? 60 : 40,
        stream: false,
      );
      sw.stop();
      final trimmed = reply.trim();
      if (trimmed.isEmpty && reasoning) {
        llmTest = LlmTestState()
          ..loading = false
          ..ok = true
          ..message =
              '连接成功（${sw.elapsedMilliseconds} ms）· 识别到推理模型 $model：思考过程可能占用了测试 token（未返回正文）；日常使用建议改选普通对话模型（如 deepseek-flash / qwen-plus）${models.isNotEmpty ? ' · 拉取到 ${models.length} 个模型' : ''}'
          ..models = top;
      } else {
        final short = trimmed.isEmpty
            ? '（空）'
            : (trimmed.length > 24 ? trimmed.substring(0, 24) : trimmed);
        llmTest = LlmTestState()
          ..loading = false
          ..ok = true
          ..message =
              '连接成功（${sw.elapsedMilliseconds} ms）· 模型回复：$short${models.isNotEmpty ? ' · 拉取到 ${models.length} 个模型' : ''}'
          ..models = top;
      }
    } catch (e) {
      sw.stop();
      llmTest = LlmTestState()
        ..loading = false
        ..ok = false
        ..message = '连接失败：${errText(e)}'
        ..models = top;
    }
    _changed();
  }

  void pickModel(String id) {
    settingsDraft.llmModel = id;
    _toast('已选模型', 'success');
    _changed();
  }

  /* ---------------- 数据备份 ---------------- */
  Future<void> exportData({bool includeImages = false}) async {
    final s = Map<String, dynamic>.from(settings.toJson())
      ..remove('llmKey');
    // 深拷贝一份再裁剪：HistoryEntry.toJson 里的 form / report 是引用，
    // 直接置空图片会把内存中的历史记录也一起清掉
    final hist =
        (jsonDecode(jsonEncode(history.map((e) => e.toJson()).toList()))
                as List)
            .cast<Map<String, dynamic>>();
    final askPayload = _askPayload(stripImages: !includeImages);
    if (!includeImages) {
      // 不含图片：剥离批改记录里的 base64 图片，体积可从数 MB 降到几十 KB
      for (final h in hist) {
        final form = h['form'];
        if (form is Map) {
          form['qImg'] = '';
          form['aImg'] = '';
          form['pageImages'] = <String>[];
        }
        final chat = h['chat'];
        if (chat is List) {
          for (final m in chat) {
            if (m is Map) m['image'] = '';
          }
        }
      }
    }
    final payload = {
      'app': 'shixue-ai',
      'version': kAppVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'profile': profile.toJson(),
      'htmlFavs': htmlFavs.map((f) => f.toJson()).toList(),
      'agentMemory': agentMemoryNotes.map((e) => e.toJson()).toList(),
      'personalDescription': personalDescription,
      'memory': memory.toJson(),
      'history': hist,
      'ask': askPayload,
      'daily': {
        'offset': daily.offset,
        'ai':
            daily.ai?.map((q) => q.toJson()).toList() ??
            <Map<String, dynamic>>[],
      },
      'settings': s,
    };
    final d = DateTime.now();
    String p(int n) => n.toString().padLeft(2, '0');
    final name = '拾学AI-备份-${d.year}${p(d.month)}${p(d.day)}.json';
    try {
      final content = const JsonEncoder.withIndent('  ').convert(payload);
      final r = await AppStore.exportFile(name, content);
      if (r == null) {
        _toast('已取消导出');
        return;
      }
      _toast('已导出', 'success');
    } catch (e) {
      _toast('导出失败', 'warning');
    }
  }

  Future<void> importData() async {
    final text = await AppStore.importFile();
    if (text == null) return;
    var importTrimmed = false;
    try {
      final data = jsonDecode(text);
      if (data is! Map) throw const FormatException('文件内容不是有效备份');
      if (data['app'] != null && data['app'] != 'shixue-ai') {
        throw const FormatException('不是拾学 AI 的备份文件');
      }
      if (data['profile'] is Map) {
        profile = Profile.fromJson(Map<String, dynamic>.from(data['profile']));
      }
      if (data['memory'] is Map) {
        memory = Memory.fromJson(Map<String, dynamic>.from(data['memory']));
      }
      if (data['history'] is List) {
        final rawHistory = data['history'] as List;
        history = rawHistory
            .whereType<Map>()
            .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e)))
            .where((h) => h.kind.isNotEmpty && h.report.isNotEmpty)
            .take(settings.historyLimit)
            .toList();
        if (rawHistory.length > settings.historyLimit) importTrimmed = true;
        currentId = '';
      }
      if (data['settings'] is Map) {
        final keepKey = settings.llmKey;
        settings = Settings.fromJson(
          Map<String, dynamic>.from(data['settings']),
        );
        if (settings.llmKey.isEmpty) settings.llmKey = keepKey;
        settings.accent = 'green';
        if (settings.theme != 'light' &&
            settings.theme != 'dark' &&
            settings.theme != 'system')
          settings.theme = 'system';
        C.setDark(isDark);
        ime.setEnabled(settings.imeEnabled);
        ime.setLayout(settings.imeLayout);
      }
      _restoreAskData(data['ask']);
      final dailyData = data['daily'];
      if (dailyData is Map) {
        final ai = dailyData['ai'];
        if (ai is List) {
          final list = <DailyQuestion>[];
          for (final e in ai) {
            if (e is Map) {
              final q = DailyQuestion.fromJson(Map<String, dynamic>.from(e));
              if (q.stem.trim().isNotEmpty) list.add(q);
            }
          }
          daily.ai = list.isEmpty ? null : list;
        }
        final off = dailyData['offset'];
        if (off is num) daily.offset = off.toInt();
      }
      final favData = data['htmlFavs'];
      if (favData is List) {
        htmlFavs = favData
            .whereType<Map>()
            .map((e) => HtmlFavorite.fromJson(Map<String, dynamic>.from(e)))
            .where((f) => f.id.isNotEmpty && f.html.trim().isNotEmpty)
            .take(settings.favLimit)
            .toList();
      }
      personalDescription = (data['personalDescription'] ?? '')
          .toString()
          .trim();
      final memData = data['agentMemory'];
      if (memData is List) {
        agentMemoryNotes = memData
            .whereType<Map>()
            .map((e) => AgentMemoryItem.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.id.isNotEmpty && e.content.isNotEmpty)
            .take(100)
            .toList();
      }
      await _saveAll();
      _refreshStats();
      await _refreshDevice();
      _toast(importTrimmed ? '已导入（超出保留上限的记录已按上限保留）' : '已导入', 'warning');
    } catch (e) {
      _toast('导入失败', 'warning');
    }
    _changed();
  }

  Future<void> clearAllData() async {
    if (!clearArmed) {
      clearArmed = true;
      _armTimer?.cancel();
      _armTimer = Timer(const Duration(seconds: 5), () {
        clearArmed = false;
        _changed();
      });
      _changed();
      return;
    }
    _armTimer?.cancel();
    clearArmed = false;
    _clearTyping();
    _singleCancel?.cancel();
    _singleCancel = null;
    _examCancel?.cancel();
    _examCancel = null;
    _tutorCancel?.cancel();
    _tutorCancel = null;
    _cancelAllAskRunning();
    resetSingle();
    exam.form = ExamForm();
    exam.report = null;
    exam.loading = false;
    _stopPulse();
    _initAskSessions();
    history = [];
    mistakes = [];
    htmlFavs = [];
    agentMemoryNotes = [];
    personalDescription = '';
    currentId = '';
    profile = Profile();
    memory = Memory();
    settings = Settings();
    C.setDark(isDark);
    ime.setEnabled(false);
    ime.setLayout('qwerty');
    settingsDraft = Settings();
    daily.ai = null;
    daily.offset = 0;
    dailySub = 'rec';
    introFeedback = '';
    await AppStore.clearData();
    statsBytes = 0;
    statsKb = '0.0';
    await _refreshDevice();
    closeSheet();
    sheet = '';
    sheetBack.clear();
    tab = kRootTab;
    correctMode = 'single';
    correctView = 'idle';
    _resetNav();
    _toast('已清空', 'success');
  }
}
