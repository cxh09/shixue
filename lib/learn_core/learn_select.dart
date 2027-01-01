// 学习分析核心 · 自适应选题（信息量贪心）
import 'dart:math' as math;

import 'learn_math.dart';
import 'learn_model.dart';

class ItemInfo {
  final int idx;
  final double info;
  const ItemInfo(this.idx, this.info);
}

/// 单题对各点的 Fisher 信息；分步题每一步当一次独立观测。
List<ItemInfo> itemInfo(PreparedItem item, List<double> theta, {double slip = 0.05}) {
  if (item.parts != null) {
    final out = <ItemInfo>[];
    for (final p in item.parts!) {
      final pr = partProb(p, theta);
      out.add(ItemInfo(p.idx, pr * (1 - pr)));
    }
    return out;
  }
  final pr = predictWithGrad(item, theta);
  final pT = clampD((1 - slip) * pr.p + slip * item.g, 1e-9, 1 - 1e-9);
  final v = pT * (1 - pT);
  return [
    for (final d in pr.dps) ItemInfo(d.idx, ((1 - slip) * d.dp) * ((1 - slip) * d.dp) / v),
  ];
}

/// 当前方差下的单题信息增益：½ Σ log(1 + I_k σ_k²)。
double infoGain(PreparedItem item, List<double> theta, List<double> vars, {double slip = 0.05}) {
  var gain = 0.0;
  for (final e in itemInfo(item, theta, slip: slip)) {
    gain += math.log(1 + e.info * vars[e.idx]);
  }
  return 0.5 * gain;
}

/// 贪心选题：A 覆盖段（每点 minCover 次）→ A2 陷阱配额 → B 信息段（选完更新方差）。
List<PreparedItem> selectGreedy(
  List<PreparedItem> pool,
  int count,
  List<double> theta,
  List<double> vars0, {
  double slip = 0.05,
  int minCover = 2,
  int trapQuota = 4,
}) {
  final vars = List<double>.from(vars0);
  final used = <int>{};
  final cover = <int, int>{};
  final chosen = <PreparedItem>[];

  void apply(PreparedItem item) {
    for (final e in itemInfo(item, theta, slip: slip)) {
      vars[e.idx] = 1.0 / (1.0 / vars[e.idx] + e.info);
      cover[e.idx] = (cover[e.idx] ?? 0) + 1;
    }
  }

  int pickBest(bool Function(PreparedItem) filter) {
    var best = -1;
    var bestGain = double.negativeInfinity;
    for (var i = 0; i < pool.length; i++) {
      if (used.contains(i)) continue;
      if (!filter(pool[i])) continue;
      final gain = infoGain(pool[i], theta, vars, slip: slip);
      if (gain > bestGain) {
        bestGain = gain;
        best = i;
      }
    }
    return best;
  }

  void take(int i) {
    used.add(i);
    chosen.add(pool[i]);
    apply(pool[i]);
  }

  // A. 覆盖段
  final order = List<int>.generate(theta.length, (i) => i)..sort((a, b) => vars[b].compareTo(vars[a]));
  for (final idx in order) {
    if (chosen.length >= count) break;
    while ((cover[idx] ?? 0) < minCover && chosen.length < count) {
      final best = pickBest((item) => item.cov.any((c) => c.idx == idx));
      if (best < 0) break;
      take(best);
    }
  }

  // A2. 选项探针配额
  var trapAdded = 0;
  while (trapAdded < trapQuota && chosen.length < count) {
    final best = pickBest((item) => item.trap.isNotEmpty);
    if (best < 0) break;
    take(best);
    trapAdded++;
  }

  // B. 信息段
  while (chosen.length < count) {
    final best = pickBest((_) => true);
    if (best < 0) break;
    take(best);
  }
  return chosen;
}
