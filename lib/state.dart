import 'dart:async';
import 'safe_log.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'engine.dart';
import 'ime/ime_controller.dart';
import 'learn_core_adapter.dart';
import 'learn_core_service.dart';
import 'llm.dart';
import 'models.dart';
import 'native.dart';
import 'phone_sync_io.dart'
    if (dart.library.io) 'phone_sync_io.dart'
    if (dart.library.html) 'phone_sync_stub.dart'
    as phoneSync;
import 'speech.dart';
import 'store.dart';
import 'theme.dart';

// AppState 的方法按职责拆到以下 extension 文件；import 供本文件使用，export 让调用方自动获得扩展方法。
import 'state/memory_actions.dart';
import 'state/learn_core.dart';
import 'state/attachments.dart';
import 'state/ask.dart';
import 'state/ui_settings.dart';
export 'state/memory_actions.dart';
export 'state/learn_core.dart';
export 'state/navigation.dart';
export 'state/attachments.dart';
export 'state/correct.dart';
export 'state/ask.dart';
export 'state/ask_tools.dart';
export 'state/ui_settings.dart';
export 'state/storage.dart';

/// 请求是否因应用切到后台被打断（后台期间暂停超时、不自动重试）
bool isInterrupted(Object e) => e is LlmException && e.message == '请求中断';

/// 在后台 isolate 序列化完整存储快照，避免大体积 base64 图片阻塞 UI 帧。
String _encodeSnapshotJson(Map<String, dynamic> snap) => jsonEncode(snap);

/// 递归收集数据结构里所有 data:image base64 图片（原地替换为占位标记），
/// 返回 标记 → data URL 的映射。写盘与备份时图片单独存放，避免每次保存都重复编码。
void _collectImages(Object? v, Map<String, String> out) {
  if (v is List) {
    for (var i = 0; i < v.length; i++) {
      final e = v[i];
      if (e is String) {
        if (e.startsWith('data:image/') && e.contains(';base64,')) {
          final key = 'img:${out.length}';
          out[key] = e;
          v[i] = key;
        }
      } else {
        _collectImages(e, out);
      }
    }
  } else if (v is Map) {
    for (final k in v.keys.toList()) {
      final e = v[k];
      if (e is String) {
        if (e.startsWith('data:image/') && e.contains(';base64,')) {
          final key = 'img:${out.length}';
          out[key] = e;
          v[k] = key;
        }
      } else {
        _collectImages(e, out);
      }
    }
  }
}

/// 把占位标记还原为图片 data URL（兼容未拆分图片的旧快照）。
void _restoreImages(Object? v, Map images) {
  if (v is List) {
    for (var i = 0; i < v.length; i++) {
      final e = v[i];
      if (e is String) {
        if (e.startsWith('img:')) {
          final r = images[e];
          if (r is String && r.isNotEmpty) v[i] = r;
        }
      } else {
        _restoreImages(e, images);
      }
    }
  } else if (v is Map) {
    for (final k in v.keys.toList()) {
      final e = v[k];
      if (e is String) {
        if (e.startsWith('img:')) {
          final r = images[e];
          if (r is String && r.isNotEmpty) v[k] = r;
        }
      } else {
        _restoreImages(e, images);
      }
    }
  }
}

/// 抽出快照里的图片到顶层 `images` 字段（旧快照若自带 images 则合并）
Map<String, dynamic> _splitSnapshotImages(Map<String, dynamic> snap) {
  final imgs = <String, String>{};
  final old = snap.remove('images');
  if (old is Map) {
    for (final e in old.entries) {
      final v = e.value;
      if (v is String && v.isNotEmpty) imgs[e.key.toString()] = v;
    }
  }
  snap.remove('imageCount');
  _collectImages(snap, imgs);
  if (imgs.isNotEmpty) {
    snap['images'] = imgs;
    snap['imageCount'] = imgs.length;
  }
  return snap;
}

/// 还原快照里的图片占位
void stMergeSnapshotImages(Map<String, dynamic> map) {
  final imgs = map.remove('images');
  map.remove('imageCount');
  if (imgs is Map && imgs.isNotEmpty) _restoreImages(map, imgs);
}

