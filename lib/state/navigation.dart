import 'dart:async';
import '../state.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../engine.dart';
import '../models.dart';

extension StateNavigation on AppState {
  /* ---------------- 页面导航（单 Activity 内的页面栈） ---------------- */

  NavSnap get stSnap => NavSnap(tab, correctMode, correctView);

  /// 把当前页面压栈，然后前进到下一页
  void stPushSnap([NavSnap? snap]) {
    final s = snap ?? stSnap;
    if (navStack.isEmpty || !navStack.last.same(s)) {
      navStack.add(s);
      if (navStack.length > 16) navStack.removeAt(0);
    }
    navBack = false;
    navSeq++;
  }

  /// 清空页面栈并回到根页面（栈里只保留 [root]）
  void stResetNav([NavSnap? root]) {
    navStack.clear();
    if (root != null) navStack.add(root);
    navBack = false;
    navSeq++;
  }


  void switchTab(String key) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (key == tab) return;
    stTabNavStacks[tab] = List<NavSnap>.from(navStack);
    navStack = stTabNavStacks.remove(key) ?? <NavSnap>[];
    if (key == 'correct' && correctView == 'tutor') {
      final has = correctMode == 'single'
          ? single.report != null
          : exam.report != null;
      correctView = has ? 'report' : 'idle';
    }
    final a = AppState.stTabOrder.indexOf(tab);
    final b = AppState.stTabOrder.indexOf(key);
    tabDir = b >= a ? 1 : -1;
    navBack = false;
    navSeq++;
    tab = key;
    stChanged();
  }

  void goCorrect(String mode) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!(tab == 'correct' && correctView == 'input' && correctMode == mode)) {
      stPushSnap();
    }
    correctMode = mode;
    correctView = 'input';
    tab = 'correct';
    stChanged();
  }

  void setCorrectMode(String mode) {
    if (correctMode == mode) return;
    correctMode = mode;
    correctView = 'input';
    navBack = false;
    navSeq++;
    stChanged();
  }

  void fillSampleForCurrent() {
    // 示例数据仅在开发者选项开启演示模式时可用
    if (!demoMode) {
      stToast('演示未开启', 'warning');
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
      stToast('示例已填入', 'success');
    } else {
      exam.form = ExamForm(
        answers: kSampleExam.answers,
        rubric: kSampleExam.rubric,
      );
      stToast('示例已填入', 'success');
    }
  }

  void resetCurrent() {
    if (correctMode == 'single') {
      resetSingle();
    } else {
      stExamCancel?.cancel();
      stExamCancel = null;
      exam.report = null;
      exam.loading = false;
      exam.form = ExamForm();
      exam.inputError = '';
      exam.requestError = '';
    }
    currentId = '';
    tab = 'correct';
    correctView = 'input';
    stResetNav(NavSnap('correct', correctMode, 'idle'));
    navBack = true;
    stChanged();
  }

  void backToIdle() {
    tab = 'correct';
    correctView = 'idle';
    stResetNav();
    navBack = true;
    stChanged();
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
    stChanged();
  }

  /// 返回上一页：先关弹层/抽屉/语音，再按页面栈逐层回退
  void goBack() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (sheet == 'scan' && scanRaw.isNotEmpty) {
      // 扫码页有结果时，返回键先收起结果回到取景，再按一次才退出扫码页
      scanRaw = '';
      stChanged();
      return;
    }
    if (sheet.isNotEmpty) {
      closeSheet();
      return;
    }
    if (drawerOpen) {
      drawerOpen = false;
      stChanged();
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
    } else if (tab != AppState.kRootTab) {
      stTabNavStacks[tab] = <NavSnap>[];
      tab = AppState.kRootTab;
      navStack = stTabNavStacks.remove(AppState.kRootTab) ?? <NavSnap>[];
      correctMode = 'single';
      correctView = 'idle';
    } else {
      return;
    }
    if (tab != prevTab) {
      final a = AppState.stTabOrder.indexOf(prevTab);
      final b = AppState.stTabOrder.indexOf(tab);
      tabDir = b < a ? -1 : 1;
    }
    navBack = true;
    navSeq++;
    stChanged();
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
    if (navStack.isNotEmpty || tab != AppState.kRootTab || correctView != 'idle') {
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
    stSaveAll();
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
    stSaveAll();
  }

  void openHistoryItem(HistoryEntry h) {
    drawerOpen = false;
    sheet = '';
    sheetBack.clear();
    stClearTyping();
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
    stResetNav(NavSnap('correct', correctMode, 'idle'));
    stChanged();
  }

  void deleteHistory(String id) {
    history.removeWhere((h) => h.id == id);
    stSaveAll();
    if (currentId == id) currentId = '';
    stToast('已删除');
  }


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
      stSaveAll();
      stToast('已取消收藏');
      return false;
    }
    final name = favoriteLabel(title);
    htmlFavs.insert(
      0,
      HtmlFavorite(
        // 微秒时间戳 + 自增序号，避免同一时刻连续收藏出现重复 id
        id: '${DateTime.now().microsecondsSinceEpoch}-${stFavSeq++}',
        title: name,
        html: code,
        createdAt: DateTime.now().toIso8601String(),
      ),
    );
    stSaveAll();
    stToast('已收藏');
    return true;
  }

  void removeHtmlFav(String id) {
    final i = htmlFavs.indexWhere((f) => f.id == id);
    if (i < 0) return;
    htmlFavs.removeAt(i);
    stSaveAll();
    stToast('已移除收藏');
  }

  /// 收藏标题为空时统一显示默认名
  String favoriteLabel(String title) {
    final t = title.trim();
    return t.isEmpty ? 'HTML 交互演示' : t;
  }

  void stClearTyping() {
    for (final t in stTypingTimers) {
      t.cancel();
    }
    stTypingTimers.clear();
  }

  void stTypeMessage(ChatMsg msg, String full, {VoidCallback? onDone}) {
    // 消息里有报告卡/上传卡等结构化内容时，正文直接整段显示（避免打字动画把卡片状态搅乱）
    // 长答案同样直接整段显示，避免用户等待逐字动画
    if (full.length > 600 ||
        msg.reportTool != null ||
        msg.uploadRequest != null) {
      msg.text = full;
      msg.typing = false;
      msg.pending = false;
      stChanged();
      onDone?.call();
      return;
    }
    msg.text = '';
    msg.typing = true;
    stChanged();
    final runes = full.runes.toList();
    // 40ms 一步（25fps，与流式输出节流保持同一节奏），既顺滑又不会把帧预算打满；
    // 用 String.fromCharCodes 直接按码点切片，避免每步 sublist + join 反复复制列表和字符串。
    final step = math.max(1, (runes.length / 240).ceil());
    var i = 0;
    late Timer timer;
    timer = Timer.periodic(const Duration(milliseconds: 40), (t) {
      i = math.min(runes.length, i + step);
      msg.text = String.fromCharCodes(runes, 0, i);
      stStreamChanged();
      if (i >= runes.length) {
        t.cancel();
        stTypingTimers.remove(timer);
        msg.typing = false;
        msg.pending = false;
        stChanged();
        onDone?.call();
      }
    });
    stTypingTimers.add(timer);
  }

}
