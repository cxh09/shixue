// 学习分析核心服务：加载资产、封装适配层、供 AppState 调用。
// 纯逻辑在 lib/learn_core/ 与 lib/learn_core_adapter.dart（可单独测试）；这里只负责 Flutter 资产加载。
import 'package:flutter/services.dart' show rootBundle;

import 'learn_core/learn_core.dart';
import 'learn_core_adapter.dart';

class LearnCoreService {
  LearnCore? _core;
  Map<String, dynamic>? _pendingRestore;
  bool _inited = false;

  static const Set<String> _subjectIds = {'math-m', 'physics-m', 'chemistry-m', 'biology-m'};

  bool get ready => _core != null;
  LearnCore? get core => _core;

  /// 加载 assets/learn_core 下的四科知识图与题库；失败不抛异常（例如测试环境没有资产）。
  Future<void> init() async {
    if (_inited) return;
    _inited = true;
    try {
      final c = await LearnCore.fromLoader(
        (path) async => rootBundle.loadString(path),
        base: 'assets/learn_core',
        onlyIds: _subjectIds,
      );
      _core = c;
      final pending = _pendingRestore;
      _pendingRestore = null;
      if (pending != null) c.restore(pending);
    } catch (_) {
      _inited = false;
    }
  }

  /// 从持久化恢复（可在 init 之前调用，会暂存到加载后重放）。
  void restore(Map<String, dynamic> data) {
    final c = _core;
    if (c == null) {
      _pendingRestore = data;
      return;
    }
    c.restore(data);
  }

  Map<String, dynamic> toJson() => _core?.toJson() ?? const {};
  int get observationCount =>
      _core == null ? 0 : _core!.subjectIds.fold<int>(0, (n, s) => n + _core!.logOf(s).length);
  bool get hasLog => _core != null && _core!.subjectIds.any((s) => _core!.logOf(s).isNotEmpty);
  bool get hasData => _core != null && _core!.subjectIds.any((s) => _core!.report(s) != null);

  /// 合并另一份快照的观测（备份「合并导入」用）；返回新增条数。
  int merge(Map<String, dynamic> data) {
    final c = _core;
    if (c == null) return 0;
    return c.merge(data);
  }

  /// 批改报告 → 观测（按报告里的知识点名字匹配图谱）。
  IngestResult? ingestReport({
    required List<String> knowledge,
    required List<String> weakPoints,
    required double ratio,
    String? id,
    int? atMs,
    String? subject,
  }) {
    final c = _core;
    if (c == null) return null;
    final res = reportToObservation(
      c,
      ReportInput(subject: subject, knowledge: knowledge, weakPoints: weakPoints, ratio: ratio, id: id, atMs: atMs),
    );
    if (res == null) return null;
    c.ingest(res.subjectId, res.observation);
    return res;
  }

  /// 错题条目 → 观测（按知识点名字推断学科）。
  IngestResult? ingestMistake({
    required String knowledge,
    required String weakPoint,
    double ratio = 0,
    String? id,
    int? atMs,
  }) {
    final c = _core;
    if (c == null) return null;
    final res = mistakeToObservation(
      c,
      MistakeInput(knowledge: knowledge, weakPoint: weakPoint, ratio: ratio, id: id, atMs: atMs),
    );
    if (res == null) return null;
    c.ingest(res.subjectId, res.observation);
    return res;
  }

  String summaryText({int dueCount = 0, Map<String, dynamic>? goal}) {
    final c = _core;
    if (c == null) return '';
    return combinedSummaryText(c, dueCount: dueCount, goal: goal);
  }

  List<Map<String, dynamic>> weakKps({int limit = 8}) {
    final c = _core;
    if (c == null) return const [];
    return combinedWeakKps(c, limit: limit);
  }

  List<Map<String, dynamic>> practicePlan({int count = 5}) {
    final c = _core;
    if (c == null) return const [];
    return combinedPracticePlan(c, count: count);
  }

  List<String> dailyWeak({int limit = 6}) {
    final c = _core;
    if (c == null) return const [];
    return combinedDailyWeak(c, limit: limit);
  }

  List<Map<String, dynamic>> practice({required String subjectId, required List<String> kps, int count = 5}) {
    final c = _core;
    if (c == null) return const [];
    return c.practice(subjectId, kps: kps, count: count);
  }

  void clear() {
    final c = _core;
    if (c == null) return;
    for (final sid in c.subjectIds) {
      c.clearSubject(sid);
    }
  }
}