/// 备份 JSON 的导出偏好（图片 / 演示源码 / 图片数量上限）。
/// 默认全部包含；导入时若备份内嵌了 `exportOptions` 则沿用对方的导出精简程度。
class BackupExportOptions {
  final bool images;
  final bool html;
  final int maxImages;

  const BackupExportOptions({
    this.images = true,
    this.html = true,
    this.maxImages = 0,
  });

  static const BackupExportOptions full = BackupExportOptions();

  Map<String, dynamic> toJson() => {
    'images': images,
    'html': html,
    if (images && maxImages > 0) 'maxImages': maxImages,
  };

  String get label {
    final parts = <String>[];
    if (images) {
      parts.add(maxImages > 0 ? '图片≤$maxImages张' : '含图片');
    } else {
      parts.add('不含图片');
    }
    parts.add(html ? '含演示源码' : '不含演示源码');
    return parts.join(' · ');
  }
}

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

class AskRestoreData {
  final List<AskSession> sessions;
  final String currentId;
  final List<ChatMsg> messages;
  const AskRestoreData(this.sessions, this.currentId, this.messages);
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState() {
    stDevice = DeviceInfo();
    Llm.debugSink = stOnLlmLog;
    // AI 请求期间开启 Android 前台服务 + 唤醒锁，尽量保证切到后台后回复继续进行
    Llm.onGeneratingChanged = stSyncGeneratingKeepAlive;
    // 上一条 AI 回复快照：供本轮 Show / Modify 工具引用（按当前在看的会话 / 讲题上下文）
    Llm.prevReplyContextProvider = stPrevReplySnapshot;
    stInitAskSessions();
  }

