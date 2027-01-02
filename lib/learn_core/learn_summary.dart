// 学习分析核心 · 学习总结（规则文本 + 结构化 + LLM 提示词）
import 'dart:math' as math;

import 'learn_diagnose.dart';
import 'learn_graph.dart';
import 'learn_math.dart';

double _mean(List<double> xs) => xs.isEmpty ? 0 : xs.reduce((a, b) => a + b) / xs.length;

double _median(List<double> xs) {
  if (xs.isEmpty) return 0;
  final a = [...xs]..sort();
  final m = a.length ~/ 2;
  return a.length.isOdd ? a[m] : (a[m - 1] + a[m]) / 2;
}

String _pct(double x) => '${(x * 100).round()}%';

int? daysLeft(Map<String, dynamic>? goal, {int? nowMs}) {
  final at = goal?['examAt'];
  if (at == null) return null;
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final diff = (at is num ? at.toInt() : int.tryParse('$at')) ?? 0;
  return math.max(0, ((diff - now) / 86400000).ceil());
}

/// 生成学习总结：结构化字段 + 可直接展示的中文文本 + 给 LLM 的提示词。
Map<String, dynamic> summarize({
  required LearnGraph graph,
  required Map<String, KpStat> stats,
  Map<String, dynamic>? goal,
  int dueCount = 0,
  int? nowMs,
}) {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final observed = <KpStat>[];
  for (final id in graph.order) {
    final s = stats[id];
    if (s != null && s.observed) observed.add(s);
  }

  final counts = {'missing': 0, 'half': 0, 'unfamiliar': 0, 'shaky': 0, 'mastered': 0};
  for (final o in observed) {
    counts[o.state] = (counts[o.state] ?? 0) + 1;
  }
  final meanMastery = _mean([for (final o in observed) o.m]);
  final medianHalf = _median([for (final o in observed) (o.hi - o.lo) / 2]);
  final weak = observed.where((o) => o.state != 'mastered').toList()..sort((a, b) => a.m.compareTo(b.m));
  final strengths = (observed.where((o) => o.state == 'mastered').toList()..sort((a, b) => b.m.compareTo(a.m))).take(3).toList();
  final weaknesses = weak.take(5).toList();

  final gaps = rankGaps(graph, stats);
  final topGaps = gaps.take(5).toList();
  final branches = branchStats(graph, stats);

  final nextActions = <Map<String, dynamic>>[];
  if (dueCount > 0) {
    nextActions.add({
      'type': 'review',
      'label': '复习错题本到期的 $dueCount 题',
      'kps': <String>[],
      'count': dueCount,
      'minutes': dueCount * 3,
      'reason': '间隔复习到期',
    });
  }
  final targets = <Map<String, dynamic>>[];
  if (topGaps.isNotEmpty) {
    for (final g in topGaps) {
      targets.add({'id': g.id, 'name': g.name, 'minutes': g.minutes});
    }
  } else {
    for (final w in weaknesses) {
      targets.add({'id': w.id, 'name': w.name, 'minutes': estimateMinutes(w.level, w.m).round()});
    }
  }
  if (targets.isNotEmpty) {
    final pick = targets.take(3).toList();
    nextActions.add({
      'type': 'practice',
      'label': '练「${pick.map((g) => g['name']).join('、')}」',
      'kps': pick.map((g) => g['id']).toList(),
      'count': 10,
      'minutes': pick.fold<int>(0, (a, g) => a + (g['minutes'] as int)),
      'reason': topGaps.isNotEmpty ? '补漏排序（下游影响 ÷ 修复成本）靠前' : '当前掌握度最低',
    });
  } else {
    nextActions.add({
      'type': 'diagnose',
      'label': observed.isNotEmpty ? '换一批题再测，扩大覆盖或收紧区间' : '先做一轮诊断',
      'kps': <String>[],
      'count': 0,
      'minutes': 20,
      'reason': observed.isNotEmpty ? '当前没有明显薄弱点，需要更多观测来确认' : '还没有诊断数据',
    });
  }

  Map<String, dynamic>? forecast;
  if (goal?['examAt'] != null) {
    final days = daysLeft(goal, nowMs: now)!;
    final daily = intOf(goal?['minutesPerDay'], 30);
    final totalMin = days * daily;
    final top5Min = topGaps.fold<int>(0, (a, g) => a + g.minutes);
    final verdict = top5Min <= totalMin * 0.8 ? 'ok' : (top5Min <= totalMin ? 'tight' : 'over');
    forecast = {
      'daysLeft': days,
      'minutesPerDay': daily,
      'totalMinutes': totalMin,
      'top5Minutes': top5Min,
      'verdict': verdict,
    };
  }

  // 中文文本
  final lines = <String>[];
  if (observed.isEmpty) {
    lines.add('本轮没有可用的作答观测；先完成一轮诊断再生成总结。');
  } else {
    lines.add('本轮覆盖 ${observed.length} 个知识点，平均掌握度 ${_pct(meanMastery)}，区间宽度中位数 ±${_pct(medianHalf)}。');
    lines.add(
      '状态分布：掌握 ${counts['mastered']}、待巩固 ${counts['shaky']}、不熟 ${counts['unfamiliar']}、半会 ${counts['half']}、不会 ${counts['missing']}。',
    );
    if (strengths.isNotEmpty) {
      lines.add('掌握较好：${strengths.map((x) => '${x.name}（${_pct(x.m)}）').join('、')}。');
    }
    if (weaknesses.isNotEmpty) {
      lines.add('需要补：${weaknesses.map((x) => '${x.name}（${_pct(x.m)}，${x.stateLabel}）').join('、')}。');
    }
    if (topGaps.isNotEmpty) {
      lines.add(
        '补漏顺序（按下游影响 ÷ 修复成本）：${topGaps.take(3).map((g) => '${g.name}（约 ${g.minutes} 分钟）').join('、')}。',
      );
    }
    final weakBranches = branches.where((b) => b.m != null && b.m! < 0.75).toList()..sort((a, b) => a.m!.compareTo(b.m!));
    if (weakBranches.isNotEmpty) {
      lines.add(
        '偏弱分支：${weakBranches.take(3).map((b) => '${b.branch}（平均 ${_pct(b.m!)}，${b.stateLabel}）').join('、')}。',
      );
    }
    lines.add('建议：${nextActions.map((a) => a['label']).join('；')}。');
    if (forecast != null) {
      final v = forecast['verdict'];
      final verdictText = v == 'ok'
          ? '来得及'
          : (v == 'tight' ? '偏紧，建议优先补排名靠前的点' : '时间不够，需要压缩范围或加时间');
      lines.add(
        '距考试 ${forecast['daysLeft']} 天、每天 ${forecast['minutesPerDay']} 分钟，共约 ${((forecast['totalMinutes'] as int) / 60).toStringAsFixed(1)} 小时；前 5 个补漏点约 ${((forecast['top5Minutes'] as int) / 60).toStringAsFixed(1)} 小时，$verdictText。',
      );
    }
  }

  final headline = observed.isEmpty
      ? '暂无诊断数据'
      : (topGaps.isNotEmpty
            ? '覆盖 ${observed.length} 点：掌握 ${counts['mastered']}、待补 ${weak.length}；优先补「${topGaps.first.name}」'
            : '覆盖 ${observed.length} 点：平均掌握 ${_pct(meanMastery)}，没有明显薄弱点');

  final compact = {
    'subject': graph.meta['subject'] ?? '',
    'stage': graph.meta['stage'] ?? '',
    'covered': observed.length,
    'meanMastery': double.parse(meanMastery.toStringAsFixed(3)),
    'medianHalfWidth': double.parse(medianHalf.toStringAsFixed(3)),
    'counts': counts,
    'strengths': [
      for (final x in strengths) {'name': x.name, 'mastery': double.parse(x.m.toStringAsFixed(2))},
    ],
    'weaknesses': [
      for (final x in weaknesses)
        {'name': x.name, 'mastery': double.parse(x.m.toStringAsFixed(2)), 'state': x.stateLabel},
    ],
    'gaps': [
      for (final g in topGaps) {'name': g.name, 'mastery': double.parse(g.m.toStringAsFixed(2)), 'minutes': g.minutes, 'problem': g.problemLabel},
    ],
    'branches': [
      for (final b in branches.where((b) => b.m != null))
        {
          'branch': b.branch,
          'mastery': double.parse(b.m!.toStringAsFixed(2)),
          'state': b.stateLabel,
          'covered': b.covered,
          'total': b.total,
        },
    ],
    'nextActions': [
      for (final a in nextActions) {'type': a['type'], 'label': a['label'], 'count': a['count'], 'minutes': a['minutes']},
    ],
    'forecast': forecast,
  };

  final llmPrompt =
      '你是学习分析助手。请根据下面的结构化诊断数据，用 3–5 句中文总结这位学生的学习情况、薄弱点和下一步建议。\n'
      '要求：只使用给定数据，不要编造；掌握度是估计值，区间宽时说明不确定性；语气客观、可执行。\n'
      '数据（JSON）：${_jsonEncode(compact)}';

  return {
    'headline': headline,
    'score': {
      'meanMastery': meanMastery,
      'medianHalfWidth': medianHalf,
      'covered': observed.length,
      'totalKps': graph.order.length,
    },
    'counts': counts,
    'strengths': [for (final x in strengths) x.toJson()],
    'weaknesses': [for (final x in weaknesses) x.toJson()],
    'gaps': [for (final g in gaps) g.toJson()],
    'branches': [for (final b in branches) b.toJson()],
    'nextActions': nextActions,
    'forecast': forecast,
    'text': lines.join('\n'),
    'llmPrompt': llmPrompt,
    'compact': compact,
  };
}

