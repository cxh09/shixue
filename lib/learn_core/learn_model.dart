// 学习分析核心 · 作答模型与 MAP 拟合（纯 Dart）
import 'dart:math' as math;
import 'dart:typed_data';

import 'learn_graph.dart';
import 'learn_math.dart';

class CovW {
  final int idx;
  final double w;
  const CovW(this.idx, this.w);
}

class TrapW {
  final String opt;
  final int idx;
  final double lr;
  const TrapW(this.opt, this.idx, this.lr);
}

class PreparedPart {
  final String prompt;
  final dynamic answer;
  final String kp;
  final int idx;
  final double b;
  final double score;
  const PreparedPart({
    required this.prompt,
    required this.answer,
    required this.kp,
    required this.idx,
    required this.b,
    required this.score,
  });
}

class PreparedItem {
  final Map<String, dynamic> raw;
  final int rawIndex;
  final String id;
  final String branch;
  final bool multi;
  final List<PreparedPart>? parts;
  final List<CovW> cov;
  final String gate;
  final double g;
  final double b;
  final List<TrapW> trap;

  const PreparedItem({
    required this.raw,
    required this.rawIndex,
    required this.id,
    required this.branch,
    required this.multi,
    required this.parts,
    required this.cov,
    required this.gate,
    required this.g,
    required this.b,
    required this.trap,
  });
}

/// 把原始题目转成引擎内部结构（分步题：parts 每小问一个知识点；单问：cov 归一化）。
List<PreparedItem> prepareItems(LearnGraph graph, List<Map<String, dynamic>> rawItems) {
  final out = <PreparedItem>[];
  for (var ri = 0; ri < rawItems.length; ri++) {
    final it = rawItems[ri];
    final id = strOf(it['id']);
    final branch = strOf(it['branch']);
    final rawParts = it['parts'];
    if (rawParts is List && rawParts.isNotEmpty) {
      final parts = <PreparedPart>[];
      for (final p in rawParts) {
        final m = Map<String, dynamic>.from(p as Map);
        final kp = strOf(m['kp']);
        final idx = graph.index[kp];
        if (idx == null) throw FormatException('题目 $id 引用了未知知识点 $kp');
        parts.add(
          PreparedPart(
            prompt: strOf(m['prompt']),
            answer: m['answer'],
            kp: kp,
            idx: idx,
            b: numOf(m['b'], 0),
            score: numOf(m['score'], 1),
          ),
        );
      }
      var sum = 0.0;
      for (final p in parts) {
        sum += p.score;
      }
      if (sum <= 0) sum = 1;
      final cov = [for (final p in parts) CovW(p.idx, p.score / sum)];
      var bsum = 0.0;
      for (final p in parts) {
        bsum += p.b;
      }
      out.add(
        PreparedItem(
          raw: it,
          rawIndex: ri,
          id: id,
          branch: branch,
          multi: true,
          parts: parts,
          cov: cov,
          gate: 'parts',
          g: 0,
          b: bsum / parts.length,
          trap: const [],
        ),
      );
      continue;
    }
    final rawCov = (it['cov'] is List) ? (it['cov'] as List) : const [];
    final cov = <CovW>[];
    var sum = 0.0;
    for (final c in rawCov) {
      final m = Map<String, dynamic>.from(c as Map);
      final kp = strOf(m['kp']);
      final idx = graph.index[kp];
      if (idx == null) throw FormatException('题目 $id 引用了未知知识点 $kp');
      final w = numOf(m['w'], 1);
      cov.add(CovW(idx, w));
      sum += w;
    }
    if (!(sum > 0)) throw FormatException('题目 $id 的覆盖权重全为 0');
    for (var k = 0; k < cov.length; k++) {
      cov[k] = CovW(cov[k].idx, cov[k].w / sum);
    }
    final traps = <TrapW>[];
    if (it['trap'] is List) {
      for (final t in (it['trap'] as List)) {
        final m = Map<String, dynamic>.from(t as Map);
        final idx = graph.index[strOf(m['kp'])];
        if (idx != null) traps.add(TrapW(strOf(m['opt']), idx, numOf(m['lr'], 0.5)));
      }
    }
    out.add(
      PreparedItem(
        raw: it,
        rawIndex: ri,
        id: id,
        branch: branch,
        multi: false,
        parts: null,
        cov: cov,
        gate: strOf(it['gate'], 'comp'),
        g: numOf(it['g'], 0.25),
        b: numOf(it['b'], 0),
        trap: traps,
      ),
    );
  }
  return out;
}