  /// 最近一条已完成且有内容的 AI 回复快照（答疑会话 / 讲题对话），没有则返回空串
  String stPrevReplySnapshot() {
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
  /// 储存空间页「按项清除」的二次确认：值为待清除的分区 id
  String clearPartArmed = '';
  Timer? stClearPartTimer;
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
  static const int stKScanHistoryMax = 12;

  /// 「帮助与反馈」中用户提交的反馈记录（仅保存在本机，最多 30 条）
  List<Map<String, String>> feedbacks = <Map<String, String>>[];
  static const int stKFeedbackMax = 30;

  Profile profile = Profile();
  Profile profileDraft = Profile();

  /// 头像正在从相册选取 / 压缩，期间禁用头像按钮，避免重复弹选择器
  bool profileAvatarBusy = false;
  Memory memory = Memory();
  List<HistoryEntry> history = [];

  /// 错题本：AI show_report 批改报告中用户点「存入错题本」保存的条目
  List<MistakeEntry> mistakes = [];

  /// 学习分析核心：从批改/错题提取观测，做知识点级掌握度与总结（可选，资产加载失败时静默降级）
  final LearnCoreService learnCore = LearnCoreService();

  /// 收藏的 HTML 交互演示：运行页点星标收藏，在「应用 → 演示收藏」中再次运行
  List<HtmlFavorite> htmlFavs = [];

  /// 用户自己固定的个人描述：描述「我是什么样的人」，AI 每次请求都会阅读，但不可通过工具修改
  String personalDescription = '';

  /// Memory 工具维护的长期记忆：薄弱点（weakness）/ 偏好（preference）/ 其它备注（other）
  /// AI 可通过工具自行补充/修改，作为「薄弱点信息」展示
  List<AgentMemoryItem> agentMemoryNotes = [];
  int stMemorySeq = 0;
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
      stToast('请先上传或填写内容', 'warning');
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
    await stSendAsk(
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
      stToast('AI回复中', 'warning');
      return;
    }
    if (!settings.llmReady) {
      stToast('未接入模型', 'warning');
      return;
    }
    final List<PickedDoc> pickedList;
    try {
      if (pcActive) {
        final got = <PickedDoc>[];
        final r = await desktopPhoneSync(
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
              stIngestPickedDoc(got.last);
            }
          },
          onDelete: stRemovePhoneSyncItem,
        );
        // 弹层关闭后返回的收集结果只补充尚未处理过的（onItem 已实时处理）
        pickedList = got.isNotEmpty ? const <PickedDoc>[] : (r?.docs ?? const []);
      } else {
        final p = await AppStore.pickDocument();
        pickedList = p == null ? const [] : [p];
      }
    } catch (e) {
      stToast('文件读取失败', 'warning');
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
        stToast('已上传 ${up.name}', 'success');
        stChanged();
      } catch (e) {
        stToast(errText(e, max: 45), 'warning');
      }
    }
  }

  void removeUploadCardImage(int i) {
    if (i < 0 || i >= askUploadImages.length) return;
    askUploadImages.removeAt(i);
    stChanged();
  }

  void removeUploadCardDoc(int i) {
    if (i < 0 || i >= askUploadDocIds.length) return;
    askUploadDocIds.removeAt(i);
    if (i < askUploadDocNames.length) askUploadDocNames.removeAt(i);
    stChanged();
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
    if (stDisposed || askPanelOpen.value == open) return;
    askPanelOpen.value = open;
  }

  /// 模型接入页的草稿副本：编辑期间只改草稿，点「保存设置」才提交
  Settings settingsDraft = Settings();
  LlmTestState llmTest = LlmTestState();
  final ToastState toast = ToastState();
  late DeviceInfo stDevice;

  int gradIdx = 0;

  /* ---------------- 开发者选项（关于软件页短按版本号 7 次解锁） ---------------- */
  final List<LlmLog> devLogs = [];
  String devSelectedLogId = '';
  ChatMsg? devSelectedMsg;
  int stVersionTaps = 0;

  /// 查看「本次消耗」明细的消息（点击消息操作栏价格胶囊时设置）
  ChatMsg? costMsg;

  DeviceInfo get deviceInfo => stDevice;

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
    final modelWeak = learnCore.dailyWeak();
    if (daily.ai != null && daily.ai!.isNotEmpty) {
      return daily.ai!.take(3).map((q) {
        final weak = memory.weak.contains(q.kp) || weakNameHits(q.kp, modelWeak);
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
      final weak = memory.weak.contains(q.kp) || weakNameHits(q.kp, modelWeak);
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
      'data': '储存空间',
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
  bool stStorageReady = false;
  bool stDisposed = false;
  Timer? stToastTimer;
  Timer? stArmTimer;
  Timer? stGradTimer;
  Timer? stStreamTimer;
  int stStreamLastNotify = 0;
  final List<Timer> stTypingTimers = [];
  String stVoiceBase = '';
  Rect stVoiceCancelRect = Rect.zero;
  Rect stVoiceDoneRect = Rect.zero;
  LlmCancelToken? stSingleCancel;
  LlmCancelToken? stExamCancel;
  LlmCancelToken? stTutorCancel;

  /// 正在后台生成的答疑请求：sessionId -> 取消令牌。
  /// 切换会话不取消请求，AI 继续在后台输出并写回原会话。
  final Map<String, LlmCancelToken> stAskRunning = {};
  LlmCancelToken? stDocCancel;
  int stDocSeq = 0;
  String stLoadError = '';
  Future<void> stSaveQueue = Future<void>.value();

  /// 已排队但尚未开始执行的保存任务；连续调用 stSaveAll 时合并为同一次写入
  Future<void>? stPendingSave;
  String stLastSaveError = '';
  Future<void> saveNow() => stSaveAll();

  /// 跟随系统时，平台明暗变化由框架经 WidgetsBindingObserver 通知我们。
  @override
  void didChangePlatformBrightness() {
    if (stDisposed || settings.theme != 'system') return;
    C.setDark(isDark);
    stChanged();
  }

  /// 当前保活通知的上下文：对话标题与阶段（text=生成中 / card=生成卡片中）。
  /// 仅答疑会话会带标题；批改等其他流程走默认的「拾学 AI」。
  String stNotiTitle = '';
  String stNotiPhase = 'text';

  void stSyncGeneratingKeepAlive(bool active) {
    Native.setGenerating(active, title: stNotiTitle, phase: stNotiPhase);
  }

  /// 生成完毕后的结果通知：标题为对话标题，内容为回答摘要。
  /// 正文为空时按卡片 / 演示 / 函数图像给出占位摘要。
  void stNotifyAskResult(String sessionId, ChatMsg m, String body) {
    final title = stAskSessionById(sessionId)?.title ?? stNotiTitle;
    stNotiTitle = '';
    stNotiPhase = 'text';
    var text = body.trim();
    if (text.isEmpty || stIsAskPlaceholder(text)) {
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
        stRefreshPhoneSyncIps();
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
    stDisposed = true;
    if (identical(Llm.memoryContextProvider, memoryPromptSummary)) {
      Llm.memoryContextProvider = null;
    }
    if (identical(Llm.onGeneratingChanged, stSyncGeneratingKeepAlive)) {
      Llm.onGeneratingChanged = null;
    }
    stToastTimer?.cancel();
    stArmTimer?.cancel();
    stClearPartTimer?.cancel();
    stGradTimer?.cancel();
    stStreamTimer?.cancel();
    stDraftTimer?.cancel();
    for (final t in stTypingTimers) {
      t.cancel();
    }
    stSingleCancel?.cancel();
    stExamCancel?.cancel();
    stTutorCancel?.cancel();
    stCancelAllAskRunning();
    stDocCancel?.cancel();
    stPhoneSyncItemStack.clear();
    stPhoneSyncDeleteStack.clear();
    final ps = stPhoneSyncServer;
    stPhoneSyncServer = null;
    if (ps != null) {
      unawaited(ps.stop().catchError((e) {
        logIgnored(e);
      }));
    }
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
    if (Speech.onEvent == stOnSpeech) Speech.onEvent = null;
    WidgetsBinding.instance.removeObserver(this);
    askPanelOpen.dispose();
    super.dispose();
  }

  /// 流式输出专用节流：模型增量通常每几十毫秒就到达一条，逐条 notifyListeners
  /// 会让整个应用（所有 Tab 与当前会话的全部消息）持续整帧重建，帧预算被打满后
  /// 表现为整机卡顿、动画掉帧。这里把增量合并为约 25 次/秒刷新，收尾时由
  /// [stChanged] 立即刷新并取消未触发的定时器。
  static const int stStreamNotifyGapMs = 40;

  void stStreamChanged() {
    if (stDisposed) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final gap = now - stStreamLastNotify;
    if (gap >= stStreamNotifyGapMs) {
      stStreamLastNotify = now;
      notifyListeners();
      return;
    }
    if (stStreamTimer != null) return;
    stStreamTimer = Timer(Duration(milliseconds: stStreamNotifyGapMs - gap), () {
      stStreamTimer = null;
      if (stDisposed) return;
      stStreamLastNotify = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();
    });
  }

  /// 结束思考并累计思考耗时（毫秒）：多次思考（工具调用续写）时累加，
  /// 供「已深度思考 N 秒」展示。
  void stFinishReasoning(ChatMsg m) {
    if (!m.reasoningActive) return;
    final start = m.reasoningStartedAt;
    if (start != null) {
      m.reasoningMs += DateTime.now().difference(start).inMilliseconds;
    }
    m.reasoningStartedAt = null;
    m.reasoningActive = false;
  }

  void stChanged() {
    if (stDisposed) return;
    stStreamTimer?.cancel();
    stStreamTimer = null;
    notifyListeners();
  }

  /// 供界面层在直接修改字段后触发刷新
  void touch() => stChanged();

  Timer? stDraftTimer;

  /// 输入草稿延迟落盘，避免每敲一个字都写文件
  void saveDraftSoon() {
    stDraftTimer?.cancel();
    stDraftTimer = Timer(const Duration(milliseconds: 800), () {
      if (!stDisposed) stSaveAll();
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
    Speech.onEvent = stOnSpeech;
    await stLoad();
    // 载入学习分析核心（资产缺失时静默跳过，不影响其它功能）
    try {
      await learnCore.init();
    } catch (_) {}
    stStorageReady = true;
    stApplyRuntimeModes();
    ime
      ..enabled = settings.imeEnabled
      ..layout = settings.imeLayout;
    WidgetsBinding.instance.addObserver(this);
    stRepairStreak();
    await stRefreshDevice();
    // 用批改历史与错题本补全观测（按 itemId 幂等，重复启动不会重复记）
    await stBackfillLearnCore();
    stChanged();
    if (stLoadError.isNotEmpty) {
      final msg = stLoadError;
      stLoadError = '';
      stToast(msg, 'warning');
    }
  }

  Future<void> stLoad() async {
    try {
      final raw = await AppStore.readData();
      if (raw != null && raw.isNotEmpty) {
        statsBytes = utf8.encode(raw).length;
        statsKb = (statsBytes / 1024).toStringAsFixed(1);
        final decoded = jsonDecode(raw);
        if (decoded is! Map) throw const FormatException('数据格式异常');
        final map = Map<String, dynamic>.from(decoded);
        stMergeSnapshotImages(map);
        progressFromJson(map, initial: true);
      }
    } catch (_) {
      // 损坏的数据不再静默吞掉：先尝试最近一份自动备份恢复，再以默认配置启动
      var recovered = false;
      try {
        final list = await AppStore.listAutoBackups();
        for (final path in list.take(3)) {
          final txt = await AppStore.readAutoBackup(path);
          if (txt == null || txt.isEmpty) continue;
          final decoded = jsonDecode(txt);
          if (decoded is! Map) continue;
          final map = Map<String, dynamic>.from(decoded);
          if (map['app'] == 'shixue-ai') {
            stMergeSnapshotImages(map);
          }
          progressFromJson(map, initial: true);
          recovered = true;
          stLoadError = '本地数据读取失败，已从最近自动备份恢复';
          break;
        }
      } catch (_) {}
      if (!recovered) stLoadError = '数据读取失败';
    }
    // 自动备份与旧版主存档都不含 API Key：启动后从独立 Key 存档回填，
    // 保证数据损坏恢复 / 升级旧存档后不用重新填写。
    await stRestoreLlmKey();
  }

  /// API Key 为空时从独立 Key 存档（stSaveAll 持续维护）回填。
  Future<void> stRestoreLlmKey() async {
    if (settings.llmKey.trim().isNotEmpty) return;
    try {
      final k = await AppStore.readKeyStore();
      if (k != null && k.trim().isNotEmpty) settings.llmKey = k.trim();
    } catch (e) {
      logIgnored(e);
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
      stApplyRuntimeModes();
    }
    final mem = data['memory'];
    if (mem is Map) {
      memory = Memory.fromJson(Map<String, dynamic>.from(mem));
    }
    final lc = data['learnCore'];
    if (lc is Map) {
      try {
        learnCore.restore(Map<String, dynamic>.from(lc));
      } catch (_) {}
    }
    final hist = data['history'];
    if (hist is List) {
      history = hist
          .whereType<Map>()
          .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((h) => h.kind.isNotEmpty && h.report.isNotEmpty)
          .toList();
    }
    final pf = data['profile'];
    if (pf is Map) profile = Profile.fromJson(Map<String, dynamic>.from(pf));
    final sh = data['scanHistory'];
    if (sh is List) {
      scanHistoryItems = sh
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .take(stKScanHistoryMax)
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
          .take(stKFeedbackMax)
          .toList();
    }
    // 收藏的 HTML 交互演示
    final favs = data['htmlFavs'];
    if (favs is List) {
      htmlFavs = favs
          .whereType<Map>()
          .map((e) => HtmlFavorite.fromJson(Map<String, dynamic>.from(e)))
          .where((f) => f.id.isNotEmpty && f.html.trim().isNotEmpty)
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
    stRestoreAskData(data['ask']);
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
      stRefreshStats();
      stRefreshDevice();
    }
  }

  Map<String, dynamic> stSnapshot() {
    return {
      'v': 1,
      // 主存档带上 API Key（此前 includeKey:false 导致每次重启都丢 Key）。
      // 导出/自动备份走 buildBackupJson 依旧剥除 Key，不受影响。
      'settings': settings.toJson(),
      'memory': memory.toJson(),
      if (learnCore.hasLog) 'learnCore': learnCore.toJson(),
      'history': history.map((e) => e.toJson()).toList(),
      if (mistakes.isNotEmpty)
        'mistakes': mistakes.map((e) => e.toJson()).toList(),
      'profile': profile.toJson(),
      'scanHistory': scanHistoryItems,
      if (feedbacks.isNotEmpty) 'feedbacks': feedbacks,
      'htmlFavs': htmlFavs.map((f) => f.toJson()).toList(),
      'agentMemory': agentMemoryNotes.map((e) => e.toJson()).toList(),
      'personalDescription': personalDescription,
      'ask': stAskPayload(),
      'daily': {
        'offset': daily.offset,
        'ai':
            daily.ai?.map((q) => q.toJson()).toList() ??
            <Map<String, dynamic>>[],
      },
      'drafts': {
        'single': Map<String, dynamic>.from(single.form.toJson()),
        'exam': {
          'answers': exam.form.answers,
          'rubric': exam.form.rubric,
          'pageImages': List<String>.from(exam.form.pageImages),
        },
      },
    };
  }

  /// 所有写入串行排队，避免并发写互相覆盖；
  /// 写入失败会提示用户（不再静默丢数据），超限时优先剥离旧图片。
  Future<void> stSaveAll() {
    if (!stStorageReady) return Future<void>.value();
    // 短时间内连续触发的保存合并：已有排队中的任务时直接复用，
    // 真正执行时序列化最新状态，避免重复整包 jsonEncode 与写文件。
    final pending = stPendingSave;
    if (pending != null) return pending;
    final done = Completer<void>();
    stPendingSave = done.future;
    stSaveQueue = stSaveQueue.then((_) async {
      stPendingSave = null;
      if (stDisposed) {
        if (!done.isCompleted) done.complete();
        return;
      }
      try {
        final limit = kIsWeb ? 1200000 : 1800000;
        // 图片独立存放在 snap['images']，页面数据只留占位标记：
        // ① 正常快照不含 base64，编码更快、体积更可控；
        // ② 清理旧图只需丢弃对应键，不再去历史里逐个改写原始对象。
        var snap = _splitSnapshotImages(stSnapshot());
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
          stStripAskSnapshot(snap, images: true);
          snap = _splitSnapshotImages(stSnapshot());
          txt = jsonEncode(snap);
        }
        if (txt.length > limit) {
          // 仍超限：清理旧答疑消息中的图片与 HTML 源码（只影响本次保存的快照）
          stStripAskSnapshot(snap, images: true, html: true);
          // 收藏的演示体积较大时仅保留最近的若干条（存储溢出兜底）
          final favCap = 20;
          final favList = snap['htmlFavs'];
          if (favList is List && favList.length > favCap) {
            snap['htmlFavs'] = favList.take(favCap).toList();
            overflowTrimmed = true;
          }
          txt = jsonEncode(snap);
        }
        if (stripped && !stLastSaveError.contains('图片已清理')) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!stDisposed) stToast('已清理旧图', 'warning');
          });
        }
        if (txt.length > limit) {
          // 仅在本地存储极端超限时的兜底精简（与「保留上限」设置无关）
          history = history.take(5).toList();
          final keepIds = askSessions
              .where((s) => AskSession.hasUser(s.messages))
              .toList()
            ..sort(stCompareAskSession);
          final keep = keepIds.take(5).map((s) => s.id).toSet();
          askSessions.removeWhere(
            (s) => s.id != currentAskId && !keep.contains(s.id),
          );
          overflowTrimmed = true;
          snap = _splitSnapshotImages(stSnapshot());
          txt = jsonEncode(snap);
        }
        if (overflowTrimmed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!stDisposed) stToast('存储空间不足，已精简旧记录与收藏', 'warning');
          });
        }
        await AppStore.writeData(txt);
        // 独立维护一份 API Key 存档：主数据损坏走自动备份恢复（备份不含
        // Key）时由 stRestoreLlmKey 回填，避免用户重新填写。
        final key = settings.llmKey.trim();
        if (key.isNotEmpty) {
          try {
            await AppStore.writeKeyStore(key);
          } catch (e) {
            logIgnored(e);
          }
        }
        statsBytes = utf8.encode(txt).length;
        statsKb = (statsBytes / 1024).toStringAsFixed(1);
        stLastSaveError = '';
      } catch (e) {
        final msg = errText(e, max: 80);
        if (stLastSaveError != msg) {
          stLastSaveError = msg;
          stToast('保存失败', 'warning');
        }
      } finally {
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  /// 超限时清理快照里的旧答疑图片 / HTML（保留当前会话最近 2 条）
  void stStripAskSnapshot(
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

  void stRefreshStats() {
    try {
      final txt = jsonEncode({
        'settings': settings.toJson(),
        'memory': memory.toJson(),
        'history': history.map((e) => e.toJson()).toList(),
        'profile': profile.toJson(),
        'ask': stAskPayload(),
        'daily': {
          'offset': daily.offset,
          'ai': daily.ai?.map((q) => q.toJson()).toList() ?? [],
        },
      });
      statsBytes = utf8.encode(txt).length;
    } catch (e) { logIgnored(e); }
    statsKb = (statsBytes / 1024).toStringAsFixed(1);
  }

  Future<void> stRefreshDevice() async {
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
    stDevice = d;
  }

  void stToast(String text, [String theme = 'default']) {
    toast.text = text;
    toast.theme = theme;
    toast.show = true;
    toast.seq++;
    stToastTimer?.cancel();
    final dur = math.min(4200, math.max(2000, text.length * 70));
    toast.durationMs = dur;
    stToastTimer = Timer(Duration(milliseconds: dur), () {
      toast.show = false;
      stChanged();
    });
    stChanged();
  }

  void tip(String text, [String theme = 'default']) => stToast(text, theme);


  // 以下字段集中声明在 AppState，供各 extension 分片共享
  /// 手机联动服务是否运行中（电脑模式开启期间常驻，关闭二维码窗口不会停止）
  bool phoneSyncActive = false;

  /// 手机联动服务最近一次启动失败的原因（供二维码弹层展示与重试）
  String? phoneSyncError;

  phoneSync.PhoneSyncServer? stPhoneSyncServer;
  Future<void>? stPhoneSyncStartingFuture;

  /// 定点手机联动的临时接收回调栈：按调用顺序入栈，服务器分发时取栈顶。
  /// 用栈而不是单一字段，避免两个流程同时开着窗口时后开的被先关的 finally 清掉。
  final List<void Function(phoneSync.PhoneSyncItem)> stPhoneSyncItemStack = [];
  final List<void Function(String id, String key)> stPhoneSyncDeleteStack = [];

  /// 仅测试注入：替换真实局域网服务器，便于验证常驻启停与关闭弹层不断连
  phoneSync.PhoneSyncServer Function()? debugPhoneSyncServerFactory;
  static const stTabOrder = ['correct', 'home', 'ask', 'mine'];
  /// 每个 Tab 独立保存页面栈，切走再切回时不丢失子页进度
  final Map<String, List<NavSnap>> stTabNavStacks = <String, List<NavSnap>>{};
  /// 收藏的 HTML 交互演示（按 id 自增，保证同一时刻多次收藏不冲突）
  int stFavSeq = 0;
  /// 最近一次自动备份的文件信息
  String autoBackupLabel = '';
  String autoBackupPath = '';
  bool autoBackupBusy = false;
  /// AI 调用 DeveloperMode 工具时自增，由壳层监听后弹出「开发者选项」开关确认框。
  /// 只负责弹框请求，绝不在此处直接改变 devMode。
  int devModePromptSeq = 0;



  /// 明文 HTTP 且不是本机 / 局域网地址：API Key 会以明文传输，需要提示风险
  static bool isInsecureUrl(String url) {
    final u = url.trim().toLowerCase();
    if (!u.startsWith('http://')) return false;
    final host = Uri.tryParse(u)?.host ?? '';
    if (host.isEmpty) return false;
    const localHosts = {'localhost', '127.0.0.1', '::1', '0.0.0.0', '10.0.2.2'};
    return !localHosts.contains(host);
  }
}
