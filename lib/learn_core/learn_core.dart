// 学习分析核心 · 统一入口（纯 Dart，无 Flutter 依赖）
//
// 职责：
//   - 载入知识图 + 题库（示例数据或宿主自己的数据）
//   - 把 AI 批改/错题转成观测（由 adapter 负责匹配知识点）
//   - 重算后验、区间、状态、补漏、总结
//   - 按薄弱点从题库挑练习
//   - 日志可持久化（快照）并在下次启动重放
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'learn_diagnose.dart';
import 'learn_graph.dart';
import 'learn_math.dart';
import 'learn_model.dart';
import 'learn_summary.dart';

class KpMatch {
  final String id;
  final String name;
  final double score;
  final String input;
  const KpMatch({required this.id, required this.name, required this.score, required this.input});
}

/// 一条观测：一次批改/错题对应若干知识点，每个知识点一个对错标记。
class Observation {
  final String itemId;
  final List<String> kpIds;
  final List<bool> correct;
  final String? source; // report / mistake / photo
  final int? atMs;
  final double? ms;

  const Observation({
    required this.itemId,
    required this.kpIds,
    required this.correct,
    this.source,
    this.atMs,
    this.ms,
  });

  Map<String, dynamic> toJson() => {
    'itemId': itemId,
    'kpIds': kpIds,
    'correct': correct,
    if (source != null) 'source': source,
    if (atMs != null) 'at': atMs,
    if (ms != null) 'ms': ms,
  };

  static Observation? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final kpIds = <String>[];
    if (m['kpIds'] is List) {
      for (final k in (m['kpIds'] as List)) {
        final s = '$k'.trim();
        if (s.isNotEmpty) kpIds.add(s);
      }
    }
    final correct = <bool>[];
    if (m['correct'] is List) {
      for (final c in (m['correct'] as List)) {
        correct.add(c == true);
      }
    }
    if (kpIds.isEmpty || kpIds.length != correct.length) return null;
    return Observation(
      itemId: strOf(m['itemId']),
      kpIds: kpIds,
      correct: correct,
      source: m['source'] == null ? null : strOf(m['source']),
      atMs: m['at'] is num ? (m['at'] as num).toInt() : null,
      ms: m['ms'] is num ? (m['ms'] as num).toDouble() : null,
    );
  }
}

class LearnSubject {
  final Map<String, dynamic> cfg;
  final LearnGraph graph;
  final List<Map<String, dynamic>> rawItems;
  final List<PreparedItem> prepared;

  LearnSubject({required this.cfg, required this.graph, required this.rawItems, required this.prepared});

  String get id => strOf(cfg['id']);
  String get name => strOf(cfg['name'], id);
  String get stage => strOf(cfg['stage']);
  int get studentGrade => intOf(cfg['studentGrade'], 11);
}

class LearnCore {
  final Map<String, LearnSubject> subjects;
  final Map<String, List<Observation>> _logs;
  final Map<String, Map<String, dynamic>> _reports;
  final Map<String, Map<String, KpStat>> _stats;
  final Map<String, Float64List> _theta;
  final Map<String, List<String>> _unmapped;
  final int maxLogPerSubject;

  LearnCore._({
    required this.subjects,
    required Map<String, List<Observation>> logs,
    required Map<String, Map<String, dynamic>> reports,
    required Map<String, Map<String, KpStat>> stats,
    required Map<String, Float64List> theta,
    required Map<String, List<String>> unmapped,
    this.maxLogPerSubject = 400,
  }) : _logs = logs,
       _reports = reports,
       _stats = stats,
       _theta = theta,
       _unmapped = unmapped;