class Dp {
  final int idx;
  final double dp;
  const Dp(this.idx, this.dp);
}

class PredictResult {
  final double p;
  final double u;
  final double dPb;
  final List<Dp> dps;
  const PredictResult(this.p, this.u, this.dPb, this.dps);
}

/// 单问正确概率 + 对每个覆盖点的偏导（未含 slip）。
PredictResult predictWithGrad(PreparedItem item, List<double> theta, [double offset = 0]) {
  final g = item.g;
  if (item.gate == 'and') {
    final sk = <double>[];
    var u = 1.0;
    for (final c in item.cov) {
      final s = sigmoid(theta[c.idx] + offset - item.b);
      sk.add(s);
      u *= s;
    }
    final p = g + (1 - g) * u;
    final coef = (1 - g) * u;
    var sum = 0.0;
    for (final s in sk) {
      sum += 1 - s;
    }
    return PredictResult(
      p,
      u,
      -coef * sum,
      [for (var k = 0; k < item.cov.length; k++) Dp(item.cov[k].idx, coef * (1 - sk[k]))],
    );
  }
  var z = 0.0;
  for (final c in item.cov) {
    z += c.w * (theta[c.idx] + offset);
  }
  final u = sigmoid(z - item.b);
  final p = g + (1 - g) * u;
  final coef = (1 - g) * u * (1 - u);
  return PredictResult(
    p,
    u,
    -coef,
    [for (final c in item.cov) Dp(c.idx, coef * c.w)],
  );
}

double partProb(PreparedPart part, List<double> theta, [double offset = 0]) {
  return clampD(sigmoid(theta[part.idx] + offset - part.b), 1e-9, 1 - 1e-9);
}

double predict(PreparedItem item, List<double> theta, {double slip = 0.05, double offset = 0}) {
  final r = predictWithGrad(item, theta, offset);
  return clampD((1 - slip) * r.p + slip * item.g, 1e-9, 1 - 1e-9);
}

/// 已判分的一条作答（itemIndex 指向传入的 prepared 列表）。
class GradedResponse {
  final int itemIndex;
  final bool correct;
  final List<bool>? parts;
  final String? choice;
  final double? ms;
  const GradedResponse({required this.itemIndex, required this.correct, this.parts, this.choice, this.ms});
}

class FitResult {
  final Float64List theta;
  final double loss;
  final Prior prior;
  final double slip;
  const FitResult(this.theta, this.loss, this.prior, this.slip);
}

class MasteryInterval {
  final double m;
  final double lo;
  final double hi;
  const MasteryInterval(this.m, this.lo, this.hi);
}

