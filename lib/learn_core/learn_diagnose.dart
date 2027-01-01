// 学习分析核心 · 诊断输出：状态判定、分支汇总、补漏排序、失分归因
import 'dart:math' as math;

import 'learn_graph.dart';
import 'learn_math.dart';
import 'learn_model.dart';

const Map<String, String> kStateLabel = {
  'missing': '不会',
  'half': '半会',
  'unfamiliar': '不熟',
  'shaky': '待巩固',
  'mastered': '掌握',
  'unknown': '未测',
};

/// 状态判定：区间与时间因子共同决定。
String classify(double m, double lo, double hi, [double? f]) {
  if (hi < 0.5 || m < 0.35) return 'missing';
  if (m < 0.55) return 'half';
  if (f != null && f < 0.5) return 'unfamiliar';
  if (m < 0.75 || lo < 0.6) return 'shaky';
  return 'mastered';
}

/// 一个知识点的诊断结果。
class KpStat {
  final String id;
  final String name;
  final String branch;
  final int level;
  final double m;
  final double lo;
  final double hi;
  final double? f;
  final int n;
  final bool observed;
  final double mRaw;

  const KpStat({
    required this.id,
    required this.name,
    required this.branch,
    required this.level,
    required this.m,
    required this.lo,
    required this.hi,
    this.f,
    required this.n,
    required this.observed,
    required this.mRaw,
  });

  String get state => classify(m, lo, hi, f);
  String get stateLabel => kStateLabel[state] ?? '未测';

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'branch': branch,
    'level': level,
    'm': m,
    'lo': lo,
    'hi': hi,
    if (f != null) 'f': f,
    'n': n,
    'observed': observed,
    'mRaw': mRaw,
    'state': state,
    'stateLabel': stateLabel,
  };
}

class BranchStat {
  final String branch;
  final int total;
  final int covered;
  final double? m;
  final double? half;
  const BranchStat({required this.branch, required this.total, required this.covered, this.m, this.half});

  String get state {
    if (m == null || half == null) return 'unknown';
    return classify(m!, math.max(0, m! - half!), math.min(1, m! + half!));
  }

  String get stateLabel => kStateLabel[state] ?? '未测';

  Map<String, dynamic> toJson() => {
    'branch': branch,
    'total': total,
    'covered': covered,
    'm': m,
    'half': half,
    'state': state,
    'stateLabel': stateLabel,
  };
}

List<BranchStat> branchStats(LearnGraph graph, Map<String, KpStat> stats) {
  final order = <String>[];
  final acc = <String, Map<String, dynamic>>{};
  for (final id in graph.order) {
    final node = graph.byId[id]!;
    if (!acc.containsKey(node.branch)) {
      acc[node.branch] = {'ms': <double>[], 'halves': <double>[], 'covered': 0, 'total': 0};
      order.add(node.branch);
    }
    final b = acc[node.branch]!;
    b['total'] = (b['total'] as int) + 1;
    final s = stats[id];
    if (s != null && s.observed) {
      b['covered'] = (b['covered'] as int) + 1;
      (b['ms'] as List<double>).add(s.m);
      (b['halves'] as List<double>).add((s.hi - s.lo) / 2);
    }
  }
  return [
    for (final branch in order)
      () {
        final b = acc[branch]!;
        final ms = b['ms'] as List<double>;
        final halves = b['halves'] as List<double>;
        return BranchStat(
          branch: branch,
          total: b['total'] as int,
          covered: b['covered'] as int,
          m: ms.isEmpty ? null : ms.reduce((a, x) => a + x) / ms.length,
          half: halves.isEmpty ? null : halves.reduce((a, x) => a + x) / halves.length,
        );
      }(),
  ];
}

class LossStat {
  double loss = 0;
  double exposure = 0;
}

