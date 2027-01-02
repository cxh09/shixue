import 'dart:async';
import '../safe_log.dart';
import '../state.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../engine.dart';
import '../ime/ime_engine.dart';
import '../learn_core/learn_mistakes.dart';
import '../llm.dart';
import '../models.dart';
import '../pricing.dart';
import '../store.dart';
import '../theme.dart';

extension StateUiSettings on AppState {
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
      stChanged();
      try {
        // 薄弱知识点：算法模型（知识点级掌握度）优先；没有模型数据时退回 AI 记忆
        final modelWeak = learnCore.dailyWeak();
        final weakForDaily = modelWeak.isNotEmpty ? modelWeak : memory.weak;
        daily.ai = await Llm.daily(settings, weakForDaily, dailyPool());
        stToast('已生成新题', 'success');
      } catch (e) {
        daily.ai = null;
        stToast('已用本地题库', 'warning');
      }
      daily.loading = false;
      await stSaveAll();
      stChanged();
      return;
    }
    stToast('已用本地题库', 'warning');
    daily.ai = null;
    await stSaveAll();
    stChanged();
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
    if (name == 'data') stRefreshStats();
    if (name == 'device') stRefreshDevice();
    stArmTimer?.cancel();
    clearArmed = false;
    drawerOpen = false;
    if (sheet.isNotEmpty && sheet != name) sheetBack.add(sheet);
    sheet = name;
    stChanged();
  }

  void closeSheet() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (sheet == 'scan') scanRaw = '';
    stArmTimer?.cancel();
    clearArmed = false;
    if (sheetBack.isNotEmpty) {
      sheet = sheetBack.removeLast();
    } else {
      sheet = '';
    }
    stChanged();
  }

  void openSettings() => openSheet('settings');
  void openAppearance() => openSheet('appearance');

  /// 提交一条帮助与反馈记录（本地保存，方便用户回看）
  void submitFeedback(String text) {
    final t = text.trim();
    if (t.isEmpty) {
      stToast('请先填写反馈内容', 'warning');
      return;
    }
    final now = DateTime.now();
    final time =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}';
    feedbacks.insert(0, {'text': t, 'time': time});
    if (feedbacks.length > AppState.stKFeedbackMax) {
      feedbacks = feedbacks.take(AppState.stKFeedbackMax).toList();
    }
    stToast('反馈已提交，感谢你的反馈', 'success');
    stChanged();
    stSaveAll();
  }

  void clearFeedbacks() {
    if (feedbacks.isEmpty) return;
    feedbacks.clear();
    stToast('已清空反馈记录', 'success');
    stChanged();
    stSaveAll();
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
    if (scanHistoryItems.length > AppState.stKScanHistoryMax) {
      scanHistoryItems.removeRange(AppState.stKScanHistoryMax, scanHistoryItems.length);
    }
    stSaveAll();
    stChanged();
  }

  void clearScan() {
    if (scanRaw.isEmpty) return;
    scanRaw = '';
    stChanged();
  }

  /// 从历史记录点选一条，重新作为当前扫码结果显示
  void pickScanHistory(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return;
    scanRaw = t;
    stChanged();
  }

  /// 移除一条历史（长按删除）
  void removeScanHistory(String raw) {
    if (scanHistoryItems.remove(raw)) {
      stSaveAll();
      stChanged();
    }
  }

  void clearScanHistory() {
    if (scanHistoryItems.isEmpty) return;
    scanHistoryItems = <String>[];
    stSaveAll();
    stChanged();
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
      stToast('不是网页链接');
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
    stToast('已带入输入框', 'success');
  }


  void saveSettings() {
    final s = settingsDraft;
    if (s.llmBaseUrl.trim().isEmpty) {
      stToast('请填写地址', 'warning');
      return;
    }
    if (s.llmKey.trim().isEmpty) {
      stToast('请填写Key', 'warning');
      return;
    }
    if (s.llmModel.trim().isEmpty) {
      stToast('请填模型名', 'warning');
      return;
    }
    final insecure = AppState.isInsecureUrl(s.llmBaseUrl);
    settings = Settings.fromJson(s.toJson());
    stApplyRuntimeModes();
    stSaveAll();
    stRefreshStats();
    closeSheet();
    if (insecure) {
      stToast('已保存，但明文 HTTP 仅允许本机回环地址，其余地址会被系统拦截', 'warning');
    } else {
      stToast('已保存', 'success');
    }
  }

  /// 保存 Token 单价（从「Token 单价」设置页调用）
  void saveTokenPrices() {
    stSaveAll();
    closeSheet();
    stToast('已保存单价', 'success');
  }

  void setTheme(String theme) {
    final next = (theme == 'light' || theme == 'system') ? theme : 'dark';
    if (settings.theme == next) return;
    settings.theme = next;
    C.setDark(isDark);
    stSaveAll();
    stChanged();
    stToast(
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
    stSaveAll();
    stChanged();
    stToast(on ? '已使用内置字体' : '已使用系统字体', 'success');
  }

  /// 界面字号倍率：只接受约定档位，立即生效并持久化。
  void setFontScale(double scale) {
    final next = normalizeFontScale(scale);
    if (settings.fontScale == next) return;
    settings.fontScale = next;
    stSaveAll();
    stChanged();
    stToast('字号已调为${fontScaleLabel(next)}', 'success');
  }

  /* ---------------- 内置输入法 ---------------- */
  void setImeEnabled(bool on) {
    if (settings.imeEnabled == on) return;
    settings.imeEnabled = on;
    ime.setEnabled(on);
    // 关闭内置输入法后释放词库 Isolate，避免十几 MB 解码词库常驻内存
    if (!on) ImeEngine.instance.release();
    stSaveAll();
    stChanged();
    stToast(on ? '输入法已开' : '输入法已关', 'success');
  }

  void setImeLayout(String layout) {
    final next = layout == 't9' ? 't9' : 'qwerty';
    if (settings.imeLayout == next) return;
    settings.imeLayout = next;
    ime.setLayout(next);
    stSaveAll();
    stChanged();
  }

  /* ---------------- 开发者选项 ---------------- */
  void stOnLlmLog(LlmLog log) {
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
    if (sheet.startsWith('dev')) stChanged();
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
      stToast('开发者已开启', 'default');
      return false;
    }
    stVersionTaps++;
    if (stVersionTaps >= 7) {
      stVersionTaps = 0;
      return true;
    } else if (stVersionTaps >= 4) {
      stToast('还需点击${7 - stVersionTaps}次', 'default');
    }
    return false;
  }

  /* ---------------- 每日页：错题本开关 ---------------- */
  void openMistakes() {
    dailySub = 'mistakes';
    stChanged();
  }

  void closeMistakes() {
    dailySub = 'rec';
    stChanged();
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
      stToast('已在错题本中', 'warning');
      return false;
    }
    final now = stNowIso();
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
    final entry = MistakeEntry(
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
      dueAt: DateTime.now().millisecondsSinceEpoch,
    );
    mistakes.insert(0, entry);
    if (mistakes.length > 120) mistakes.removeLast();
    // 学习分析核心：错题也作为一条“错”的观测（按知识点名字推断学科）
    try {
      learnCore.ingestMistake(
        knowledge: entry.knowledge,
        weakPoint: entry.weakPoint,
        ratio: entry.fullScore > 0 ? entry.score / entry.fullScore : 0.0,
        id: entry.id,
        atMs: DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}
    stSaveAll();
    stChanged();
    stToast('已存入错题本', 'success');
    return true;
  }

  void saveMistakesBatch(List<ReportItem> items, {String? fromId}) {
    var n = 0;
    for (final it in items) {
      if (saveMistake(it, fromId: fromId)) n++;
      if (mistakes.length >= 120) break;
    }
    if (n > 0) stToast('已存入错题本 $n 题', 'success');
  }

  void removeMistake(MistakeEntry e) {
    mistakes.removeWhere((x) => x.id == e.id);
    stSaveAll();
    stChanged();
    stToast('已移出错题本');
  }

  /// 错题重做：把错题题干带入单题批改表单
  void redoMistake(MistakeEntry e) {
    stToast('请写下你的新作答后批改', 'default');
    practiceMistake(e);
  }

  /// 错题重做：带上答案区（学生作答）空着，先讲题
  void practiceMistake(MistakeEntry e) {
    stFillSingleWithStem(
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
    m.lastReviewAt = stNowIso();
    // 间隔复习（SM-2 简化版）：对 → 间隔×熟练度，错 → 10 分钟后再来
    final s = reviewSchedule(
      ReviewSchedule(
        interval: m.interval,
        ease: m.ease,
        dueAtMs: m.dueAt,
        correctStreak: m.correctStreak,
      ),
      correct,
      DateTime.now().millisecondsSinceEpoch,
    );
    m.interval = s.interval;
    m.ease = s.ease;
    m.dueAt = s.dueAtMs;
    m.correctStreak = s.correctStreak;
    stSaveAll();
    stChanged();
    stToast(correct ? '已记录：这次做对了' : '已记录：再练一次', 'success');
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


  void requestDevModePrompt() {
    devModePromptSeq++;
    stChanged();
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
    stVersionTaps = 0;
    stSaveAll();
    stChanged();
    stToast(next ? '开发者已开启' : '开发者已关闭', next ? 'success' : 'default');
  }

  void toggleDevFps() => setDevFps(!settings.devFps);

  /// 显式设置性能浮窗紧凑模式（开发者选项中切换，立即生效并持久化）
  void setDevPerfCompact(bool on) {
    if (settings.devPerfCompact == on) return;
    settings.devPerfCompact = on;
    stSaveAll();
    stChanged();
  }

  /// 显式设置性能浮层开关（供选择面板调用）
  void setDevFps(bool on) {
    if (settings.devFps == on) return;
    settings.devFps = on;
    stSaveAll();
    stChanged();
    stToast(on ? '浮层已开启' : '浮层已关闭', 'success');
  }

  /// 显式设置演示模式开关（供开发者选项调用）
  void setDemoMode(bool on) {
    if (settings.demoMode == on) return;
    settings.demoMode = on;
    stSaveAll();
    stChanged();
    stToast(on ? '演示已开启' : '演示已关闭', on ? 'success' : 'default');
  }

  /// 应用运行时开关：主题明暗、性能模式（毛玻璃模糊）与强制横屏方向。
  void stApplyRuntimeModes() {
    C.setDark(isDark);
    C.setPerfMode(settings.perfMode);
    C.forceLandscape = settings.forceLandscape;
    C.forcePortrait = settings.forcePortrait;
    stApplyOrientation();
    // 电脑模式开启时默认拉起手机联动常驻服务；关闭或重置设置时停止
    stSyncPhoneSyncService();
  }

  /// 同步屏幕方向：强制竖屏 / 强制横屏二选一锁定，都关闭时跟随传感器旋转。
  void stApplyOrientation() {
    if (settings.forcePortrait) {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]).catchError((_) {});
    } else if (settings.forceLandscape) {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]).catchError((_) {});
    } else {
      SystemChrome.setPreferredOrientations(const []).catchError((_) {});
    }
  }

  /// 显式设置强制横屏（开发者选项中切换，立即生效并持久化）；与强制竖屏互斥
  void setForceLandscape(bool on) {
    if (settings.forceLandscape == on && !(on && settings.forcePortrait)) {
      return;
    }
    settings.forceLandscape = on;
    if (on) {
      settings.forcePortrait = false;
      C.forcePortrait = false;
    }
    C.forceLandscape = on;
    stApplyOrientation();
    stSaveAll();
    stChanged();
    stToast(on ? '已强制横屏' : '已恢复自动旋转', 'success');
  }

  /// 显式设置强制竖屏（开发者选项中切换，立即生效并持久化）；与强制横屏互斥
  void setForcePortrait(bool on) {
    if (settings.forcePortrait == on && !(on && settings.forceLandscape)) {
      return;
    }
    settings.forcePortrait = on;
    if (on) {
      settings.forceLandscape = false;
      C.forceLandscape = false;
    }
    C.forcePortrait = on;
    stApplyOrientation();
    stSaveAll();
    stChanged();
    stToast(on ? '已强制竖屏' : '已恢复自动旋转', 'success');
  }

  /// 显式设置性能模式（开发者选项中切换）：关闭毛玻璃高斯模糊等重特效
  void setPerfMode(bool on) {
    if (settings.perfMode == on) return;
    settings.perfMode = on;
    C.setPerfMode(on);
    stSaveAll();
    stChanged();
    stToast(on ? '性能模式已开启' : '性能模式已关闭', 'success');
  }

  /// 显式设置电脑模式开关（开发者选项中切换，立即生效并持久化）。
  /// 开启后：隐藏拍摄、提供「手机联动」扫码入口，侧边栏出现「手机联动」，
  /// 并默认开启手机联动常驻服务（关闭二维码窗口不会断开连接）。
  void setPcMode(bool on) {
    if (settings.pcMode == on) return;
    settings.pcMode = on;
    stSaveAll();
    stSyncPhoneSyncService();
    stChanged();
    stToast(on ? '电脑模式已开启' : '电脑模式已关闭', on ? 'success' : 'default');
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
      stToast('暂无日志');
      return;
    }
    devLogs.clear();
    devSelectedLogId = '';
    stChanged();
    stToast('日志已清空', 'success');
  }

  void copyDevLog([String? id]) {
    final log =
        devLog(id ?? devSelectedLogId) ??
        (devLogs.isEmpty ? null : devLogs.first);
    if (log == null) {
      stToast('暂无日志');
      return;
    }
    copyText(log.fullText, '已复制');
  }

  void copyAllDevLogs() {
    if (devLogs.isEmpty) {
      stToast('暂无日志');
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
    stChanged();
    try {
      final raw = await AppStore.pickImage('gallery');
      if (raw == null) return;
      profileDraft.avatar = await stCompressAvatar(raw);
    } catch (_) {
      stToast('头像读取失败，请重试', 'error');
    } finally {
      profileAvatarBusy = false;
      stChanged();
    }
  }

  void clearProfileAvatar() {
    profileDraft.avatar = '';
    stChanged();
  }

  void saveProfile() {
    final name = profileDraft.name.trim();
    if (name.isEmpty) {
      stToast('请填用户名', 'warning');
      return;
    }
    profile = Profile(
      name: name.length > 16 ? name.substring(0, 16) : name,
      avatar: profileDraft.avatar.trim(),
    );
    stSaveAll();
    closeSheet();
    stToast('已保存', 'success');
  }

  /// 头像压缩：最长边 512、PNG，避免把大图 base64 存进本地数据
  Future<String> stCompressAvatar(String dataUrl) async {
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
      stToast('请填写地址', 'warning');
      return;
    }
    if (key.isEmpty) {
      stToast('请填写Key', 'warning');
      return;
    }
    llmTest = LlmTestState()
      ..loading = true
      ..message = '正在测试连接…';
    stChanged();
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
      stChanged();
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
    stChanged();
  }

  void pickModel(String id) {
    settingsDraft.llmModel = id;
    stToast('已选模型', 'success');
    stChanged();
  }

}
