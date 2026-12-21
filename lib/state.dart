import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import 'engine.dart';
import 'ime/ime_controller.dart';
import 'llm.dart';
import 'models.dart';
import 'native.dart';
import 'speech.dart';
import 'store.dart';
import 'theme.dart';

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
}

class AskState {
  List<ChatMsg> messages = [ChatMsg(role: 'ai', text: kWarmWelcome)];
  String input = '';
  String pendingImage = '';
  bool asking = false;
  /// 最近一次 AI 反馈「上传图片无法识别」的说明，用于顶部提示条；发送新消息时清空。
  String inputError = '';
  /// 抽屉点击对话记录后要定位到的消息下标（-1 表示跟随最新）
  int focusIndex = -1;
}

/// 抽屉里的对话记录：一条用户提问 + 紧随其后的 AI 回复摘要
class AskRecord {
  final int index;
  final String question;
  final String answer;
  final bool hasImage;
  AskRecord(this.index, this.question, this.answer, this.hasImage);
}

class ExamState {
  bool loading = false;
  ExamForm form = ExamForm();
  ExamReport? report;
  /// AI 反馈「上传内容无法识别」时的说明。
  String inputError = '';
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
  }

  /* ---------------- 全局 UI 状态 ---------------- */
  /// 启动默认进入第一个 Tab「答疑」；返回键的根 Tab 同样是它
  static const String kRootTab = 'ask';
  String tab = kRootTab;
  bool drawerOpen = false;
  String sheet = '';
  final List<String> sheetBack = <String>[]; // 设置类页面的返回栈（如 对话选项 → 模型接入）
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

  Profile profile = Profile();
  Profile profileDraft = Profile();
  Memory memory = Memory();
  List<HistoryEntry> history = [];
  String currentId = '';
  int statsBytes = 0;
  String statsKb = '0.0';

  final VoiceState voice = VoiceState();
  final SingleState single = SingleState();
  final AskState ask = AskState();
  final ExamState exam = ExamState();
  final DailyState daily = DailyState();
  Settings settings = Settings();

  /// 内置输入法控制器（与设置里的 imeEnabled / imeLayout 保持同步）
  late final ImeController ime = ImeController();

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

  DeviceInfo get deviceInfo => _device;
  /// 主题固定为青绿色，历史保存的其它强调色也一律按青绿处理
  Accent get accent => Accent.byKey('green');
  /// 跟随系统时读取平台亮度；其余模式沿用原有语义（只有 light 为浅色）。
  bool get isDark {
    if (settings.theme == 'system') {
      return WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
    }
    return settings.theme != 'light';
  }
  bool get devMode => settings.devMode;
  bool get devFps => settings.devFps;

  /// 当前模式是否已完成配置（未完成时展示「未配置 API」并给引导）
  bool get needsSetup => !settings.ready;

  /// 仅大模型 API 可用的能力在 Dify 模式下返回 'llmOnly'。
  /// 'setup' 表示该能力尚未配置；'ok' 为完全可用。
  String capability(String feature) {
    if (feature == 'single') {
      if (settings.mode == 'dify') {
        return settings.difyReady ? 'noImage' : 'setup';
      }
      return settings.llmReady ? 'ok' : 'setup';
    }
    if (settings.mode == 'dify') return 'llmOnly';
    return settings.llmReady ? 'ok' : 'setup';
  }

  String capabilityHint(String feature) {
    switch (capability(feature)) {
      case 'llmOnly':
        return '仅大模型 API 支持';
      case 'noImage':
        return 'Dify 不支持图片批改';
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
      'accent': '外观模式',
      'data': '数据备份',
      'device': '设备检测',
      'profile': '编辑资料',
      'more': '对话选项',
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
  final List<Timer> _typingTimers = [];
  String _voiceBase = '';
  Rect _voiceCancelRect = Rect.zero;
  Rect _voiceDoneRect = Rect.zero;
  LlmCancelToken? _singleCancel;
  LlmCancelToken? _examCancel;
  LlmCancelToken? _tutorCancel;
  LlmCancelToken? _askCancel;
  String _loadError = '';
  Future<void> _saveQueue = Future<void>.value();
  String _lastSaveError = '';

  /// 跟随系统时，平台明暗变化由框架经 WidgetsBindingObserver 通知我们。
  @override
  void didChangePlatformBrightness() {
    if (_disposed || settings.theme != 'system') return;
    C.setDark(isDark);
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _toastTimer?.cancel();
    _armTimer?.cancel();
    _gradTimer?.cancel();
    _draftTimer?.cancel();
    for (final t in _typingTimers) {
      t.cancel();
    }
    _singleCancel?.cancel();
    _examCancel?.cancel();
    _tutorCancel?.cancel();
    _askCancel?.cancel();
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
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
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
    } catch (_) {}
  }

  Future<void> init() async {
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
      _loadError = '本地数据读取失败，已使用默认配置启动';
    }
  }

  void progressFromJson(Map<String, dynamic> data, {bool initial = false}) {
    final st = data['settings'];
    if (st is Map) {
      settings = Settings.fromJson(Map<String, dynamic>.from(st));
      settings.accent = 'green';
      if (settings.theme != 'light' && settings.theme != 'dark' && settings.theme != 'system') settings.theme = 'dark';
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
          .take(20)
          .toList();
    }
    final pf = data['profile'];
    if (pf is Map) profile = Profile.fromJson(Map<String, dynamic>.from(pf));
    // 答疑记录（最近 24 条）
    final askData = data['ask'];
    if (askData is Map && askData['messages'] is List) {
      final msgs = (askData['messages'] as List)
          .whereType<Map>()
          .map((e) => ChatMsg.fromJson(Map<String, dynamic>.from(e)))
          .where((m) =>
              !m.pending &&
              !m.typing &&
              (m.text.isNotEmpty || m.image.isNotEmpty))
          .toList();
      if (msgs.isNotEmpty) {
        final keep = msgs.length > 24 ? msgs.sublist(msgs.length - 24) : msgs;
        if (!keep.any((m) => m.role == 'ai' && m.text == kWarmWelcome)) {
          keep.insert(0, ChatMsg(role: 'ai', text: kWarmWelcome));
        }
        ask.messages = keep;
      }
    }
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
        single.form = SingleForm.fromJson(Map<String, dynamic>.from(drafts['single'] as Map));
      }
      if (drafts['exam'] is Map) {
        exam.form = ExamForm.fromJson(Map<String, dynamic>.from(drafts['exam'] as Map));
      }
    }
    if (!initial) {
      _refreshStats();
      _refreshDevice();
    }
  }

  Map<String, dynamic> _snapshot() {
    final askAll = ask.messages
        .where((m) =>
            !m.pending &&
            !m.typing &&
            (m.text.isNotEmpty || m.image.isNotEmpty))
        .toList();
    final keepFrom = askAll.length > 24 ? askAll.length - 24 : 0;
    final askList = <Map<String, dynamic>>[];
    for (var i = keepFrom; i < askAll.length; i++) {
      final j = askAll[i].toJson();
      // 只保留最近 2 条带图消息的图片，避免历史图片撑爆本地存储
      if (j['image'] is String &&
          (j['image'] as String).isNotEmpty &&
          i < askAll.length - 2) {
        j['image'] = '';
      }
      askList.add(j);
    }
    return {
      'v': 1,
      'settings': settings.toJson(),
      'memory': memory.toJson(),
      'history': history.map((e) => e.toJson()).toList(),
      'profile': profile.toJson(),
      'ask': {'messages': askList},
      'daily': {
        'offset': daily.offset,
        'ai': daily.ai?.map((q) => q.toJson()).toList() ?? <Map<String, dynamic>>[],
      },
      'drafts': {
        'single': single.form.toJson(),
        'exam': exam.form.toJson(),
      },
    };
  }

  /// 所有写入串行排队，避免并发写互相覆盖；
  /// 写入失败会提示用户（不再静默丢数据），超限时优先剥离旧图片。
  Future<void> _saveAll() {
    if (!_storageReady) return Future<void>.value();
    final done = Completer<void>();
    _saveQueue = _saveQueue.then((_) async {
      try {
        final limit = kIsWeb ? 1200000 : 1800000;
        var snap = _snapshot();
        var txt = jsonEncode(snap);
        var stripped = false;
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
          final askList = ((snap['ask'] as Map)['messages'] as List);
          for (var i = 0; i < askList.length - 2; i++) {
            final m = askList[i];
            if (m is Map) m['image'] = '';
          }
          snap = _snapshot();
          txt = jsonEncode(snap);
        }
        if (stripped && !_lastSaveError.contains('图片已清理')) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!_disposed) _toast('存储空间紧张，旧记录中的图片已清理（文字报告保留）', 'warning');
          });
        }
        if (txt.length > limit) {
          history = history.take(5).toList();
          snap = _snapshot();
          txt = jsonEncode(snap);
        }
        await AppStore.writeData(txt);
        statsBytes = utf8.encode(txt).length;
        statsKb = (statsBytes / 1024).toStringAsFixed(1);
        _lastSaveError = '';
      } catch (e) {
        final msg = errText(e, max: 80);
        if (_lastSaveError != msg) {
          _lastSaveError = msg;
          _toast('保存失败：$msg', 'warning');
        }
      } finally {
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  void _refreshStats() {
    try {
      final askMsgs = ask.messages
          .where((m) =>
              !m.pending &&
              !m.typing &&
              (m.text.isNotEmpty || m.image.isNotEmpty))
          .map((m) => m.toJson())
          .toList();
      final askKeep =
          askMsgs.length > 24 ? askMsgs.sublist(askMsgs.length - 24) : askMsgs;
      final txt = jsonEncode({
        'settings': settings.toJson(),
        'memory': memory.toJson(),
        'history': history.map((e) => e.toJson()).toList(),
        'profile': profile.toJson(),
        'ask': {'messages': askKeep},
        'daily': {
          'offset': daily.offset,
          'ai': daily.ai?.map((q) => q.toJson()).toList() ?? [],
        },
      });
      statsBytes = utf8.encode(txt).length;
    } catch (_) {}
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
    final network =
        online ? ('在线${netType.isNotEmpty ? ' · $netType' : ''}') : '离线';
    final speech = info['speech'] == true;
    final caps = <DeviceCap>[
      DeviceCap('本地存储（记录 / 设置）', true, '可用'),
      DeviceCap('语音输入（语音识别）', speech, speech ? '支持' : '不支持'),
      DeviceCap('系统分享', true, '支持'),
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
          ));
    } else {
      final p = memory.points[i];
      p.mastery =
          (p.mastery - (ratio >= 0.85 ? 0.05 : 0.2)).clamp(0.0, 1.0);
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
  void _applyWeakPoints(List<String> explicit, List<String> knowledge,
      List<ReportError> errors, double ratio, {List<String>? extra}) {
    var ks = explicit.where((k) => k.trim().isNotEmpty).toList();
    if (ks.isEmpty) {
      final titles = errors.map((e) => e.title).toList();
      ks = knowledge.where((k) => titles.any((t) => t.contains(k) || k.contains(t))).toList();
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
      _toast('复制失败，请长按文字手动复制', 'warning');
    }
  }

  void copyIntro() => copyText(kIntroText);
  void copyMsg(ChatMsg m) => copyText(m.text);

  Future<void> shareText(String title, String text) async {
    if (text.isEmpty) return;
    final ok = await Native.share(text);
    if (ok) return;
    copyText(text, '当前设备不支持系统分享，内容已复制到剪贴板');
  }

  void shareIntro() => shareText('拾学 AI · 错题批改', kIntroText);
  void shareMsg(ChatMsg m) => shareText('拾学 AI · 回答', m.text);

  /* 语音转文字：点麦克风弹出全屏遮罩 → 遮罩内按住说话 → 松手按落点判定「取消 / 完成」。
     手势全部发生在遮罩内，与底层对话区的侧边栏滑动完全隔离。 */
  /// 点击麦克风：只打开遮罩（phase=ready），不启动收音。
  void openVoice(String target) {
    if (voice.active) return;
    // 弹出遮罩前先收起键盘并释放输入框焦点，避免输入法挡住界面
    FocusManager.instance.primaryFocus?.unfocus();
    if (!Speech.available) {
      _toast('语音识别仅支持 App 端，请在手机上使用', 'warning');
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
  void beginVoice(Offset pointer,
      {required Rect cancelRect, required Rect doneRect}) {
    if (!voice.active || voice.phase != 'ready' || voice.holding) return;
    final target = voice.target;
    _voiceBase =
        target == 'ask' ? ask.input : (target == 'tutor' ? single.input : '');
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
        _toast('已识别为题目，可继续补充作答', 'success');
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
    if (tab == 'ask' && key != 'ask') ask.focusIndex = -1;
    _tabNavStacks[tab] = List<NavSnap>.from(navStack);
    navStack = _tabNavStacks.remove(key) ?? <NavSnap>[];
    if (key == 'correct' && correctView == 'tutor') {
      final has =
          correctMode == 'single' ? single.report != null : exam.report != null;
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
    if (correctMode == 'single') {
      single.form = SingleForm(
        question: kSampleSingle.question,
        answer: kSampleSingle.answer,
        rubric: kSampleSingle.rubric,
        qImg: '',
        aImg: '',
      );
      _toast('示例已填入，点击「开始批改」', 'success');
    } else {
      exam.form =
          ExamForm(answers: kSampleExam.answers, rubric: kSampleExam.rubric);
      _toast('示例已填入，点击「开始批改」', 'success');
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
    final has =
        correctMode == 'single' ? single.report != null : exam.report != null;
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
    while (history.length > 20) {
      history.removeLast();
    }
    _saveAll();
    return entry.id;
  }

  void syncCurrentHistory() {
    if (currentId.isEmpty) return;
    final idx = history.indexWhere((h) => h.id == currentId);
    if (idx < 0) return;
    if (correctMode == 'single') {
      history[idx].chat =
          single.chat.map((m) => ChatMsg.fromJson(m.toJson())).toList();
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
                    '批改完成：本题得分 ${fmtScore(rep.score)} / ${fmtScore(rep.fullScore)} 分。如需追问，可点击下方问题，或直接输入你的疑问。',
              )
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
    _toast('已删除这条记录');
  }

  void _clearTyping() {
    for (final t in _typingTimers) {
      t.cancel();
    }
    _typingTimers.clear();
  }

  void _typeMessage(ChatMsg msg, String full, {VoidCallback? onDone}) {
    // 长答案直接整段显示，避免用户等待逐字动画
    if (full.length > 600) {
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
    final chars = full.runes.map((r) => String.fromCharCode(r)).toList();
    // 放慢打字节奏，配合末尾闪烁光标，让内容跟得上阅读（约 6~7 秒输出完长答案）
    final step = math.max(1, (chars.length / 240).ceil());
    var i = 0;
    late Timer timer;
    timer = Timer.periodic(const Duration(milliseconds: 28), (t) {
      i = math.min(chars.length, i + step);
      msg.text = chars.sublist(0, i).join();
      _changed();
      if (i >= chars.length) {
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

  /* ---------------- 图片上传 ---------------- */
  /// 添加图片后的即时提示：Dify 不支持图片；未配置 API 时提醒补充
  void _imageHint() {
    if (settings.mode == 'dify') {
      _toast('提示：Dify 工作流不支持图片；请切换到「大模型 API」后再提交', 'warning');
    } else if (!settings.ready) {
      _toast('尚未接入 AI 模型，当前仅能使用本地示例内容', 'warning');
    }
  }

  Future<void> pickSingleImage(bool isQuestion,
      {String source = 'gallery'}) async {
    try {
      final data = await AppStore.pickImage(source);
      if (data == null || data.isEmpty) return;
      if (isQuestion) {
        single.form.qImg = data;
      } else {
        single.form.aImg = data;
      }
      _imageHint();
      _saveAll();
      _toast(isQuestion ? '题目照片已添加' : '作答照片已添加', 'success');
    } catch (e) {
      _toast('图片读取失败，请更换图片后重试', 'warning');
    }
  }

  /// 整卷拍照：最多 9 张，超限提示。
  Future<void> pickExamImages({String source = 'gallery'}) async {
    try {
      final data = await AppStore.pickImage(source);
      if (data == null || data.isEmpty) return;
      if (exam.form.pageImages.length >= 9) {
        _toast('整卷最多上传 9 张照片', 'warning');
        return;
      }
      exam.form.pageImages.add(data);
      _imageHint();
      _toast('第 ${exam.form.pageImages.length} 页已添加', 'success');
      _changed();
    } catch (e) {
      _toast('图片读取失败，请更换图片后重试', 'warning');
    }
  }

  Future<void> pickAskImage({String source = 'gallery'}) async {
    try {
      final data = await AppStore.pickImage(source);
      if (data == null || data.isEmpty) return;
      ask.pendingImage = data;
      _imageHint();
      _changed();
    } catch (e) {
      _toast('图片读取失败，请更换图片后重试', 'warning');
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
    _toast('已取消本次批改');
    _changed();
  }

  Future<void> runSingle() async {
    if (single.loading) return;
    single.inputError = '';
    final formSnap = single.form.copy();
    if (formSnap.question.trim().isEmpty && formSnap.qImg.isEmpty) {
      _toast('请先填写或上传题目', 'warning');
      return;
    }
    if (formSnap.answer.trim().isEmpty && formSnap.aImg.isEmpty) {
      _toast('请先填写或上传你的作答', 'warning');
      return;
    }
    // 有图片时先校验 Dify 限制，避免请求后才失败；大模型模式默认由当前模型直接读图
    final hasImg = formSnap.qImg.isNotEmpty || formSnap.aImg.isNotEmpty;
    if (hasImg && settings.mode == 'dify') {
      _toast('Dify 工作流不支持图片，请切换到「大模型 API」，或移除照片后再批改', 'warning');
      openSettings();
      return;
    }
    final token = LlmCancelToken();
    _singleCancel = token;
    single.loading = true;
    _startPulse();
    _changed();
    SingleReport? report;
    var offline = false;
    var offlineMsg = '';
    if (settings.mode == 'dify') {
      if (!settings.difyReady) {
        offline = true;
        offlineMsg = '本地示例结果（未配置 Dify）：Dify 模式尚未填写 Base URL / Workflow App Key。';
      } else {
        try {
          report = await Llm.dify(settings, formSnap, cancel: token);
        } on InvalidInputException catch (e) {
          if (token.isCancelled) return;
          return _handleInvalidSingle(e.message, token);
        } catch (e) {
          if (token.isCancelled) return;
          offline = true;
          offlineMsg = '大模型调用失败：${errText(e)}。已回退为本地示例结果。';
        }
      }
    } else {
      if (!settings.llmReady) {
        offline = true;
        offlineMsg = '本地示例结果（未配置 API）：请到「模型接入」填写 Base URL / API Key / 模型。';
      } else {
        try {
          report = await Llm.single(settings, formSnap, cancel: token);
        } on InvalidInputException catch (e) {
          if (token.isCancelled) return;
          return _handleInvalidSingle(e.message, token);
        } catch (e) {
          if (token.isCancelled) return;
          offline = true;
          offlineMsg = '大模型调用失败：${errText(e)}。已回退为本地示例结果。';
        }
      }
    }
    if (token.isCancelled || !identical(_singleCancel, token)) return;
    if (report == null) {
      await Future.delayed(const Duration(milliseconds: 400));
      if (token.isCancelled || !identical(_singleCancel, token)) return;
      report = mockSingleReport(formSnap);
    }
    _singleCancel = null;
    report.offline = offline;
    report.offlineMsg = offlineMsg;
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
            '批改完成：这道题得 ${fmtScore(report.score)} / ${fmtScore(report.fullScore)} 分。'
            '${report.isEstimate ? '（本次没有评分细则，这是 AI 自评分数）' : ''}'
            '\n已查看你的作答与上方错因分析。如需追问，可点击下方问题，或直接输入你的疑问。',
      )
    ];
    // 离线示例不进入真实学习统计与历史，避免污染 Memory 与连续天数。
    if (!offline) {
      memory.checked += 1;
      _touchStudy();
      _applyWeakPoints(report.weakPoints, report.knowledge, report.errors,
          report.ratio);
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
        _markProgress(report.knowledge.isNotEmpty ? report.knowledge.first : '',
            delta: report.ratio >= 0.85 ? 0.35 : 0.1);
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
      _toast('已回退到本地示例结果，本次不计入统计', 'warning');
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
    single.inputError = msg.trim().isEmpty ? '无法辨认上传的内容，请重新上传清晰的题目与作答照片。' : msg.trim();
    single.report = null;
    single.chat = [];
    correctView = 'input';
    _toast('AI 无法识别上传内容，请重新上传', 'warning');
    _changed();
  }

  /* ---------------- 整卷批改 ---------------- */
  void cancelExam() {
    if (!exam.loading) return;
    _examCancel?.cancel();
    _examCancel = null;
    exam.loading = false;
    _stopPulse();
    _toast('已取消整卷批改');
    _changed();
  }

  Future<void> runExam() async {
    if (exam.loading) return;
    exam.inputError = '';
    final f = exam.form;
    if (f.answers.trim().isEmpty && f.pageImages.isEmpty) {
      _toast('请先填写作答内容或上传整卷照片', 'warning');
      return;
    }
    if (f.rubric.trim().isEmpty) {
      _toast('请填写评分回执 / 评分标准', 'warning');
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
    var offline = false;
    var offlineMsg = '';
    if (settings.mode == 'dify') {
      offline = true;
      offlineMsg = '本地示例结果：Dify 工作流目前只接入了单题批改；整卷批改请使用大模型 API。';
      if (formSnap.pageImages.isNotEmpty) {
        _toast('Dify 不支持整卷图片，请切换到「大模型 API」', 'warning');
        openSettings();
        return;
      }
    } else {
      if (!settings.llmReady) {
        offline = true;
        offlineMsg = '本地示例结果（未配置 API）：请到「模型接入」填写 Base URL / API Key / 模型。';
      } else {
        try {
          report = await Llm.exam(settings, formSnap, cancel: token);
        } on InvalidInputException catch (e) {
          if (token.isCancelled) return;
          return _handleInvalidExam(e.message, token);
        } catch (e) {
          if (token.isCancelled) return;
          offline = true;
          offlineMsg = '大模型调用失败：${errText(e)}。已回退为本地示例结果。';
        }
      }
    }
    if (token.isCancelled || !identical(_examCancel, token)) return;
    if (report == null) {
      await Future.delayed(const Duration(milliseconds: 900));
      if (token.isCancelled || !identical(_examCancel, token)) return;
      report = defaultExamReport();
    }
    _examCancel = null;
    report.offline = offline;
    report.offlineMsg = offlineMsg;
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
      _toast('已回退到本地示例结果，本次不计入统计', 'warning');
    } else {
      _toast('整卷批改完成，失分点已写入 Memory', 'success');
    }
  }

  /// AI 明确反馈整卷内容无法识别：保留说明、回到输入页，绝不生成假报告或写入历史。
  void _handleInvalidExam(String msg, LlmCancelToken token) {
    if (!identical(_examCancel, token)) return;
    _examCancel = null;
    exam.loading = false;
    _stopPulse();
    exam.inputError = msg.trim().isEmpty ? '无法辨认上传的作答内容，请重新填写或重新上传。' : msg.trim();
    exam.report = null;
    correctView = 'input';
    _toast('AI 无法识别上传内容，请重新上传', 'warning');
    _changed();
  }

  void practiceExamAdvice() {
    dailySub = 'rec';
    tab = 'home';
    tabDir = 1;
    _resetNav();
    _changed();
    _toast('已回到每日推荐，薄弱知识点会优先标在推荐理由里');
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
          '批改报告：得分 ${fmtScore(r.score)}/${fmtScore(r.fullScore)}${r.isEstimate ? '（AI 自评，无细则）' : '（按评分细则）'}');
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
        'image_url': {'url': single.form.qImg}
      });
    }
    if (single.form.aImg.isNotEmpty) {
      parts.add(const {'type': 'text', 'text': '下面是学生的手写作答照片：'});
      parts.add({
        'type': 'image_url',
        'image_url': {'url': single.form.aImg}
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
    if (single.thinking) {
      _toast('AI 正在回复，请稍候', 'warning');
      return;
    }
    final text = (preset ?? single.input).trim();
    if (text.isEmpty) {
      _toast('请先输入提问内容', 'warning');
      return;
    }
    if (single.report == null) {
      _toast('还没有批改报告，无法讲题', 'warning');
      return;
    }
    if (single.summary != null) single.summary = null;
    single.chat.add(ChatMsg(role: 'user', text: text));
    single.input = '';
    final aiMsg = ChatMsg(
        role: 'ai', text: '正在思考…', typing: true, pending: true, thinking: true);
    single.chat.add(aiMsg);
    single.thinking = true;
    syncCurrentHistory();
    _changed();
    final logSince = DateTime.now();
    final token = LlmCancelToken();
    _tutorCancel = token;
    String reply;
    String? fallbackNote;
    var streamed = false;
    try {
      if (settings.llmReady) {
        final prior = single.chat.length >= 2
            ? single.chat.sublist(0, single.chat.length - 2)
            : <ChatMsg>[];
        reply = await Llm.tutor(
          settings,
          buildTutorParts(),
          prior,
          text,
          cancel: token,
          onDelta: (full) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            streamed = true;
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.typing = false;
            aiMsg.text = full;
            _changed();
          },
        );
      } else {
        fallbackNote = settings.mode == 'dify'
            ? '本地示例回复（Dify 仅支持单题批改）'
            : '本地示例回复（未配置 API）';
        await Future.delayed(const Duration(milliseconds: 300));
        reply = mockTutorReply(text, single.report);
      }
    } catch (e) {
      if (token.isCancelled) return;
      fallbackNote = '大模型调用失败，以上为本地示例回复';
      _toast('大模型调用失败：${errText(e)}，已用示例回复', 'warning');
      reply = mockTutorReply(text, single.report);
    }
    if (identical(_tutorCancel, token)) _tutorCancel = null;
    single.thinking = false;
    if (token.isCancelled || !single.chat.contains(aiMsg)) return; // 会话已被重置
    aiMsg.pending = false;
    aiMsg.thinking = false;
    aiMsg.logId = recentLogId(logSince) ?? '';
    if (fallbackNote != null) aiMsg.note = fallbackNote;
    if (streamed) {
      // 流式输出已实时展示，收尾时写回最终文本并落盘
      aiMsg.typing = false;
      aiMsg.text = reply;
      _changed();
      syncCurrentHistory();
      return;
    }
    _changed();
    Future.delayed(const Duration(milliseconds: 60), () {
      if (!single.chat.contains(aiMsg)) return;
      _typeMessage(aiMsg, reply, onDone: syncCurrentHistory);
    });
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
        _toast('AI 摘要生成失败，已用规则生成', 'warning');
      }
    }
    if (sum == null) {
      final firstErr = r.errors.isNotEmpty ? r.errors.first.title : '关键步骤不熟练';
      final ratio = r.fullScore > 0 ? r.score / r.fullScore : 0.0;
      sum = SessionSummary(
        solved: '厘清「$firstErr」等 ${r.errors.length} 个问题',
        level: r.isEstimate
            ? '有思路但步骤不稳，建议再做 1 道同型题'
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
    _toast('会话摘要已生成', 'success');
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
      _toast('已记为掌握，将降低该题在每日推荐中的优先级', 'success');
    } else {
      _markWeak(kp, ratio: r.ratio);
      _toast('已记为待巩固，将提高该题在每日推荐中的优先级');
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
      got = mockSimilarList(r);
      if (err != null) {
        _toast('生成失败：$err，已用本地示例题', 'warning');
      } else if (!settings.llmReady) {
        _toast('本地示例相似题（未配置 API）', 'warning');
      }
    } else {
      _toast('已生成 ${got.length} 道相似题', 'success');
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
        '已填入相似题，请填写作答后开始批改',
        originId: s.stem,
        originKind: 'similar',
      );

  void practiceDaily(DailyQuestion q) => _fillSingleWithStem(
        q.stem,
        '已将该题填入单题批改，请填写作答后开始批改',
        originId: q.id,
        originKind: 'daily',
      );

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
        '本地题库暂无「$w」，可自行出题或接入 AI 生成',
        originId: 'weak-$w',
        originKind: 'weak',
      );
    }
  }

  void _fillSingleWithStem(String stem, String tipText,
      {String? originId, String? originKind}) {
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
  void resetAsk() {
    _clearTyping();
    _askCancel?.cancel();
    _askCancel = null;
    ask.messages = [ChatMsg(role: 'ai', text: kWarmWelcome)];
    ask.input = '';
    ask.pendingImage = '';
    ask.inputError = '';
    ask.asking = false;
    ask.focusIndex = -1;
    _saveAll();
    _changed();
  }

  void clearAsk() {
    closeSheet();
    if (ask.messages.length <= 1 && ask.pendingImage.isEmpty) {
      _toast('当前已经是新对话');
      return;
    }
    resetAsk();
    _toast('已开始新对话');
  }

  Future<void> sendAsk([String? preset]) async {
    if (ask.asking) {
      _toast('AI 正在回复，请稍候', 'warning');
      return;
    }
    final text = (preset ?? ask.input).trim();
    final img = ask.pendingImage;
    if (text.isEmpty && img.isEmpty) {
      _toast('输入你的问题，或先上传一张图片', 'warning');
      return;
    }
    // 有图片时校验 Dify 限制，避免请求后才失败；大模型模式默认由当前模型直接读图
    if (img.isNotEmpty && settings.mode == 'dify') {
      _toast('Dify 模式不支持图片，请先切换到大模型 API', 'warning');
      openSettings();
      return;
    }
    ask.messages.add(
        ChatMsg(role: 'user', text: text.isEmpty ? '（图片）' : text, image: img));
    ask.focusIndex = -1;
    ask.input = '';
    ask.pendingImage = '';
    ask.inputError = '';
    final aiMsg =
        ChatMsg(role: 'ai', text: '正在思考…', typing: true, pending: true);
    ask.messages.add(aiMsg);
    ask.asking = true;
    _changed();
    final logSince = DateTime.now();
    final token = LlmCancelToken();
    _askCancel = token;
    MockReply res;
    String? fallbackNote;
    var streamed = false;
    String cleanPlot(String full) {
      // AI 反馈上传内容无法识别时，以 [INPUT_ERROR] 开头：剥离标记并记录提示
      if (full.trimLeft().startsWith('[INPUT_ERROR]')) {
        if (ask.inputError.isEmpty) {
          ask.inputError = full
              .trimLeft()
              .replaceFirst('[INPUT_ERROR]', '')
              .trim()
              .replaceAll(RegExp(r'\s+'), ' ');
        }
      }
      return full
          .replaceFirst(RegExp(r'^\s*\[INPUT_ERROR\]'), '')
          .replaceAll(
              RegExp(r'\[PLOT:\s*(quad|cubic)\s*\]', caseSensitive: false), '')
          .trim();
    }
    try {
      if (settings.llmReady) {
        final prior = ask.messages.length >= 2
            ? ask.messages.sublist(0, ask.messages.length - 2)
            : <ChatMsg>[];
        res = await Llm.ask(
          settings,
          prior,
          text,
          img,
          cancel: token,
          onDelta: (full) {
            if (token.isCancelled || !ask.messages.contains(aiMsg)) return;
            streamed = true;
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.typing = false;
            aiMsg.text = cleanPlot(full);
            _changed();
          },
        );
      } else {
        fallbackNote = settings.mode == 'dify'
            ? '本地示例回复（Dify 仅支持单题批改）'
            : '本地示例回复（未配置 API）';
        await Future.delayed(const Duration(milliseconds: 280));
        res = mockAskReply(text, img.isNotEmpty);
      }
    } catch (e) {
      if (token.isCancelled) {
        ask.asking = false;
        return;
      }
      fallbackNote = '大模型调用失败，以上为本地示例回复';
      _toast('大模型调用失败：${errText(e)}，已用示例回复', 'warning');
      res = mockAskReply(text, img.isNotEmpty);
    }
    if (identical(_askCancel, token)) _askCancel = null;
    ask.asking = false;
    if (token.isCancelled || !ask.messages.contains(aiMsg)) return;
    aiMsg.pending = false;
    aiMsg.thinking = false;
    aiMsg.logId = recentLogId(logSince) ?? '';
    aiMsg.plot = res.plot;
    if (fallbackNote != null) aiMsg.note = fallbackNote;
    if (streamed) {
      // 已流式展示：替换为最终文本并持久化答疑记录
      aiMsg.typing = false;
      aiMsg.text = cleanPlot(res.text);
      _changed();
      _saveAll();
      return;
    }
    // 非流式：同样检测并剥离上传异常标记
    final finalText = cleanPlot(res.text);
    _changed();
    Future.delayed(const Duration(milliseconds: 60), () {
      if (!ask.messages.contains(aiMsg)) return;
      _typeMessage(aiMsg, finalText, onDone: _saveAll);
    });
  }

  /// 从答疑消息流中提炼对话记录：每条用户提问 + 紧随的 AI 回复摘要
  List<AskRecord> get askRecords {
    final out = <AskRecord>[];
    final msgs = ask.messages;
    for (var i = 0; i < msgs.length; i++) {
      final m = msgs[i];
      if (m.role != 'user' || m.pending || m.typing) continue;
      if (m.text.isEmpty && m.image.isEmpty) continue;
      final q = m.text.trim().isEmpty ? '（图片提问）' : shortStem(m.text.trim(), 22);
      var a = '';
      if (i + 1 < msgs.length && msgs[i + 1].role == 'ai') {
        a = shortStem(msgs[i + 1].text.trim(), 26);
      }
      out.add(AskRecord(i, q, a, m.image.isNotEmpty));
    }
    return out.reversed.toList();
  }

  /// 点击抽屉里的对话记录：切到答疑并定位到该消息
  void openAskRecord(int index) {
    drawerOpen = false;
    sheet = '';
    sheetBack.clear();
    tab = 'ask';
    ask.focusIndex = index;
    navStack.clear();
    navBack = false;
    navSeq++;
    _changed();
  }

  String askTranscript() {
    return ask.messages
        .where((m) => !m.pending && !m.typing && m.text.isNotEmpty)
        .map((m) => (m.role == 'ai' ? '拾学 AI：' : '我：') + m.text)
        .join('\n\n');
  }

  void copyAskAll() {
    closeSheet();
    final t = askTranscript();
    if (t.trim().isEmpty) {
      _toast('还没有可复制的内容');
      return;
    }
    copyText(t, '已复制整段对话');
  }

  void shareAsk() {
    closeSheet();
    final t = askTranscript();
    if (t.trim().isEmpty) {
      _toast('还没有可分享的内容');
      return;
    }
    shareText('拾学 AI · 答疑', t.length > 1500 ? t.substring(0, 1500) : t);
  }

  void setIntroFeedback(String v) {
    introFeedback = introFeedback == v ? '' : v;
    if (introFeedback.isNotEmpty) {
      _toast(v == 'up' ? '感谢反馈' : '已记录到本机', 'success');
    } else {
      _toast('已取消反馈');
    }
  }

  void setMsgFeedback(ChatMsg m, String v) {
    m.feedback = m.feedback == v ? '' : v;
    if (m.feedback.isNotEmpty) {
      _toast(v == 'up' ? '感谢反馈' : '已记录到本机', 'success');
    } else {
      _toast('已取消反馈');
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
        _toast('已由 AI 按薄弱点生成新题', 'success');
      } catch (e) {
        daily.ai = null;
        _toast('AI 出题失败，已换用本地题库：${errText(e)}', 'warning');
      }
      daily.loading = false;
      await _saveAll();
      _changed();
      return;
    }
    _toast(settings.mode == 'llm'
        ? '未配置 API，已从本地题库按薄弱点与学科重新挑选'
        : 'Dify 仅支持单题批改，已从本地题库重新挑选');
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
    if (name == 'profile')
      profileDraft =
          Profile(name: profile.name, grade: profile.grade, goal: profile.goal);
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

  /* ---------------- 扫码 ---------------- */
  void openScan() {
    scanRaw = '';
    openSheet('scan');
  }

  void onScanDetect(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return;
    scanRaw = t;
    _changed();
  }

  void clearScan() {
    if (scanRaw.isEmpty) return;
    scanRaw = '';
    _changed();
  }

  void scanCopy() {
    if (scanRaw.isEmpty) return;
    copyText(scanRaw, '已复制二维码内容');
  }

  Future<void> scanOpenLink() async {
    final raw = scanRaw;
    if (raw.isEmpty) return;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'http' && uri.scheme.toLowerCase() != 'https')) {
      _toast('该内容不是网页链接');
      return;
    }
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) throw 'launch failed';
    } catch (_) {
      copyText(raw, '无法打开链接，已复制地址');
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
    _toast('已带入答疑输入框', 'success');
  }

  /// 明文 HTTP 且不是本机 / 局域网地址：API Key 会以明文传输，需要提示风险
  static bool isInsecureUrl(String url) {
    final u = url.trim().toLowerCase();
    if (!u.startsWith('http://')) return false;
    final host = Uri.tryParse(u)?.host ?? '';
    if (host.isEmpty) return false;
    const localHosts = {'localhost', '127.0.0.1', '::1', '0.0.0.0', '10.0.2.2'};
    if (localHosts.contains(host)) return false;
    if (host.startsWith('192.168.') || host.startsWith('10.') || host.startsWith('172.')) {
      return false;
    }
    return true;
  }

  void saveSettings() {
    final s = settingsDraft;
    if (s.mode == 'llm') {
      if (s.llmBaseUrl.trim().isEmpty) {
        _toast('请填写大模型 API Base URL', 'warning');
        return;
      }
      if (s.llmKey.trim().isEmpty) {
        _toast('请填写大模型 API Key', 'warning');
        return;
      }
      if (s.llmModel.trim().isEmpty) {
        _toast('请填写模型名称', 'warning');
        return;
      }
    }
    if (s.mode == 'dify') {
      if (s.baseUrl.trim().isEmpty) {
        _toast('请填写 Dify API Base', 'warning');
        return;
      }
      if (s.workflowKey.trim().isEmpty) {
        _toast('接入 Dify 需要填写 Workflow App Key', 'warning');
        return;
      }
    }
    final insecure = (s.mode == 'llm' && isInsecureUrl(s.llmBaseUrl)) ||
        (s.mode == 'dify' && isInsecureUrl(s.baseUrl));
    settings = Settings.fromJson(s.toJson());
    _saveAll();
    _refreshStats();
    closeSheet();
    if (insecure) {
      _toast('设置已保存 · ${settings.modeLabel}（注意：明文 HTTP 会暴露 API Key，建议改用 HTTPS）', 'warning');
    } else {
      _toast('设置已保存 · ${settings.modeLabel}', 'success');
    }
  }

  void setTheme(String theme) {
    final next = (theme == 'light' || theme == 'system') ? theme : 'dark';
    if (settings.theme == next) return;
    settings.theme = next;
    C.setDark(isDark);
    _saveAll();
    _changed();
    _toast(next == 'light'
        ? '已切换为浅色主题'
        : next == 'system'
            ? '已切换为跟随系统'
            : '已切换为深色主题', 'success');
  }

  /* ---------------- 内置输入法 ---------------- */
  void setImeEnabled(bool on) {
    if (settings.imeEnabled == on) return;
    settings.imeEnabled = on;
    ime.setEnabled(on);
    _saveAll();
    _changed();
    _toast(on ? '已开启内置输入法' : '已关闭内置输入法', 'success');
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
      _toast('开发者选项已开启，可在关于软件中关闭', 'default');
      return false;
    }
    _versionTaps++;
    if (_versionTaps >= 7) {
      _versionTaps = 0;
      return true;
    } else if (_versionTaps >= 4) {
      _toast('再点击 ${7 - _versionTaps} 次即可开启开发者选项', 'default');
    }
    return false;
  }

  void toggleDevMode({bool? value}) {
    final next = value ?? !devMode;
    if (devMode == next) return;
    settings.devMode = next;
    if (!next) {
      settings.devFps = false;
      devLogs.clear();
      devSelectedLogId = '';
      devSelectedMsg = null;
    }
    _versionTaps = 0;
    _saveAll();
    _changed();
    _toast(next ? '开发者选项已开启' : '开发者选项已关闭', next ? 'success' : 'default');
  }

  void toggleDevFps() => setDevFps(!settings.devFps);

  /// 显式设置性能浮层开关（供选择面板调用）
  void setDevFps(bool on) {
    if (settings.devFps == on) return;
    settings.devFps = on;
    _saveAll();
    _changed();
    _toast(on ? '性能浮层已开启' : '性能浮层已关闭', 'success');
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
      _toast('暂无请求日志');
      return;
    }
    devLogs.clear();
    devSelectedLogId = '';
    _changed();
    _toast('请求日志已清空', 'success');
  }

  void copyDevLog([String? id]) {
    final log = devLog(id ?? devSelectedLogId) ??
        (devLogs.isEmpty ? null : devLogs.first);
    if (log == null) {
      _toast('暂无请求日志');
      return;
    }
    copyText(log.fullText, '已复制请求日志（密钥已脱敏）');
  }

  void copyAllDevLogs() {
    if (devLogs.isEmpty) {
      _toast('暂无请求日志');
      return;
    }
    copyText(devLogs.reversed.map((l) => l.fullText).join('\n\n=====\n\n'),
        '已复制全部请求日志（密钥已脱敏）');
  }

  void saveProfile() {
    final name = profileDraft.name.trim();
    if (name.isEmpty) {
      _toast('昵称不能为空', 'warning');
      return;
    }
    var grade = profileDraft.grade.trim();
    if (grade.isEmpty) grade = '高三 · 高考';
    profile = Profile(
      name: name.length > 16 ? name.substring(0, 16) : name,
      grade: grade.length > 20 ? grade.substring(0, 20) : grade,
      goal: profileDraft.goal.trim().length > 24
          ? profileDraft.goal.trim().substring(0, 24)
          : profileDraft.goal.trim(),
    );
    _saveAll();
    closeSheet();
    _toast('资料已保存', 'success');
  }

  Future<void> testLlm() async {
    if (llmTest.loading) return;
    final s = settingsDraft;
    final base = s.llmBaseUrl.trim();
    final key = s.llmKey.trim();
    if (base.isEmpty) {
      _toast('请先填写 API Base URL', 'warning');
      return;
    }
    if (key.isEmpty) {
      _toast('请先填写 API Key', 'warning');
      return;
    }
    llmTest = LlmTestState()
      ..loading = true
      ..message = '正在测试连接…';
    _changed();
    var models = <String>[];
    try {
      models = await Llm.fetchModels(s);
    } catch (_) {}
    if (s.llmModel.trim().isEmpty && models.isNotEmpty) s.llmModel = models.first;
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
      // 推理模型（DeepSeek-R1 / QwQ 等）思考过程会消耗 token：
      // 普通模型给 48 token 足够回复，推理模型需要放宽到 512 并延长超时
      final reply = await Llm.chat(
        s,
        [
          {'role': 'user', 'content': '请只回复两个字：正常'}
        ],
        maxTokens: reasoning ? 512 : 48,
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
              '连接成功（${sw.elapsedMilliseconds} ms）· 识别到推理模型 $model：思考过程可能占用了测试 token（未返回正文）；日常使用建议改选普通对话模型（如 deepseek-chat / qwen-plus）${models.isNotEmpty ? ' · 拉取到 ${models.length} 个模型' : ''}'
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
    _toast('已选择模型 $id', 'success');
    _changed();
  }

  /* ---------------- 数据备份 ---------------- */
  Future<void> exportData({bool includeImages = false}) async {
    final s = Map<String, dynamic>.from(settings.toJson())
      ..remove('llmKey')
      ..remove('workflowKey');
    // 深拷贝一份再裁剪：HistoryEntry.toJson 里的 form / report 是引用，
    // 直接置空图片会把内存中的历史记录也一起清掉
    final hist = (jsonDecode(jsonEncode(history.map((e) => e.toJson()).toList()))
            as List)
        .cast<Map<String, dynamic>>();
    final askMsgs = ask.messages
        .where((m) =>
            !m.pending &&
            !m.typing &&
            (m.text.isNotEmpty || m.image.isNotEmpty))
        .map((m) => m.toJson())
        .toList();
    final askKeep = askMsgs.length > 24 ? askMsgs.sublist(askMsgs.length - 24) : askMsgs;
    if (!includeImages) {
      // 不含图片：剥离批改记录与答疑里的 base64 图片，体积可从数 MB 降到几十 KB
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
      for (final m in askKeep) {
        m['image'] = '';
      }
    }
    final payload = {
      'app': 'shixue-ai',
      'version': kAppVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'profile': profile.toJson(),
      'memory': memory.toJson(),
      'history': hist,
      'ask': {'messages': askKeep},
      'daily': {
        'offset': daily.offset,
        'ai': daily.ai?.map((q) => q.toJson()).toList() ?? <Map<String, dynamic>>[],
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
      final kb = (utf8.encode(content).length / 1024).toStringAsFixed(1);
      _toast('备份已导出（${includeImages ? '含图片' : '不含图片'} · $kb KB · 不含 API Key）', 'success');
    } catch (e) {
      _toast('导出失败：${errText(e)}', 'warning');
    }
  }

  Future<void> importData() async {
    final text = await AppStore.importFile();
    if (text == null) return;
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
        history = (data['history'] as List)
            .whereType<Map>()
            .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e)))
            .where((h) => h.kind.isNotEmpty && h.report.isNotEmpty)
            .take(20)
            .toList();
        currentId = '';
      }
      if (data['settings'] is Map) {
        final keepKey = settings.llmKey;
        final keepWf = settings.workflowKey;
        settings =
            Settings.fromJson(Map<String, dynamic>.from(data['settings']));
        if (settings.llmKey.isEmpty) settings.llmKey = keepKey;
        if (settings.workflowKey.isEmpty) settings.workflowKey = keepWf;
        settings.accent = 'green';
        if (settings.theme != 'light' && settings.theme != 'dark' && settings.theme != 'system') settings.theme = 'dark';
        C.setDark(isDark);
        ime.setEnabled(settings.imeEnabled);
        ime.setLayout(settings.imeLayout);
      }
      final askData = data['ask'];
      if (askData is Map && askData['messages'] is List) {
        final msgs = (askData['messages'] as List)
            .whereType<Map>()
            .map((e) => ChatMsg.fromJson(Map<String, dynamic>.from(e)))
            .where((m) =>
                !m.pending &&
                !m.typing &&
                (m.text.isNotEmpty || m.image.isNotEmpty))
            .toList();
        if (msgs.isNotEmpty) {
          final keep = msgs.length > 24 ? msgs.sublist(msgs.length - 24) : msgs;
          if (!keep.any((m) => m.role == 'ai' && m.text == kWarmWelcome)) {
            keep.insert(0, ChatMsg(role: 'ai', text: kWarmWelcome));
          }
          ask.messages = keep;
          ask.input = '';
          ask.asking = false;
        }
      }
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
      await _saveAll();
      _refreshStats();
      await _refreshDevice();
      _toast('备份已导入', 'success');
    } catch (e) {
      _toast('导入失败：${errText(e)}', 'warning');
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
    _askCancel?.cancel();
    _askCancel = null;
    resetSingle();
    exam.form = ExamForm();
    exam.report = null;
    exam.loading = false;
    _stopPulse();
    ask.messages = [ChatMsg(role: 'ai', text: kWarmWelcome)];
    ask.input = '';
    ask.pendingImage = '';
    ask.asking = false;
    history = [];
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
    _toast('已清空本机所有数据', 'success');
  }
}