String _jsonEncode(Object? o) {
  // 轻量 JSON 编码（无外部依赖；仅用于 llmPrompt 里的 compact 数据）。
  if (o == null) return 'null';
  if (o is num || o is bool) return '$o';
  if (o is String) {
    final esc = o.replaceAll('\\', '\\\\').replaceAll('"', '\\"').replaceAll('\n', '\\n');
    return '"$esc"';
  }
  if (o is List) return '[${o.map(_jsonEncode).join(',')}]';
  if (o is Map) {
    return '{${o.entries.map((e) => '${_jsonEncode('${e.key}')}:${_jsonEncode(e.value)}').join(',')}}';
  }
  return _jsonEncode('$o');
}

/// 对比两次会话快照（只看两次都有 theta 的点）。
Map<String, dynamic> compareSessions(Map<String, dynamic> prev, Map<String, dynamic> curr, LearnGraph graph) {
  final a = (prev['posterior'] is Map) ? (prev['posterior']['theta'] as Map?) ?? const {} : const {};
  final b = (curr['posterior'] is Map) ? (curr['posterior']['theta'] as Map?) ?? const {} : const {};
  final improved = <Map<String, dynamic>>[];
  final declined = <Map<String, dynamic>>[];
  var shared = 0;
  for (final id in graph.order) {
    final va = a[id];
    final vb = b[id];
    if (va is! num || vb is! num) continue;
    shared += 1;
    final from = sigmoid(va.toDouble());
    final to = sigmoid(vb.toDouble());
    final delta = to - from;
    if (delta.abs() < 0.05) continue;
    final row = {'id': id, 'name': graph.byId[id]?.name ?? id, 'from': from, 'to': to, 'delta': delta};
    (delta > 0 ? improved : declined).add(row);
  }
  improved.sort((x, y) => (y['delta'] as double).compareTo(x['delta'] as double));
  declined.sort((x, y) => (x['delta'] as double).compareTo(y['delta'] as double));
  final lines = <String>[];
  if (shared == 0) {
    lines.add('两次记录没有共同覆盖的知识点，无法比较。');
  } else {
    if (improved.isNotEmpty) {
      lines.add('进步：${improved.take(3).map((r) => '${r['name']} +${((r['delta'] as double) * 100).round()}%').join('、')}。');
    }
    if (declined.isNotEmpty) {
      lines.add('回落：${declined.take(3).map((r) => '${r['name']} ${((r['delta'] as double) * 100).round()}%').join('、')}。');
    }
    if (improved.isEmpty && declined.isEmpty) lines.add('两次表现基本一致，没有超过 5% 的变化。');
    lines.add('共同覆盖 $shared 个知识点。');
  }
  return {'shared': shared, 'improved': improved, 'declined': declined, 'text': lines.join('\n')};
}