/// 失分归因：把每题失分按「该点缺口 × 覆盖权重」分摊到知识点。
Map<String, LossStat> attributeLoss(
  LearnGraph graph,
  List<PreparedItem> items,
  List<GradedResponse> responses,
  Map<String, KpStat> stats,
) {
  final out = <String, LossStat>{};
  double gapOf(String id) {
    final s = stats[id];
    if (s == null) return 0.5;
    return 1 - s.mRaw;
  }

  for (final r in responses) {
    final item = items[r.itemIndex];
    final full = numOf(item.raw['full'], 1);
    double got;
    final weights = <String, double>{};
    if (item.parts != null) {
      final n = item.parts!.length;
      final ok = (r.parts ?? const <bool>[]).where((x) => x).length;
      got = ok / n * full;
      for (final p in item.parts!) {
        weights[p.kp] = (weights[p.kp] ?? 0) + 1 / n;
      }
    } else {
      got = r.correct ? full : 0;
      for (final c in item.cov) {
        final id = graph.order[c.idx];
        weights[id] = (weights[id] ?? 0) + c.w;
      }
    }
    for (final e in weights.entries) {
      final s = out.putIfAbsent(e.key, () => LossStat());
      s.exposure += full;
    }
    final loss = full - got;
    if (loss <= 0.01) continue;
    var denom = 0.0;
    for (final e in weights.entries) {
      denom += e.value * gapOf(e.key);
    }
    if (denom <= 0) continue;
    for (final e in weights.entries) {
      final s = out.putIfAbsent(e.key, () => LossStat());
      s.loss += loss * e.value * gapOf(e.key) / denom;
    }
  }
  return out;
}

class GapRow {
  final String id;
  final String name;
  final String branch;
  final double m;
  final String problem;
  final double impact;
  final double cost;
  final List<String> unmet;
  final int minutes;

  const GapRow({
    required this.id,
    required this.name,
    required this.branch,
    required this.m,
    required this.problem,
    required this.impact,
    required this.cost,
    required this.unmet,
    required this.minutes,
  });

  String get problemLabel => kStateLabel[problem] ?? '未测';

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'branch': branch,
    'm': m,
    'problem': problem,
    'problemLabel': problemLabel,
    'impact': impact,
    'cost': cost,
    'unmet': unmet,
    'minutes': minutes,
  };
}

double estimateMinutes(int level, double mastery) {
  final base = level == 1 ? 15 : (level == 2 ? 30 : 50);
  final gap = math.max(0.0, 1 - mastery);
  final raw = base * (0.4 + 1.2 * gap);
  return math.max(10.0, (raw / 5).round() * 5.0);
}

/// 补漏排序：下游影响按路径衰减，前置未达标的点加成本；按 impact/cost 降序。
List<GapRow> rankGaps(
  LearnGraph graph,
  Map<String, KpStat> stats, {
  double gamma = 0.6,
  double threshold = 0.55,
  int minObs = 2,
}) {
  final rows = <GapRow>[];
  for (final id in graph.order) {
    final s = stats[id];
    if (s == null || !s.observed || s.m >= threshold) continue;
    if (s.n < minObs) continue;

    var impact = 1 - s.m;
    final best = <String, double>{id: 1};
    final stack = <List<dynamic>>[
      [id, 1.0, 0],
    ];
    while (stack.isNotEmpty) {
      final cur = stack.removeLast();
      final x = cur[0] as String;
      final w = cur[1] as double;
      final d = cur[2] as int;
      for (final c in graph.children[x]!) {
        final edge = graph.byId[c]!.prereqs.where((p) => p.id == x).toList();
        final ew = edge.isEmpty ? 1.0 : edge.first.w;
        final nw = w * ew;
        if ((best[c] ?? 0) >= nw) continue;
        best[c] = nw;
        final cs = stats[c];
        if (cs != null) {
          impact += (1 - cs.m) * nw * math.pow(gamma, d + 1);
        }
        stack.add([c, nw, d + 1]);
      }
    }

    final unmet = <String>[];
    for (final p in graph.byId[id]!.prereqs) {
      final ps = stats[p.id];
      if (ps != null && ps.observed && ps.m < 0.5 && p.w >= 0.6) unmet.add(p.id);
    }
    final node = graph.byId[id]!;
    rows.add(
      GapRow(
        id: id,
        name: node.name,
        branch: node.branch,
        m: s.m,
        problem: classify(s.m, s.lo, s.hi, s.f),
        impact: impact,
        cost: 1 + 0.5 * unmet.length,
        unmet: unmet,
        minutes: estimateMinutes(node.level, s.m).round(),
      ),
    );
  }
  rows.sort((a, b) => (b.impact / b.cost).compareTo(a.impact / a.cost));
  return rows;
}
