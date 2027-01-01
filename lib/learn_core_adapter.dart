// 学习分析核心 ↔ 拾学 AI 的适配层（纯 Dart，无 Flutter 依赖）
//
// 把批改报告 / 错题本条目转成算法观测：
//   - 知识点名字（AI 自由文本）→ 图谱节点（精确 / 包含匹配）
//   - 得分率 / 薄弱点 → 每个知识点一次对错观测
// 以及把模型结果拼成界面可直接用的总结 / 薄弱点 / 每日建议。
import 'learn_core/learn_core.dart';

/// 学科名 → 学科 id（与 assets/learn_core/subjects.json 对应）。
const Map<String, String> kSubjectNameToId = {
  '数学': 'math-m',
  '物理': 'physics-m',
  '化学': 'chemistry-m',
  '生物': 'biology-m',
};

String? subjectIdByName(String? name) {
  final n = (name ?? '').trim();
  if (n.isEmpty) return null;
  if (kSubjectNameToId.containsKey(n)) return kSubjectNameToId[n];
  for (final e in kSubjectNameToId.entries) {
    if (n.contains(e.key)) return e.value;
  }
  return null;
}

/// 知识点名字是否命中薄弱点列表（精确或包含；AI 写法常有出入）。
bool weakNameHits(String kp, List<String> weak) {
  final k = kp.trim();
  if (k.isEmpty) return false;
  for (final w in weak) {
    final n = w.trim();
    if (n.isEmpty) continue;
    if (k == n || k.contains(n) || n.contains(k)) return true;
  }
  return false;
}

/// 一条单题/整卷题目的批改结果（与 Flutter 模型解耦）。
class ReportInput {
  final String? subject; // 可选：'数学' 等；不填则按知识点名字推断
  final List<String> knowledge;
  final List<String> weakPoints;
  final double ratio; // 得分率 0–1
  final String? id;
  final int? atMs;
  const ReportInput({
    this.subject,
    this.knowledge = const [],
    this.weakPoints = const [],
    required this.ratio,
    this.id,
    this.atMs,
  });
}

/// 一条错题本条目（存入错题本时调用一次）。
class MistakeInput {
  final String knowledge;
  final String weakPoint;
  final double ratio;
  final String? id;
  final int? atMs;
  const MistakeInput({
    this.knowledge = '',
    this.weakPoint = '',
    this.ratio = 0,
    this.id,
    this.atMs,
  });
}

class IngestResult {
  final String subjectId;
  final Observation observation;
  const IngestResult(this.subjectId, this.observation);
}