  /// 从内存数据构建（示例：知识图 JSON + 题库）。
  factory LearnCore.fromRaw({
    required List<Map<String, dynamic>> subjectsJson,
    required Map<String, Map<String, dynamic>> knowledge,
    required Map<String, List<Map<String, dynamic>>> items,
    int maxLogPerSubject = 400,
  }) {
    final subjects = <String, LearnSubject>{};
    for (final cfg in subjectsJson) {
      final id = strOf(cfg['id']);
      final kg = knowledge[id];
      if (kg == null) continue;
      LearnGraph graph;
      try {
        graph = LearnGraph.fromJson(kg);
      } catch (_) {
        continue;
      }
      final rawList = items[id] ?? <Map<String, dynamic>>[];
      // 过滤掉引用了未知知识点的题，避免单题坏了整科
      final valid = <Map<String, dynamic>>[];
      for (final it in rawList) {
        try {
          prepareItems(graph, [it]);
          valid.add(it);
        } catch (_) {
          // skip invalid item
        }
      }
      final prepared = prepareItems(graph, valid);
      subjects[id] = LearnSubject(cfg: cfg, graph: graph, rawItems: valid, prepared: prepared);
    }
    return LearnCore._(
      subjects: subjects,
      logs: {},
      reports: {},
      stats: {},
      theta: {},
      unmapped: {},
      maxLogPerSubject: maxLogPerSubject,
    );
  }

  /// 从 assets/文件加载：loader(path) 返回 JSON 文本。
  static Future<LearnCore> fromLoader(
    Future<String> Function(String path) load, {
    String base = 'assets/learn_core',
    Set<String>? onlyIds,
  }) async {
    final rawSubjects = jsonDecode(await load('$base/subjects.json'));
    final subjectsJson = <Map<String, dynamic>>[];
    final knowledge = <String, Map<String, dynamic>>{};
    final items = <String, List<Map<String, dynamic>>>{};
    if (rawSubjects is List) {
      for (final s in rawSubjects) {
        if (s is! Map) continue;
        final m = Map<String, dynamic>.from(s);
        final id = strOf(m['id']);
        if (onlyIds != null && !onlyIds.contains(id)) continue;
        try {
          final kgRaw = jsonDecode(await load('$base/${m['graph']}'));
          if (kgRaw is! Map) continue;
          knowledge[id] = Map<String, dynamic>.from(kgRaw);
          final list = <Map<String, dynamic>>[];
          for (final f in (m['items'] is List ? m['items'] as List : const [])) {
            final arrRaw = jsonDecode(await load('$base/$f'));
            if (arrRaw is List) {
              for (final it in arrRaw) {
                if (it is Map) list.add(Map<String, dynamic>.from(it));
              }
            }
          }
          items[id] = list;
          subjectsJson.add(m);
        } catch (_) {
          // 该学科文件缺失 → 跳过
        }
      }
    }
    return LearnCore.fromRaw(subjectsJson: subjectsJson, knowledge: knowledge, items: items);
  }

  List<String> get subjectIds => subjects.keys.toList();
  LearnSubject? subject(String id) => subjects[id];
  List<Observation> logOf(String id) => List.unmodifiable(_logs[id] ?? const []);
  Map<String, dynamic>? report(String id) => _reports[id];
  Map<String, dynamic>? summary(String id) => _reports[id]?['summary'] as Map<String, dynamic>?;
  Map<String, KpStat> stats(String id) => _stats[id] ?? const {};
  List<String> unmappedNames(String id) => _unmapped[id] ?? const [];

  static String _norm(String s) {
    return s
        .replaceAll(RegExp(r'[\s\u3000（）()\[\]【】、，,。.;；:：·•\-—_/\\]'), '')
        .toLowerCase();
  }

  /// 把 AI 给的知识点名字匹配到图谱节点。
  KpMatch? matchKp(String subjectId, String text) {
    final sub = subjects[subjectId];
    if (sub == null) return null;
    final input = _norm(text);
    if (input.isEmpty) return null;
    KpMatch? best;
    for (final n in sub.graph.nodes) {
      final name = _norm(n.name);
      if (name.isEmpty) continue;
      double score = 0;
      if (input == name) {
        score = 2.0;
      } else if (name.length >= 2 && input.contains(name)) {
        score = 0.6 + 0.4 * name.length / input.length;
      } else if (input.length >= 2 && name.contains(input)) {
        score = 0.5 + 0.4 * input.length / name.length;
      }
      if (score <= 0) continue;
      if (best == null || score > best.score) {
        best = KpMatch(id: n.id, name: n.name, score: score, input: text);
      }
    }
    return best;
  }

