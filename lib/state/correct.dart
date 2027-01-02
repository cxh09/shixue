import 'dart:async';
import '../state.dart';


import '../engine.dart';
import '../llm.dart';
import '../models.dart';
import '../plot.dart';

extension StateCorrect on AppState {
  /* ---------------- 单题批改 ---------------- */
  void resetSingle() {
    stClearTyping();
    stSingleCancel?.cancel();
    stSingleCancel = null;
    stTutorCancel?.cancel();
    stTutorCancel = null;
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
    stStopPulse();
  }

  void cancelSingle() {
    if (!single.loading) return;
    stSingleCancel?.cancel();
    stSingleCancel = null;
    single.loading = false;
    stStopPulse();
    stToast('已取消批改');
    stChanged();
  }

  Future<void> runSingle() async {
    if (single.loading) return;
    ime.commitPending();
    single.inputError = '';
    single.requestError = '';
    final formSnap = single.form.copy();
    if (formSnap.question.trim().isEmpty && formSnap.qImg.isEmpty) {
      stToast('请填写题目', 'warning');
      return;
    }
    if (formSnap.answer.trim().isEmpty && formSnap.aImg.isEmpty) {
      stToast('请填写作答', 'warning');
      return;
    }
    final token = LlmCancelToken();
    stSingleCancel = token;
    single.loading = true;
    stStartPulse();
    stChanged();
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
        return stHandleInvalidSingle(e.message, token);
      } catch (e) {
        if (token.isCancelled) return;
        if (demoMode && !isInterrupted(e)) {
          offlineMsg = '大模型调用失败：${errText(e)}。已回退为本地示例结果。';
        } else {
          requestError = '大模型调用失败：${errText(e)}';
        }
      }
    }
    if (token.isCancelled || !identical(stSingleCancel, token)) return;
    if (report == null && requestError == null) {
      await Future.delayed(const Duration(milliseconds: 400));
      if (token.isCancelled || !identical(stSingleCancel, token)) return;
      report = mockSingleReport(formSnap);
    }
    stSingleCancel = null;
    if (report == null) {
      // 未开启演示模式：不生成示例报告，直接报错并停留在输入页
      single.loading = false;
      stStopPulse();
      single.report = null;
      single.requestError = requestError ?? '批改失败，请稍后重试';
      stToast('批改失败', 'error');
      stChanged();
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
      stTouchStudy();
      stApplyWeakPoints(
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
      // 学习分析核心：把这次批改转成知识点观测（与历史回填共用 itemId，幂等）
      try {
        learnCore.ingestReport(
          knowledge: report.knowledge,
          weakPoints: report.weakPoints,
          ratio: report.ratio,
          id: 'hist:${entry.id}',
          atMs: DateTime.tryParse(entry.time)?.millisecondsSinceEpoch,
        );
        await stSaveAll();
      } catch (_) {}
      if (formSnap.originId != null && report.ratio >= 0.3) {
        stMarkProgress(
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
    stStopPulse();
    correctMode = 'single';
    stPushSnap();
    correctView = 'report';
    if (offline) {
      stToast('已用示例结果', 'warning');
    } else {
      stToast('批改完成', 'success');
    }
  }

  /// AI 明确反馈上传内容无法识别：保留说明、回到输入页，绝不生成假报告或写入历史。
  void stHandleInvalidSingle(String msg, LlmCancelToken token) {
    if (!identical(stSingleCancel, token)) return;
    stSingleCancel = null;
    single.loading = false;
    stStopPulse();
    single.inputError = msg.trim().isEmpty
        ? '无法辨认上传的内容，请重新上传清晰的题目与作答照片。'
        : msg.trim();
    single.report = null;
    single.chat = [];
    correctView = 'input';
    stToast('无法识别内容', 'warning');
    stChanged();
  }

  /* ---------------- 整卷批改 ---------------- */
  void cancelExam() {
    if (!exam.loading) return;
    stExamCancel?.cancel();
    stExamCancel = null;
    exam.loading = false;
    stStopPulse();
    stToast('已取消批改');
    stChanged();
  }

  Future<void> runExam() async {
    if (exam.loading) return;
    ime.commitPending();
    exam.inputError = '';
    exam.requestError = '';
    final f = exam.form;
    if (f.answers.trim().isEmpty && f.pageImages.isEmpty) {
      stToast('请填写作答', 'warning');
      return;
    }
    if (f.rubric.trim().isEmpty) {
      stToast('请填写标准', 'warning');
      return;
    }
    final formSnap = ExamForm(
      answers: f.answers,
      rubric: f.rubric,
      pageImages: List<String>.from(f.pageImages),
    );
    final token = LlmCancelToken();
    stExamCancel = token;
    exam.loading = true;
    stStartPulse();
    stChanged();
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
        return stHandleInvalidExam(e.message, token);
      } catch (e) {
        if (token.isCancelled) return;
        if (demoMode && !isInterrupted(e)) {
          offlineMsg = '大模型调用失败：${errText(e)}。已回退为本地示例结果。';
        } else {
          requestError = '大模型调用失败：${errText(e)}';
        }
      }
    }
    if (token.isCancelled || !identical(stExamCancel, token)) return;
    if (report == null && requestError == null) {
      await Future.delayed(const Duration(milliseconds: 900));
      if (token.isCancelled || !identical(stExamCancel, token)) return;
      report = defaultExamReport();
    }
    stExamCancel = null;
    if (report == null) {
      // 未开启演示模式：不生成示例报告，直接报错并停留在输入页
      exam.loading = false;
      stStopPulse();
      exam.report = null;
      exam.requestError = requestError ?? '整卷批改失败，请稍后重试';
      stToast('批改失败', 'error');
      stChanged();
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
    stStopPulse();
    if (!offline) {
      memory.checked += report.count > 0 ? report.count : 1;
      stTouchStudy();
      for (final c in report.causes.take(2)) {
        stMarkWeak(c.name, ratio: 1 - report.rate / 100);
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
    stPushSnap();
    correctView = 'report';
    if (offline) {
      stToast('已用示例结果', 'warning');
    } else {
      stToast('批改完成', 'success');
    }
  }

  /// AI 明确反馈整卷内容无法识别：保留说明、回到输入页，绝不生成假报告或写入历史。
  void stHandleInvalidExam(String msg, LlmCancelToken token) {
    if (!identical(stExamCancel, token)) return;
    stExamCancel = null;
    exam.loading = false;
    stStopPulse();
    exam.inputError = msg.trim().isEmpty
        ? '无法辨认上传的作答内容，请重新填写或重新上传。'
        : msg.trim();
    exam.report = null;
    correctView = 'input';
    stToast('无法识别内容', 'warning');
    stChanged();
  }

  void practiceExamAdvice() {
    dailySub = 'rec';
    tab = 'home';
    tabDir = 1;
    stResetNav();
    stChanged();
    stToast('已返回推荐');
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
    stPushSnap();
    correctView = 'tutor';
    stChanged();
  }

  Future<void> askTutor([String? preset]) async {
    ime.commitPending();
    if (single.thinking) {
      stToast('AI回复中', 'warning');
      return;
    }
    final text = (preset ?? single.input).trim();
    if (text.isEmpty) {
      stToast('请输入问题', 'warning');
      return;
    }
    if (single.report == null) {
      stToast('暂无报告', 'warning');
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
    stChanged();
    final logSince = DateTime.now();
    final token = LlmCancelToken();
    stTutorCancel = token;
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
      stFinishReasoning(aiMsg);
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
            stStreamChanged();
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
            stStreamChanged();
          },
          onActivity: (activity) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            final hint = stActivityHint(activity);
            if (aiMsg.toolStatus == hint) return;
            final produced =
                (activity == 'render_html' && aiMsg.html.isNotEmpty) ||
                (activity == 'render_plot' && aiMsg.plot != null) ||
                (activity == 'ask_user' && aiMsg.askQuestion.trim().isNotEmpty);
            if (produced && aiMsg.toolStatus.isEmpty) return;
            aiMsg.toolStatus = hint;
            if (hint.isNotEmpty &&
                aiMsg.text.trim().isNotEmpty &&
                stIsAskPlaceholder(aiMsg.text)) {
              aiMsg.text = '';
            }
            stStreamChanged();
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
            stStreamChanged();
          },
          onCard: (card) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.typing = false;
            aiMsg.toolStatus = '';
            aiMsg.cards = [...aiMsg.cards, card];
            stStreamChanged();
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
            stStreamChanged();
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
            stStreamChanged();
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
            stStreamChanged();
          },
          onMemory: (args) => runMemoryTool(args),
          onReport: (r) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            stApplyReport(aiMsg, r);
          },
          onUploadRequest: (req) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            stApplyUploadRequest(aiMsg, req);
          },
          onDeveloperMode: () {
            if (!token.isCancelled) requestDevModePrompt();
          },
          onToolEvent: (ev) {
            if (token.isCancelled || !single.chat.contains(aiMsg)) return;
            stApplyLlmTool(single.chat, aiMsg, null, ev, lastAi: lastAi);
          },
          usageSink: usage,
        );
      } catch (e) {
        if (token.isCancelled) return;
        if (useDemo && !isInterrupted(e)) {
          fallbackNote = '大模型调用失败，以上为本地示例回复';
          stToast('已用示例回复', 'warning');
          res = MockReply(mockTutorReply(text, single.report), null);
        } else {
          errMsg = isInterrupted(e) ? '请求中断' : '请求失败';
        }
      }
    }
    if (identical(stTutorCancel, token)) {
      stTutorCancel = null;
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
      stToast(errMsg == '请求中断' ? '请求中断' : '请求失败', 'error');
      // 用户问题与错误提示一并落盘，重启后仍可看到失败原因
      syncCurrentHistory();
      stChanged();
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
    if (res.report != null) stApplyReport(aiMsg, res.report!);
    if (res.uploadRequest != null)
      stApplyUploadRequest(aiMsg, res.uploadRequest!);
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
      stChanged();
      syncCurrentHistory();
      return;
    }
    stChanged();
    Future.delayed(const Duration(milliseconds: 60), () {
      if (!single.chat.contains(aiMsg)) return;
      stTypeMessage(aiMsg, finalText, onDone: syncCurrentHistory);
    });
  }

  /// 停止正在生成的讲题回复：保留已输出内容，清理占位与未完成状态
  void stopTutor() {
    if (!single.thinking) return;
    stTutorCancel?.cancel();
    stTutorCancel = null;
    single.thinking = false;
    final m = single.chat.isNotEmpty && single.chat.last.role == 'ai'
        ? single.chat.last
        : null;
    if (m != null &&
        (m.pending ||
            m.typing ||
            m.reasoningActive ||
            stIsAskPlaceholder(m.text))) {
      final incompleteTool = m.typing;
      m.pending = false;
      m.thinking = false;
      m.typing = false;
      m.toolStatus = '';
      stFinishReasoning(m);
      if (incompleteTool) {
        m.html = '';
        m.htmlTitle = '';
        m.askQuestion = '';
        m.askOptions = [];
        m.plot = null;
      }
      if (stIsAskPlaceholder(m.text)) m.text = '';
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
    stChanged();
    stToast('已停止');
  }

  Future<void> endSession() async {
    if (single.summary != null || single.summarizing || single.report == null)
      return;
    final r = single.report!;
    single.summarizing = true;
    stChanged();
    SessionSummary? sum;
    if (settings.llmReady && single.chat.length > 1) {
      try {
        sum = await Llm.summary(settings, buildTutorContext(), single.chat);
      } catch (e) {
        stToast('摘要生成失败', 'warning');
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
    stToast('摘要已生成', 'success');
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
      stMarkProgress(kp, delta: 0.3);
      stToast('已记为掌握', 'success');
    } else {
      stMarkWeak(kp, ratio: r.ratio);
      stToast('已记为待巩固');
    }
    r.rated = true;
    syncCurrentHistory();
    stChanged();
  }

  void goHomeAfterSession() {
    correctView = 'report';
    dailySub = 'rec';
    tab = 'home';
    tabDir = 1;
    stResetNav();
    stChanged();
  }

  /// 点击底部「举一反三」后按需生成相似题（批改时不再一并生成）
  Future<void> generateSimilar() async {
    final r = single.report;
    if (r == null || single.similarLoading) return;
    single.similarLoading = true;
    stChanged();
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
        stToast(msg, 'error');
        stChanged();
        return;
      }
      got = mockSimilarList(r);
      if (err != null) {
        stToast('已用示例题', 'warning');
      } else if (!settings.llmReady) {
        stToast('未配置API', 'warning');
      }
    } else {
      stToast('已生成相似题', 'success');
    }
    r.similar = got;
    single.similarLoading = false;
    stPersistSingleReport(r);
    stChanged();
  }

  void stPersistSingleReport(SingleReport r) {
    if (currentId.isEmpty) return;
    final idx = history.indexWhere((h) => h.id == currentId);
    if (idx < 0) return;
    history[idx].report = r.toJson();
    stSaveAll();
  }

  void practiceSimilar(SimilarQuestion s) => stFillSingleWithStem(
    s.stem,
    '已填入题目',
    originId: s.stem,
    originKind: 'similar',
  );

  void practiceDaily(DailyQuestion q) =>
      stFillSingleWithStem(q.stem, '已填入题目', originId: q.id, originKind: 'daily');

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
      stFillSingleWithStem(
        '请针对薄弱知识点「$w」自编一道题，或直接在下方输入题目后作答。',
        '暂无该题',
        originId: 'weak-$w',
        originKind: 'weak',
      );
    }
  }

  void stFillSingleWithStem(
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
    stResetNav(NavSnap('correct', 'single', 'idle'));
    stToast(tipText, 'success');
  }

}