List<String> splitKpNames(String raw) {
  return raw
      .split(RegExp(r'[、,，;；/|]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
}

/// 在所有学科里找名字匹配最多的那个（纯查询，不记 unmapped）。
String? bestSubjectFor(LearnCore core, List<String> names) {
  String? best;
  var bestScore = 0.0;
  for (final sid in core.subjectIds) {
    var score = 0.0;
    for (final n in names) {
      final m = core.matchKp(sid, n);
      if (m != null) score += m.score >= 1.5 ? 2.0 : 1.0;
    }
    if (score > bestScore) {
      bestScore = score;
      best = sid;
    }
  }
  return bestScore > 0 ? best : null;
}

/// 批改结果 → 观测：覆盖到的知识点各记一次对错。
/// 规则：≥0.85 全对；0.6–0.85 仅 weakPoints 里的点记错；<0.6 全错。
IngestResult? reportToObservation(LearnCore core, ReportInput input) {
  final names = <String>[...input.knowledge, ...input.weakPoints];
  if (names.isEmpty) return null;
  final sid = subjectIdByName(input.subject) ?? bestSubjectFor(core, names);
  if (sid == null || core.subject(sid) == null) return null;
  final matchedAll = core.matchNames(sid, names);
  if (matchedAll.isEmpty) return null;
  final weakIds = <String>{for (final m in core.matchNames(sid, input.weakPoints)) m.id};
  final ratio = input.ratio.clamp(0.0, 1.0).toDouble();
  final correct = <bool>[];
  for (final m in matchedAll) {
    if (ratio >= 0.85) {
      correct.add(true);
    } else if (ratio >= 0.6) {
      correct.add(!weakIds.contains(m.id));
    } else {
      correct.add(false);
    }
  }
  final at = input.atMs ?? DateTime.now().millisecondsSinceEpoch;
  final obs = Observation(
    itemId: 'report:${input.id ?? at}',
    kpIds: [for (final m in matchedAll) m.id],
    correct: correct,
    source: 'report',
    atMs: at,
  );
  return IngestResult(sid, obs);
}

/// 错题条目 → 观测：涉及的知识点各记一次“错”。
IngestResult? mistakeToObservation(LearnCore core, MistakeInput input) {
  final names = <String>[
    ...splitKpNames(input.knowledge),
    ...splitKpNames(input.weakPoint),
  ];
  if (names.isEmpty) return null;
  final sid = bestSubjectFor(core, names);
  if (sid == null || core.subject(sid) == null) return null;
  final matched = core.matchNames(sid, names);
  if (matched.isEmpty) return null;
  final at = input.atMs ?? DateTime.now().millisecondsSinceEpoch;
  final obs = Observation(
    itemId: 'mistake:${input.id ?? at}',
    kpIds: [for (final m in matched) m.id],
    correct: [for (final _ in matched) false],
    source: 'mistake',
    atMs: at,
  );
  return IngestResult(sid, obs);
}

/// 某学科的总结文本（未观测时返回空串）。
String subjectSummaryText(LearnCore core, String subjectId, {int dueCount = 0, Map<String, dynamic>? goal}) {
  final s = core.summarizeSubject(subjectId, goal: goal, dueCount: dueCount);
  if (s == null) return '';
  return '${s['text'] ?? ''}';
}

/// 全部学科的总结文本（给「记忆」页展示；没有数据返回空串）。
String combinedSummaryText(LearnCore core, {int dueCount = 0, Map<String, dynamic>? goal}) {
  final parts = <String>[];
  for (final sid in core.subjectIds) {
    final sub = core.subject(sid);
    if (sub == null || core.report(sid) == null) continue;
    final t = subjectSummaryText(core, sid, dueCount: parts.isEmpty ? dueCount : 0, goal: goal);
    if (t.trim().isEmpty) continue;
    parts.add('【${sub.name}】\n$t');
  }
  return parts.join('\n\n');
}

/// 合并各学科薄弱点（掌握度升序）。
List<Map<String, dynamic>> combinedWeakKps(LearnCore core, {int limit = 8}) {
  final rows = <Map<String, dynamic>>[];
  for (final sid in core.subjectIds) {
    final sub = core.subject(sid);
    if (sub == null) continue;
    for (final w in core.weakKps(sid, limit: 20)) {
      rows.add({...w, 'subjectId': sid, 'subjectName': sub.name});
    }
  }
  rows.sort((a, b) => (a['mastery'] as double).compareTo(b['mastery'] as double));
  return rows.take(limit).toList();
}

/// 给每日一题的薄弱知识点名字（模型优先；无数据返回空）。
List<String> combinedDailyWeak(LearnCore core, {int limit = 6}) {
  final names = <String>[];
  for (final sid in core.subjectIds) {
    if (core.report(sid) == null) continue;
    for (final n in core.dailyWeakNames(sid, limit: limit)) {
      if (!names.contains(n)) names.add(n);
      if (names.length >= limit) return names;
    }
  }
  return names;
}

/// 各学科「下一步练什么」建议（来自总结的 nextActions）。
List<Map<String, dynamic>> combinedPracticePlan(LearnCore core, {int count = 5}) {
  final out = <Map<String, dynamic>>[];
  for (final sid in core.subjectIds) {
    final sub = core.subject(sid);
    final rep = core.report(sid);
    if (sub == null || rep == null) continue;
    final summary = rep['summary'];
    if (summary is! Map) continue;
    final actions = summary['nextActions'];
    if (actions is! List) continue;
    for (final a in actions) {
      if (a is! Map || a['type'] != 'practice') continue;
      final kps = (a['kps'] is List) ? [for (final k in (a['kps'] as List)) '$k'] : <String>[];
      if (kps.isEmpty) continue;
      final names = <String>[];
      for (final k in kps) {
        final n = sub.graph.byId[k]?.name;
        if (n != null) names.add(n);
      }
      out.add({
        'subjectId': sid,
        'subjectName': sub.name,
        'kpIds': kps,
        'kpNames': names,
        'count': a['count'] ?? 5,
        'minutes': a['minutes'] ?? 20,
        'reason': a['reason'] ?? '',
      });
    }
  }
  out.sort((a, b) => (a['minutes'] as num).compareTo(b['minutes'] as num));
  return out.take(count).toList();
}