  /// 批量匹配；返回去重后的匹配（按原始顺序）。
  List<KpMatch> matchNames(String subjectId, List<String> names) {
    final seen = <String>{};
    final out = <KpMatch>[];
    final unmapped = <String>[];
    for (final raw in names) {
      final nm = raw.trim();
      if (nm.isEmpty) continue;
      final m = matchKp(subjectId, nm);
      if (m == null) {
        unmapped.add(nm);
        continue;
      }
      if (seen.add(m.id)) out.add(m);
    }
    if (unmapped.isNotEmpty) {
      final cur = _unmapped.putIfAbsent(subjectId, () => <String>[]);
      for (final u in unmapped) {
        if (!cur.contains(u)) cur.add(u);
      }
      if (cur.length > 40) cur.removeRange(0, cur.length - 40);
    }
    return out;
  }

  /// 校验并追加一条观测（不重算）；返回是否真的新增（重复 itemId / 无匹配知识点返回 false）。
  bool _appendObservation(String subjectId, Observation obs) {
    final sub = subjects[subjectId];
    if (sub == null) return false;
    final kpIds = <String>[];
    final correct = <bool>[];
    for (var i = 0; i < obs.kpIds.length; i++) {
      final id = obs.kpIds[i];
      if (!sub.graph.index.containsKey(id)) continue;
      kpIds.add(id);
      correct.add(i < obs.correct.length ? obs.correct[i] : false);
    }
    if (kpIds.isEmpty) return false;
    final list = _logs.putIfAbsent(subjectId, () => <Observation>[]);
    // 同一条记录（批改/错题）只记一次，重复调用是幂等的
    if (obs.itemId.isNotEmpty && list.any((o) => o.itemId == obs.itemId)) return false;
    list.add(
      Observation(
        itemId: obs.itemId,
        kpIds: kpIds,
        correct: correct,
        source: obs.source,
        atMs: obs.atMs ?? DateTime.now().millisecondsSinceEpoch,
        ms: obs.ms,
      ),
    );
    if (list.length > maxLogPerSubject) {
      list.removeRange(0, list.length - maxLogPerSubject);
    }
    return true;
  }

  /// 直接追加一条观测并重算。
  void ingest(String subjectId, Observation obs) {
    if (_appendObservation(subjectId, obs)) recompute(subjectId);
  }

  /// 批量追加同一学科的观测：只重算一次；返回新增条数。
  int ingestMany(String subjectId, Iterable<Observation> observations) {
    var added = 0;
    for (final obs in observations) {
      if (_appendObservation(subjectId, obs)) added++;
    }
    if (added > 0) recompute(subjectId);
    return added;
  }

