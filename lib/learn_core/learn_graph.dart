// 学习分析核心 · 知识图与先验
import 'dart:math' as math;
import 'learn_math.dart';

class Prereq {
  final String id;
  final double w;
  const Prereq(this.id, this.w);
}

class KpNode {
  final String id;
  final String name;
  final String branch;
  final int grade;
  final int level;
  final String kind;
  final String summary;
  final String mode; // comp | all
  final List<Prereq> prereqs;

  const KpNode({
    required this.id,
    required this.name,
    required this.branch,
    this.grade = 9,
    this.level = 2,
    this.kind = '',
    this.summary = '',
    this.mode = 'comp',
    this.prereqs = const [],
  });
}

/// 知识图：节点 + 前置边；边必须构成 DAG（出现环或悬空引用直接抛错）。
class LearnGraph {
  final Map<String, dynamic> meta;
  final List<KpNode> nodes;
  final Map<String, KpNode> byId;
  final Map<String, List<String>> children;
  final List<String> order;
  final Map<String, int> index;
  final List<Map<String, dynamic>> confusable;

  LearnGraph._({
    required this.meta,
    required this.nodes,
    required this.byId,
    required this.children,
    required this.order,
    required this.index,
    required this.confusable,
  });

  factory LearnGraph.fromJson(Map<String, dynamic> kg) {
    final rawNodes = (kg['nodes'] is List) ? (kg['nodes'] as List) : const [];
    final nodes = <KpNode>[];
    for (final raw in rawNodes) {
      if (raw is! Map) continue;
      final m = Map<String, dynamic>.from(raw);
      final prereqs = <Prereq>[];
      if (m['prereqs'] is List) {
        for (final p in (m['prereqs'] as List)) {
          if (p is Map) {
            prereqs.add(Prereq(strOf(p['id']), numOf(p['w'], 1)));
          } else if (p is String) {
            prereqs.add(Prereq(p, 1));
          }
        }
      }
      nodes.add(
        KpNode(
          id: strOf(m['id']),
          name: strOf(m['name'], strOf(m['id'])),
          branch: strOf(m['branch'], '未分类'),
          grade: intOf(m['grade'], 9),
          level: intOf(m['level'], 2),
          kind: strOf(m['kind']),
          summary: strOf(m['summary']),
          mode: strOf(m['mode'], 'comp'),
          prereqs: prereqs,
        ),
      );
    }
    final byId = <String, KpNode>{for (final n in nodes) n.id: n};
    final children = <String, List<String>>{for (final n in nodes) n.id: <String>[]};
    final indeg = <String, int>{for (final n in nodes) n.id: 0};
    for (final n in nodes) {
      for (final p in n.prereqs) {
        if (!byId.containsKey(p.id)) {
          throw FormatException('知识图悬空引用：${n.id} -> ${p.id}');
        }
        children[p.id]!.add(n.id);
        indeg[n.id] = indeg[n.id]! + 1;
      }
    }
    final queue = <String>[
      for (final n in nodes)
        if (n.prereqs.isEmpty) n.id,
    ];
    final order = <String>[];
    var head = 0;
    while (head < queue.length) {
      final id = queue[head++];
      order.add(id);
      for (final c in children[id]!) {
        indeg[c] = indeg[c]! - 1;
        if (indeg[c] == 0) queue.add(c);
      }
    }
    if (order.length != nodes.length) {
      throw const FormatException('知识图存在环，无法拓扑排序');
    }
    final index = <String, int>{for (var i = 0; i < order.length; i++) order[i]: i};
    final conf = <Map<String, dynamic>>[];
    if (kg['confusable'] is List) {
      for (final c in (kg['confusable'] as List)) {
        if (c is Map) conf.add(Map<String, dynamic>.from(c));
      }
    }
    return LearnGraph._(
      meta: kg['meta'] is Map ? Map<String, dynamic>.from(kg['meta'] as Map) : <String, dynamic>{},
      nodes: nodes,
      byId: byId,
      children: children,
      order: order,
      index: index,
      confusable: conf,
    );
  }

  List<KpNode> kpsInBranch(String branch) => nodes.where((n) => n.branch == branch).toList();

  List<String> branches() {
    final seen = <String>[];
    for (final n in nodes) {
      if (!seen.contains(n.branch)) seen.add(n.branch);
    }
    return seen;
  }
}

class Prior {
  final List<double> mu;
  final List<double> sigma;
  const Prior(this.mu, this.sigma);
}

/// 图先验：根节点按年级给 0.05/0.30；非根节点按前置加权几何平均（comp）或乘积（all）。
Prior computePrior(
  LearnGraph g, {
  int studentGrade = 9,
  double rootUnlearned = 0.05,
  double rootLearned = 0.3,
  double sigma0 = 1.2,
}) {
  final n = g.order.length;
  final mu = List<double>.filled(n, 0);
  final sigma = List<double>.filled(n, sigma0);
  double clampM(double x) => x < 0.001 ? 0.001 : (x > 0.999 ? 0.999 : x);
  for (final id in g.order) {
    final i = g.index[id]!;
    final node = g.byId[id]!;
    double m0;
    if (node.prereqs.isEmpty) {
      m0 = node.grade > studentGrade ? rootUnlearned : rootLearned;
    } else {
      var logm = 0.0;
      var W = 0.0;
      for (final p in node.prereqs) {
        final j = g.index[p.id]!;
        final mj = clampM(sigmoid(mu[j]));
        logm += p.w * math.log(mj);
        W += p.w;
      }
      final denom = node.mode == 'all' ? (W < 1e-6 ? 1e-6 : W) : (W < 1 ? 1.0 : W);
      m0 = math.exp(logm / denom);
    }
    m0 = clampM(m0);
    mu[i] = logit(m0);
    sigma[i] = sigma0;
  }
  return Prior(mu, sigma);
}
