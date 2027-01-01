import 'dart:async';
import '../state.dart';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../engine.dart';
import '../models.dart';
import '../native.dart';
import '../speech.dart';

extension StateMemoryActions on AppState {
  /* ---------------- 学习记忆 ---------------- */
  String stDateKey(DateTime d) {
    String p(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${p(d.month)}-${p(d.day)}';
  }

  String get stTodayKey => stDateKey(DateTime.now());

  void stRepairStreak() {
    if (memory.lastDate.isEmpty) {
      memory.days = 0;
      return;
    }
    final today = stTodayKey;
    final y = DateTime.now().subtract(const Duration(days: 1));
    if (memory.lastDate != today && memory.lastDate != stDateKey(y))
      memory.days = 0;
  }

  void stTouchStudy() {
    final today = stTodayKey;
    if (memory.lastDate == today) return;
    if (memory.lastDate.isNotEmpty) {
      final y = DateTime.now().subtract(const Duration(days: 1));
      memory.days = memory.lastDate == stDateKey(y) ? memory.days + 1 : 1;
    } else {
      memory.days = 1;
    }
    memory.lastDate = today;
    stSaveAll();
  }

  /// 标记薄弱知识点。ratio 为本次得分率：得分越低，掌握度下调越多。
  void stMarkWeak(String kp, {double ratio = 0}) {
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
    stSaveAll();
  }

  /// 练习有进步：提升掌握度并记录一次做对。
  void stMarkProgress(String kp, {double delta = 0.3}) {
    final k = kp.trim();
    if (k.isEmpty) return;
    final p = memory.points.where((x) => x.kp == k).firstOrNull;
    if (p == null) return;
    p.mastery = (p.mastery + delta).clamp(0.0, 1.0);
    p.solved += 1;
    p.lastAt = DateTime.now().toIso8601String();
    stSaveAll();
  }

  /// 批改完成后更新掌握度：优先用模型给出的 weakPoints，
  /// 否则回退到「错因标题 ∩ 考查知识点」，宁可不标也不乱标。
  void stApplyWeakPoints(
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
      stMarkWeak(k, ratio: ratio);
    }
  }

  String stFmtTime(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    String p(int n) => n.toString().padLeft(2, '0');
    return '${p(d.month)}-${p(d.day)} ${d.hour}:${p(d.minute)}';
  }

  String fmtTime(String iso) => stFmtTime(iso);

  /* ---------------- 通用操作：复制 / 分享 / 语音 ---------------- */
  Future<void> copyText(String text, [String? okMsg]) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      stToast(okMsg ?? '已复制', 'success');
    } catch (_) {
      stToast('复制失败', 'warning');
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
    if (m.reportTool != null) parts.add(stReportPlainText(m.reportTool!));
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

  String stReportPlainText(ReportToolArgs r) {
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
      stToast('仅支持App', 'warning');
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
    stChanged();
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
    stVoiceBase = target == 'ask'
        ? ask.input
        : (target == 'tutor' ? single.input : '');
    stVoiceCancelRect = cancelRect;
    stVoiceDoneRect = doneRect;
    voice
      ..phase = 'recording'
      ..holding = true
      ..choice = stVoiceChoiceAt(pointer)
      ..preview = '';
    HapticFeedback.lightImpact();
    Speech.start();
    stChanged();
  }

  /// 按手指落点判定动作：落在「取消」按钮上为取消，落在「完成」按钮或其他位置为完成。
  String stVoiceChoiceAt(Offset pointer) {
    if (stVoiceCancelRect.inflate(8).contains(pointer)) return 'cancel';
    if (stVoiceDoneRect.inflate(8).contains(pointer)) return 'done';
    return 'done';
  }

  /// 手指按住期间移动：按当前位置高亮对应的「取消 / 完成」
  void moveVoice(Offset pointer) {
    if (!voice.active || !voice.holding) return;
    final next = stVoiceChoiceAt(pointer);
    if (next != voice.choice) {
      voice.choice = next;
      HapticFeedback.selectionClick();
      stChanged();
    }
  }

  /// 松手：判定落点——落在「取消」上直接放弃；落在「完成」上结束收音并等待识别结果
  void endVoice(Offset pointer) {
    if (!voice.active || !voice.holding) return;
    voice.choice = stVoiceChoiceAt(pointer);
    if (voice.choice != 'done') {
      cancelVoice();
      return;
    }
    voice
      ..holding = false
      ..phase = 'recognizing';
    stChanged();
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
    stChanged();
  }

  void stOnSpeech(String type, String text) {
    if (!voice.active) return;
    final target = voice.target;
    if (type == 'partial' || type == 'result') {
      // 录满 30 秒时引擎会自行结束收音并返回结果，此时手指可能还按着：
      // 收到最终结果即进入收尾，不再等待松手。
      if (type == 'result' && voice.holding) voice.holding = false;
      final prefix = stVoiceBase.isNotEmpty
          ? (stVoiceBase.trim().isNotEmpty ? '$stVoiceBase，' : stVoiceBase)
          : '';
      final full = prefix + text;
      if (target == 'ask') {
        ask.input = full;
      } else if (target == 'tutor') {
        single.input = full;
      } else {
        voice.preview = full;
      }
      stChanged();
    } else if (type == 'error') {
      if (text.isNotEmpty) stToast(text, 'warning');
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
        stToast('已识别题目', 'success');
      } else {
        stChanged();
      }
    }
  }

}