  /// 用日志重放：拟合 → 区间 → 状态 → 补漏 → 总结。
  void recompute(String subjectId) {
    final sub = subjects[subjectId];
    if (sub == null) return;
    final observations = _logs[subjectId] ?? const <Observation>[];
    final prior = computePrior(sub.graph, studentGrade: sub.studentGrade);
    if (observations.isEmpty) {
      _reports.remove(subjectId);
      _stats.remove(subjectId);
      _theta.remove(subjectId);
      return;
    }

    // 观测 → 合成“分步题”：每个知识点一个小问
    final items = <PreparedItem>[];
    final responses = <GradedResponse>[];
    for (var i = 0; i < observations.length; i++) {
      final obs = observations[i];
      final parts = <PreparedPart>[];
      for (var k = 0; k < obs.kpIds.length; k++) {
        final kp = obs.kpIds[k];
        parts.add(
          PreparedPart(
            prompt: sub.graph.byId[kp]?.name ?? kp,
            answer: true,
            kp: kp,
            idx: sub.graph.index[kp]!,
            b: 0,
            score: 1,
          ),
        );
      }
      items.add(
        PreparedItem(
          raw: {'id': obs.itemId, 'branch': '学习记录'},
          rawIndex: i,
          id: obs.itemId,
          branch: '学习记录',
          multi: true,
          parts: parts,
          cov: [for (final p in parts) CovW(p.idx, 1 / parts.length)],
          gate: 'parts',
          g: 0,
          b: 0,
          trap: const [],
        ),
      );
      responses.add(
        GradedResponse(
          itemIndex: i,
          correct: obs.correct.every((x) => x),
          parts: obs.correct,
          ms: obs.ms,
        ),
      );
    }

    final res = fit(sub.graph, items, responses, prior, slip: 0.05, maxIter: 40);
    final delta = calibrateOffset(items, responses, res.theta, 0.05);
    final vars = posteriorVar(sub.graph, items, responses, res.theta, prior, slip: 0.05, offset: delta);

    final covered = <int>{};
    final obsCount = <int, int>{};
    for (final r in responses) {
      final it = items[r.itemIndex];
      if (it.parts != null) {
        for (final p in it.parts!) {
          covered.add(p.idx);
          obsCount[p.idx] = (obsCount[p.idx] ?? 0) + 1;
        }
      } else {
        for (final c in it.cov) {
          covered.add(c.idx);
          obsCount[c.idx] = (obsCount[c.idx] ?? 0) + 1;
        }
      }
    }

    final stats = <String, KpStat>{};
    for (final id in sub.graph.order) {
      final i = sub.graph.index[id]!;
      final mi = masteryInterval(res.theta[i] + delta, vars[i]);
      final node = sub.graph.byId[id]!;
      stats[id] = KpStat(
        id: id,
        name: node.name,
        branch: node.branch,
        level: node.level,
        m: mi.m,
        lo: mi.lo,
        hi: mi.hi,
        f: null,
        n: obsCount[i] ?? 0,
        observed: covered.contains(i),
        mRaw: sigmoid(res.theta[i]),
      );
    }

    final branches = branchStats(sub.graph, stats);
    final gaps = rankGaps(sub.graph, stats, threshold: 0.55, minObs: 1);
    final attr = attributeLoss(sub.graph, items, responses, stats);
    final attribution = attr.entries
        .map((e) => {
              'id': e.key,
              'name': sub.graph.byId[e.key]?.name ?? e.key,
              'loss': e.value.loss,
              'exposure': e.value.exposure,
              'rate': e.value.exposure > 0 ? e.value.loss / e.value.exposure : 0.0,
            })
        .where((x) => (x['loss'] as double) > 0.01)
        .toList()
      ..sort((a, b) => (b['loss'] as double).compareTo(a['loss'] as double));

    final observed = sub.graph.order.map((id) => stats[id]!).where((s) => s.observed).toList();
    var totalObs = 0;
    var correctObs = 0;
    for (final r in responses) {
      final it = items[r.itemIndex];
      if (it.parts != null) {
        totalObs += it.parts!.length;
        correctObs += (r.parts ?? const <bool>[]).where((x) => x).length;
      } else {
        totalObs += 1;
        correctObs += r.correct ? 1 : 0;
      }
    }
    final summary = summarize(graph: sub.graph, stats: stats);

    final thetaMap = <String, double>{};
    final sdMap = <String, double>{};
    for (final id in sub.graph.order) {
      final i = sub.graph.index[id]!;
      thetaMap[id] = res.theta[i];
      sdMap[id] = math.sqrt(vars[i] > 1e-6 ? vars[i] : 1e-6);
    }
    final snapshot = {
      'at': DateTime.now().millisecondsSinceEpoch,
      'subject': subjectId,
      'subjectName': sub.name,
      'scope': 'all',
      'coveredKps': [for (final n in covered) sub.graph.order[n]],
      'posterior': {'theta': thetaMap, 'sd': sdMap},
    };

    _stats[subjectId] = stats;
    _theta[subjectId] = res.theta;
    _reports[subjectId] = {
      'at': snapshot['at'],
      'subject': {'id': subjectId, 'name': sub.name},
      'scope': 'all',
      'delta': delta,
      'coveredKps': snapshot['coveredKps'],
      'overall': {
        'score': totalObs > 0 ? correctObs / totalObs : 0.0,
        'correctObs': correctObs,
        'totalObs': totalObs,
        'covered': covered.length,
        'ciMedian': _median([for (final s in observed) (s.hi - s.lo) / 2]),
        'meanMastery': observed.isEmpty ? 0.0 : observed.map((s) => s.m).reduce((a, b) => a + b) / observed.length,
        'states': {
          'missing': observed.where((s) => s.state == 'missing').length,
          'half': observed.where((s) => s.state == 'half').length,
          'unfamiliar': observed.where((s) => s.state == 'unfamiliar').length,
          'shaky': observed.where((s) => s.state == 'shaky').length,
          'mastered': observed.where((s) => s.state == 'mastered').length,
        },
      },
      'stats': {for (final e in stats.entries) e.key: e.value.toJson()},
      'branches': [for (final b in branches) b.toJson()],
      'gaps': [for (final g in gaps) g.toJson()],
      'attribution': attribution,
      'summary': summary,
      'snapshot': snapshot,
      'logCount': observations.length,
    };
  }