/// MAP 拟合：Fisher scoring + 回溯线搜索。分步题每小问一次独立观测。
FitResult fit(
  LearnGraph graph,
  List<PreparedItem> items,
  List<GradedResponse> responses,
  Prior prior, {
  double slip = 0.05,
  int maxIter = 40,
}) {
  final n = graph.order.length;
  var theta = Float64List.fromList(prior.mu);
  var loss = _negLogPost(theta, items, responses, prior, slip);

  for (var iter = 0; iter < maxIter; iter++) {
    final g = Float64List(n);
    final H = Float64List(n * n);
    for (var i = 0; i < n; i++) {
      final inv = 1.0 / (prior.sigma[i] * prior.sigma[i]);
      H[i * n + i] += inv;
      g[i] += (theta[i] - prior.mu[i]) * inv;
    }
    for (final r in responses) {
      final item = items[r.itemIndex];
      if (item.parts != null) {
        final parts = item.parts!;
        for (var k = 0; k < parts.length; k++) {
          final part = parts[k];
          final p = partProb(part, theta);
          final y = (r.parts != null && k < r.parts!.length && r.parts![k]) ? 1.0 : 0.0;
          final idx = part.idx;
          g[idx] += p - y;
          H[idx * n + idx] += p * (1 - p);
        }
        continue;
      }
      final pr = predictWithGrad(item, theta);
      final pT = clampD((1 - slip) * pr.p + slip * item.g, 1e-9, 1 - 1e-9);
      final v = pT * (1 - pT);
      final d = ((pT - (r.correct ? 1.0 : 0.0)) / v) * (1 - slip);
      final sc = (1 - slip) / math.sqrt(v);
      final k = pr.dps.length;
      for (var a = 0; a < k; a++) {
        g[pr.dps[a].idx] += d * pr.dps[a].dp;
        for (var b = 0; b < k; b++) {
          H[pr.dps[a].idx * n + pr.dps[b].idx] += sc * sc * pr.dps[a].dp * pr.dps[b].dp;
        }
      }
      for (final t in item.trap) {
        if (r.choice == t.opt) g[t.idx] += -math.log(t.lr);
      }
    }
    final L = _cholesky(H, n);
    final delta = _solveUpperT(L, _solveLower(L, g, n), n);
    var alpha = 1.0;
    Float64List? next;
    var nextLoss = double.infinity;
    while (alpha > 1e-6) {
      final cand = Float64List(n);
      for (var i = 0; i < n; i++) {
        cand[i] = clampD(theta[i] - alpha * delta[i], -8, 8);
      }
      final l = _negLogPost(cand, items, responses, prior, slip);
      if (l <= loss + 1e-9) {
        next = cand;
        nextLoss = l;
        break;
      }
      alpha /= 2;
    }
    if (next == null) break;
    var maxStep = 0.0;
    for (var i = 0; i < n; i++) {
      final step = (next[i] - theta[i]).abs();
      if (step > maxStep) maxStep = step;
    }
    theta = next;
    loss = nextLoss;
    if (maxStep < 1e-4) break;
  }
  return FitResult(theta, loss, prior, slip);
}

double _negLogPost(
  Float64List theta,
  List<PreparedItem> items,
  List<GradedResponse> responses,
  Prior prior,
  double slip,
) {
  var L = 0.0;
  for (final r in responses) {
    final item = items[r.itemIndex];
    if (item.parts != null) {
      final parts = item.parts!;
      for (var k = 0; k < parts.length; k++) {
        final p = partProb(parts[k], theta);
        final ok = r.parts != null && k < r.parts!.length && r.parts![k];
        L -= ok ? math.log(p) : math.log(1 - p);
      }
      continue;
    }
    final p = predict(item, theta, slip: slip);
    L -= r.correct ? math.log(p) : math.log(1 - p);
    for (final t in item.trap) {
      if (r.choice == t.opt) L -= math.log(t.lr) * theta[t.idx];
    }
  }
  for (var i = 0; i < theta.length; i++) {
    final d = (theta[i] - prior.mu[i]) / prior.sigma[i];
    L += 0.5 * d * d;
  }
  return L;
}

Float64List _cholesky(Float64List A, int n) {
  final L = Float64List(n * n);
  for (var i = 0; i < n; i++) {
    for (var j = 0; j <= i; j++) {
      var s = A[i * n + j];
      for (var k = 0; k < j; k++) {
        s -= L[i * n + k] * L[j * n + k];
      }
      if (i == j) {
        L[i * n + j] = math.sqrt(s > 1e-12 ? s : 1e-12);
      } else {
        L[i * n + j] = s / L[j * n + j];
      }
    }
  }
  return L;
}

