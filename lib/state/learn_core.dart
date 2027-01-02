import '../learn_core/learn_core.dart';
import '../learn_core_adapter.dart';
import '../models.dart';
import '../state.dart';

/// 学习分析核心的查询与回填（`learnCore` 字段声明在 AppState）。
extension StateLearnCore on AppState {
  /// 今天到期的错题数
  int get dueMistakeCount => mistakes.where((m) => m.isDue).length;

  /// 算法生成的学情总结（无数据时为空串）
  String get learnSummaryText => learnCore.summaryText(dueCount: dueMistakeCount);

  /// 合并各学科的薄弱知识点（含掌握度 / 区间 / 状态）
  List<Map<String, dynamic>> get learnWeakKps => learnCore.weakKps();

  /// 各学科「下一步练什么」（来自模型总结）
  List<Map<String, dynamic>> get learnPracticePlan => learnCore.practicePlan();

  /// 按知识点从题库挑练习（高中四科示例题库）
  List<Map<String, dynamic>> learnPractice({
    required String subjectId,
    required List<String> kps,
    int count = 5,
  }) => learnCore.practice(subjectId: subjectId, kps: kps, count: count);

  /// 用单题批改历史与错题本补全观测（按 itemId 幂等，每科只重算一次）；返回新增观测数。
  ///
  /// 首次升级、导入旧备份、合并导入后都会调用；实时写入使用同一 itemId 方案
  /// （单题批改 = `report:hist:<historyId>`，错题 = `mistake:<mistakeId>`），
  /// 所以重复调用不会把同一次批改/错题记两遍。
  Future<int> stBackfillLearnCore({bool save = true}) async {
    final core = learnCore.core;
    if (core == null) return 0;
    final bySubject = <String, List<Observation>>{};
    void add(IngestResult? res) {
      if (res == null) return;
      bySubject.putIfAbsent(res.subjectId, () => <Observation>[]).add(res.observation);
    }

    for (final h in history) {
      if (h.kind != 'single') continue;
      final r = h.report;
      if (r['offline'] == true) continue;
      final kn = r['knowledge'];
      final wk = r['weakPoints'];
      final knowledge = kn is List ? [for (final x in kn) '$x'] : <String>[];
      final weakPoints = wk is List ? [for (final x in wk) '$x'] : <String>[];
      if (knowledge.isEmpty && weakPoints.isEmpty) continue;
      final hid = h.id.isNotEmpty ? h.id : '${h.time}|${h.title}|${r['score'] ?? ''}';
      add(
        reportToObservation(
          core,
          ReportInput(
            knowledge: knowledge,
            weakPoints: weakPoints,
            ratio: _reportRatio(r),
            id: 'hist:$hid',
            atMs: DateTime.tryParse(h.time)?.millisecondsSinceEpoch,
          ),
        ),
      );
    }
    for (final e in mistakes) {
      final mid = e.id.isNotEmpty ? e.id : '${e.question.trim()}|${e.savedAt}';
      add(
        mistakeToObservation(
          core,
          MistakeInput(
            knowledge: e.knowledge,
            weakPoint: e.weakPoint,
            ratio: e.fullScore > 0 ? e.score / e.fullScore : 0.0,
            id: mid,
            atMs: DateTime.tryParse(e.savedAt)?.millisecondsSinceEpoch,
          ),
        ),
      );
    }
    var added = 0;
    for (final entry in bySubject.entries) {
      added += core.ingestMany(entry.key, entry.value);
    }
    if (added > 0) {
      if (save) await stSaveAll();
      stChanged();
    }
    return added;
  }

  /// 历史备份里单题报告 → 得分率：三档判定以 verdict 为准，其余按 score/fullScore。
  double _reportRatio(Map<String, dynamic> r) {
    final verdict = normalizeVerdict('${r['verdict'] ?? ''}');
    if (verdict.isNotEmpty) return verdictRatio(verdict);
    final s = num.tryParse('${r['score']}')?.toDouble() ?? 0;
    final f = num.tryParse('${r['fullScore']}')?.toDouble() ?? 0;
    return f > 0 ? (s / f).clamp(0.0, 1.0).toDouble() : 0.0;
  }
}