  /// 重新生成总结（可带考试目标 / 到期错题数）；不重新拟合。
  Map<String, dynamic>? summarizeSubject(String subjectId, {Map<String, dynamic>? goal, int dueCount = 0}) {
    final sub = subjects[subjectId];
    final stats = _stats[subjectId];
    if (sub == null || stats == null) return null;
    final s = summarize(graph: sub.graph, stats: stats, goal: goal, dueCount: dueCount);
    final r = _reports[subjectId];
    if (r != null) r['summary'] = s;
    return s;
  }

  Map<String, dynamic>? summarizeRecords(String subjectId, {int dueCount = 0}) {
    final sub = subjects[subjectId];
    final stats = _stats[subjectId];
    if (sub == null || stats == null) return null;
    return summarize(graph: sub.graph, stats: stats, dueCount: dueCount);
  }

  /// 薄弱知识点（按掌握度升序，仅已观测）。
  List<Map<String, dynamic>> weakKps(String subjectId, {int limit = 6, double threshold = 0.8}) {
    final stats = _stats[subjectId];
    if (stats == null) return [];
    final list = stats.values.where((s) => s.observed && s.m < threshold).toList()..sort((a, b) => a.m.compareTo(b.m));
    return [
      for (final s in list.take(limit))
        {
          'id': s.id,
          'name': s.name,
          'branch': s.branch,
          'mastery': s.m,
          'lo': s.lo,
          'hi': s.hi,
          'state': s.state,
          'stateLabel': s.stateLabel,
          'n': s.n,
        },
    ];
  }

  /// 给每日一题用的薄弱知识点名字（模型优先；没有则返回空）。
  List<String> dailyWeakNames(String subjectId, {int limit = 6}) {
    final gaps = (_reports[subjectId]?['gaps'] is List) ? (_reports[subjectId]!['gaps'] as List) : const [];
    final names = <String>[];
    for (final g in gaps) {
      if (g is Map && g['name'] != null) names.add('${g['name']}');
      if (names.length >= limit) break;
    }
    if (names.isNotEmpty) return names;
    return weakKps(subjectId, limit: limit).map((e) => '${e['name']}').toList();
  }