Float64List _solveLower(Float64List L, Float64List b, int n) {
  final x = Float64List(n);
  for (var i = 0; i < n; i++) {
    var s = b[i];
    for (var j = 0; j < i; j++) {
      s -= L[i * n + j] * x[j];
    }
    x[i] = s / L[i * n + i];
  }
  return x;
}

Float64List _solveUpperT(Float64List L, Float64List b, int n) {
  final x = Float64List(n);
  for (var i = n - 1; i >= 0; i--) {
    var s = b[i];
    for (var j = i + 1; j < n; j++) {
      s -= L[j * n + i] * x[j];
    }
    x[i] = s / L[i * n + i];
  }
  return x;
}

/// 整场能力偏移校准：解 δ 使预测作对数 = 实际作对数，再加到所有 θ 上。
double calibrateOffset(
  List<PreparedItem> items,
  List<GradedResponse> responses,
  List<double> theta,
  double slip,
) {
  var observed = 0.0;
  var total = 0.0;
  for (final r in responses) {
    final item = items[r.itemIndex];
    if (item.parts != null) {
      final parts = item.parts!;
      for (var k = 0; k < parts.length; k++) {
        if (r.parts != null && k < r.parts!.length && r.parts![k]) observed += 1;
      }
      total += parts.length;
    } else {
      observed += r.correct ? 1 : 0;
      total += 1;
    }
  }
  if (total == 0) return 0;
  final target = observed / total;
  var lo = -4.0;
  var hi = 4.0;
  for (var i = 0; i < 60; i++) {
    final mid = (lo + hi) / 2;
    var sum = 0.0;
    var cnt = 0;
    for (final r in responses) {
      final item = items[r.itemIndex];
      if (item.parts != null) {
        for (final part in item.parts!) {
          sum += partProb(part, theta, mid);
          cnt++;
        }
      } else {
        sum += predict(item, theta, slip: slip, offset: mid);
        cnt++;
      }
    }
    if (sum / cnt < target) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return (lo + hi) / 2;
}

/// 后验方差：H⁻¹ 的对角元（对角 Laplace 近似）。
Float64List posteriorVar(
  LearnGraph graph,
  List<PreparedItem> items,
  List<GradedResponse> responses,
  List<double> theta,
  Prior prior, {
  double slip = 0.05,
  double offset = 0,
}) {
  final n = graph.order.length;
  final H = Float64List(n * n);
  for (var i = 0; i < n; i++) {
    H[i * n + i] = 1.0 / (prior.sigma[i] * prior.sigma[i]);
  }
  for (final r in responses) {
    final item = items[r.itemIndex];
    if (item.parts != null) {
      for (final part in item.parts!) {
        final p = partProb(part, theta, offset);
        H[part.idx * n + part.idx] += p * (1 - p);
      }
      continue;
    }
    final pr = predictWithGrad(item, theta, offset);
    final pT = clampD((1 - slip) * pr.p + slip * item.g, 1e-9, 1 - 1e-9);
    final v = pT * (1 - pT);
    final sc = (1 - slip) / math.sqrt(v);
    final k = pr.dps.length;
    for (var a = 0; a < k; a++) {
      for (var b = 0; b < k; b++) {
        H[pr.dps[a].idx * n + pr.dps[b].idx] += sc * sc * pr.dps[a].dp * pr.dps[b].dp;
      }
    }
  }
  final L = _cholesky(H, n);
  final out = Float64List(n);
  final e = Float64List(n);
  for (var i = 0; i < n; i++) {
    e.fillRange(0, n, 0);
    e[i] = 1;
    final col = _solveLower(L, e, n);
    var s = 0.0;
    for (var j = 0; j < n; j++) {
      s += col[j] * col[j];
    }
    out[i] = s;
  }
  return out;
}

/// θ 区间 → 掌握度区间（delta 法）。
MasteryInterval masteryInterval(double thetaK, double varK) {
  final mk = sigmoid(thetaK);
  final half = 1.96 * math.sqrt(varK) * mk * (1 - mk);
  return MasteryInterval(mk, clampD(mk - half, 0, 1), clampD(mk + half, 0, 1));
}
