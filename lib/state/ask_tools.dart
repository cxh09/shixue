import '../safe_log.dart';
import '../state.dart';
import 'dart:convert';


import '../llm.dart';
import '../models.dart';
import '../plot.dart';

extension StateAskTools on AppState {
  void stApplyReport(ChatMsg m, ReportToolArgs r) {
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
    if (m.text == '正在思考…' || stIsAskPlaceholder(m.text)) m.text = '';
    m.pending = false;
    m.thinking = false;
    m.typing = true;
    m.toolStatus = '';
  }

  /// 记录 ask_for_upload 上传请求
  void stApplyUploadRequest(ChatMsg m, UploadRequest req) {
    m.uploadRequest = req;
    if (m.uploadAnswer.trim().isEmpty) askUploadTarget = m;
    if (m.text == '正在思考…' || stIsAskPlaceholder(m.text)) m.text = '';
    m.pending = false;
    m.thinking = false;
    m.typing = true;
    m.toolStatus = '';
  }

  /// 处理 LLM 工具事件（Show / Modify / AskForUpload / ShowReport / Memory）
  /// - Show：把上一条 AI 消息的正文/卡片/函数图像/交互演示/提问/报告按参数再展示一遍，不重新生成；
  /// - Modify：就地修改上一条 AI 消息的某些字段；若上一轮只有 Show（内容属于更早的一条），则新建消息承载修改结果；
  /// - AskForUpload / ShowReport：由对应回调处理，这里只记录调试事件
  void stApplyLlmTool(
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
      final shown = stBuildShownMsg(lastAi, ev.arguments);
      if (shown == null) return;
      if (stIsAskPlaceholder(current.text) || current.text == '正在展示上一条内容…')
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
        final fresh = stBuildShownMsg(lastAi, '{}');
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
      stApplyModifyFields(target, fields);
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
  ChatMsg? stBuildShownMsg(ChatMsg? prev, String raw) {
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
  void stApplyModifyFields(ChatMsg target, Map fields) {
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
        stToast('AI回复中', 'warning');
        return;
      }
      m.askAnswer = a;
      sendAsk(a);
      return;
    }
    if (single.chat.contains(m)) {
      if (single.thinking) {
        stToast('AI回复中', 'warning');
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
      stToast(v == 'up' ? '感谢反馈' : '已记录', 'success');
    } else {
      stToast('已取消');
    }
  }

  void setMsgFeedback(ChatMsg m, String v) {
    m.feedback = m.feedback == v ? '' : v;
    if (m.feedback.isNotEmpty) {
      stToast(v == 'up' ? '感谢反馈' : '已记录', 'success');
    } else {
      stToast('已取消');
    }
    if (tab == 'correct') {
      syncCurrentHistory();
    } else if (tab == 'ask') {
      stSaveAll();
    }
    stChanged();
  }

}