  /// 按知识点从题库挑练习（题型/难度靠近期望做对率 targetP）。
  List<Map<String, dynamic>> practice(
    String subjectId, {
    List<String> kps = const [],
    int count = 5,
    double targetP = 0.68,
  }) {
    final sub = subjects[subjectId];
    if (sub == null) return [];
    final theta = _theta[subjectId] ?? Float64List.fromList(computePrior(sub.graph, studentGrade: sub.studentGrade).mu);
    final target = kps.toSet();
    final rows = <Map<String, dynamic>>[];
    for (final p in sub.prepared) {
      final primary = p.parts != null ? p.parts!.map((e) => e.kp).toSet() : {sub.graph.order[p.cov.first.idx]};
      final all = p.parts != null ? p.parts!.map((e) => e.kp).toSet() : p.cov.map((c) => sub.graph.order[c.idx]).toSet();
      if (target.isNotEmpty && !all.any(target.contains)) continue;
      double expected;
      if (p.parts != null) {
        expected = p.parts!.map((part) => partProb(part, theta)).reduce((a, b) => a + b) / p.parts!.length;
      } else {
        expected = predict(p, theta, slip: 0.05);
      }
      rows.add({
        'item': Map<String, dynamic>.from(p.raw),
        'p': expected,
        'primaryHit': target.isEmpty || primary.any(target.contains),
        'origin': 'bank',
      });
    }
    rows.sort((a, b) {
      final pa = (a['primaryHit'] == true) ? 0 : 1;
      final pb = (b['primaryHit'] == true) ? 0 : 1;
      if (pa != pb) return pa - pb;
      return ((a['p'] as double) - targetP).abs().compareTo(((b['p'] as double) - targetP).abs());
    });
    return [
      for (final r in rows.take(count))
        {
          ...(r['item'] as Map<String, dynamic>),
          'origin': 'bank',
          'expectedP': double.parse((r['p'] as double).toStringAsFixed(3)),
        },
    ];
  }

  /// 可持久化状态：按学科的观测日志（重放即可恢复）。
  Map<String, dynamic> toJson() => {
    'v': 1,
    'subjects': {
      for (final e in _logs.entries)
        e.key: {
          'log': [for (final o in e.value) o.toJson()],
        },
    },
    'unmapped': _unmapped,
  };

  /// 从持久化状态恢复并重算。
  void restore(Map<String, dynamic> data) {
    final subs = data['subjects'];
    if (subs is Map) {
      for (final e in subs.entries) {
        final sid = '${e.key}';
        if (!subjects.containsKey(sid)) continue;
        final val = e.value;
        if (val is! Map) continue;
        final rawLog = val['log'];
        if (rawLog is! List) continue;
        final list = <Observation>[];
        for (final o in rawLog) {
          final obs = Observation.fromJson(o);
          if (obs != null) list.add(obs);
        }
        _logs[sid] = list;
        if (list.isNotEmpty) recompute(sid);
      }
    }
    final un = data['unmapped'];
    if (un is Map) {
      for (final e in un.entries) {
        if (e.value is List) {
          _unmapped['${e.key}'] = [for (final x in (e.value as List)) '$x'];
        }
      }
    }
  }

  /// 合并另一份快照里的观测（按 itemId 去重，每科只重算一次）；返回新增条数。
  /// 用于「合并导入」备份：保留本机观测，并补入备份中新增的观测。
  int merge(Map<String, dynamic> data) {
    var added = 0;
    final subs = data['subjects'];
    if (subs is Map) {
      for (final e in subs.entries) {
        final sid = '${e.key}';
        if (!subjects.containsKey(sid)) continue;
        final val = e.value;
        if (val is! Map) continue;
        final rawLog = val['log'];
        if (rawLog is! List) continue;
        final incoming = <Observation>[];
        for (final o in rawLog) {
          final obs = Observation.fromJson(o);
          if (obs != null) incoming.add(obs);
        }
        added += ingestMany(sid, incoming);
      }
    }
    final un = data['unmapped'];
    if (un is Map) {
      for (final e in un.entries) {
        if (e.value is List) {
          final cur = _unmapped.putIfAbsent('${e.key}', () => <String>[]);
          for (final x in (e.value as List)) {
            final s = '$x';
            if (s.isNotEmpty && !cur.contains(s)) cur.add(s);
          }
          if (cur.length > 40) cur.removeRange(0, cur.length - 40);
        }
      }
    }
    return added;
  }

  void clearSubject(String subjectId) {
    _logs.remove(subjectId);
    _reports.remove(subjectId);
    _stats.remove(subjectId);
    _theta.remove(subjectId);
  }
}

double _median(List<double> xs) {
  if (xs.isEmpty) return 0;
  final a = [...xs]..sort();
  final m = a.length ~/ 2;
  return a.length.isOdd ? a[m] : (a[m - 1] + a[m]) / 2;
}
