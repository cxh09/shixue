// 学习分析核心自测（纯 Dart，无 Flutter 依赖）。
// 运行：dart tool/learn_core_selftest.dart
// 也可被 test/learn_core_test.dart 包进 flutter test。
// 为了让独立自测在未执行 pub get 时也能运行，这里对 lib 使用相对导入。
// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import '../lib/learn_core/learn_core.dart';
import '../lib/learn_core/learn_graph.dart';
import '../lib/learn_core/learn_mistakes.dart';
import '../lib/learn_core/learn_model.dart';
import '../lib/learn_core/learn_select.dart';
import '../lib/learn_core/learn_summary.dart';
import '../lib/learn_core_adapter.dart';

int _pass = 0;
int _fail = 0;

void _ok(bool cond, String msg) {
  if (cond) {
    _pass++;
  } else {
    _fail++;
    stderr.writeln('FAIL: $msg');
  }
}

Future<String> _fileLoader(String p) => File(p).readAsString();

const _hsIds = {'math-m', 'physics-m', 'chemistry-m', 'biology-m'};

Future<void> runLearnCoreChecks() async {
  _pass = 0;
  _fail = 0;

  // 0. 读取资产（4 个高中学科）
  final core = await LearnCore.fromLoader(_fileLoader, base: 'assets/learn_core', onlyIds: _hsIds);
  _ok(core.subjectIds.length == 4, '载入 4 个高中学科（实际 ${core.subjectIds.length}）');
  final math = core.subject('math-m')!;
  _ok(math.graph.nodes.length == 40, '数学知识图 40 点');
  _ok(math.rawItems.length == 50, '数学题库 50 题');
  _ok(math.prepared.length == 50, '题库可解析 50 题');
  _ok(math.graph.order.length == 40, '拓扑序完整');

  // 1. 知识图先验
  final prior = computePrior(math.graph, studentGrade: 11);
  _ok(prior.mu.length == 40 && prior.sigma.every((s) => s > 0), '先验向量');
  final finite = prior.mu.every((x) => x.isFinite);
  _ok(finite, '先验 mu 全为有限数');

  // 2. 知识点匹配
  final m1 = core.matchKp('math-m', '导数与单调性');
  _ok(m1 != null && m1.id == 'HM35', '匹配「导数与单调性」→ HM35（实际 ${m1?.id}）');
  final m2 = core.matchKp('math-m', '椭圆');
  _ok(m2 != null && m2.id == 'HM26', '精确匹配「椭圆」→ HM26');
  _ok(core.matchKp('math-m', '完全不存在的知识点') == null, '无关名字不匹配');
  final mm = core.matchNames('math-m', ['椭圆', '双曲线', '未知知识点XYZ']);
  _ok(mm.length == 2 && mm.any((x) => x.id == 'HM26') && mm.any((x) => x.id == 'HM27'), '批量匹配去重');
  _ok(core.unmappedNames('math-m').contains('未知知识点XYZ'), '未匹配名字被记录');

  // 3. 批改回写 → 观测
  final now = DateTime.now().millisecondsSinceEpoch;
  final r1 = reportToObservation(
    core,
    ReportInput(
      subject: '数学',
      knowledge: ['导数与单调性极值', '函数零点与二分法'],
      weakPoints: ['导数与单调性极值'],
      ratio: 0.7,
      id: 'r1',
      atMs: now,
    ),
  );
  _ok(r1 != null && r1.subjectId == 'math-m', '报告 → 数学观测');
  _ok(r1!.observation.kpIds.length == 2, '匹配到 2 个知识点');
  _ok(r1.observation.correct.contains(false) && r1.observation.correct.contains(true), '薄弱点记错、其余记对');
  core.ingest(r1.subjectId, r1.observation);
  final logLen = core.logOf('math-m').length;
  core.ingest(r1.subjectId, r1.observation);
  _ok(core.logOf('math-m').length == logLen, '重复 ingest 幂等');
  _ok(core.report('math-m') != null, '观测后生成报告');
  final rep1 = core.report('math-m')!;
  _ok((rep1['stats'] as Map).length == 40, '报告含 40 个知识点');
  final st = core.stats('math-m');
  _ok(st['HM35']!.observed && st['HM08']!.observed, '两个点已观测');
  _ok(st['HM35']!.state == 'missing' || st['HM35']!.state == 'half', '薄弱点状态为不会/半会（实际 ${st['HM35']!.state}）');
  _ok((rep1['summary'] as Map)['text'].toString().contains('本轮覆盖'), '总结文本生成');
  _ok((rep1['summary'] as Map)['llmPrompt'].toString().contains('结构化诊断数据'), 'LLM 提示词生成');

  // 4. 不同得分率
  final r2 = reportToObservation(
    core,
    ReportInput(knowledge: ['椭圆', '双曲线'], weakPoints: ['椭圆'], ratio: 0.9, id: 'r2', atMs: now + 1),
  )!;
  _ok(r2.observation.correct.every((x) => x), '≥0.85 全对');
  core.ingest('math-m', r2.observation);
  final r3 = reportToObservation(
    core,
    ReportInput(knowledge: ['直线与圆锥曲线'], weakPoints: [], ratio: 0.3, id: 'r3', atMs: now + 2),
  )!;
  _ok(r3.observation.correct.every((x) => !x), '<0.6 全错');
  core.ingest('math-m', r3.observation);

  // 5. 跨学科推断（物理错题）
  final mIn = mistakeToObservation(
    core,
    MistakeInput(knowledge: '牛顿运动定律、动能定理', weakPoint: '动能定理', id: 'mk1', atMs: now + 3),
  );
  _ok(mIn != null && mIn.subjectId == 'physics-m', '物理错题推断学科（实际 ${mIn?.subjectId}）');
  core.ingest(mIn!.subjectId, mIn.observation);
  _ok(core.report('physics-m') != null, '物理报告生成');
  _ok(core.stats('physics-m').values.any((s) => s.observed), '物理有观测点');

  // 6. 每日薄弱点 / 练习推荐
  final weakNames = core.dailyWeakNames('math-m');
  _ok(weakNames.isNotEmpty, '每日薄弱点非空');
  final weak = core.weakKps('math-m', limit: 5);
  _ok(weak.isNotEmpty && (weak.first['state'] as String).isNotEmpty, '薄弱点列表带状态');
  final practice = core.practice('math-m', kps: [weak.first['id'] as String], count: 5);
  _ok(practice.length <= 5, '练习数量限制');
  if (practice.isNotEmpty) {
    _ok(practice.every((it) => it['origin'] == 'bank' && it['expectedP'] is num), '练习带 origin/expectedP');
    final primary = practice.first['parts'] is List
        ? [for (final p in practice.first['parts']) p['kp']]
        : [for (final c in practice.first['cov']) c['kp']];
    _ok(primary.contains(weak.first['id']), '练习命中目标知识点');
  }

  // 7. 序列化 / 恢复（重放日志）
  final dump = core.toJson();
  final core2 = await LearnCore.fromLoader(_fileLoader, base: 'assets/learn_core', onlyIds: _hsIds);
  core2.restore(dump);
  _ok(core2.report('math-m') != null && core2.report('physics-m') != null, '恢复后报告存在');
  _ok(core2.logOf('math-m').length == core.logOf('math-m').length, '恢复后日志条数一致');
  _ok(
    (core2.dailyWeakNames('math-m').join(',') == core.dailyWeakNames('math-m').join(',')),
    '恢复后薄弱点一致',
  );

  // 7b. 合并快照 / 批量写入（备份合并导入与历史回填用）
  final dupMerged = core2.merge(dump);
  _ok(dupMerged == 0 && core2.logOf('math-m').length == core.logOf('math-m').length, '合并相同快照不重复记');
  final core4 = await LearnCore.fromLoader(_fileLoader, base: 'assets/learn_core', onlyIds: _hsIds);
  final extra = reportToObservation(
    core4,
    ReportInput(knowledge: ['椭圆'], weakPoints: [], ratio: 0.9, id: 'merge-new', atMs: now + 5),
  )!;
  final nBatch = core4.ingestMany('math-m', [extra.observation, extra.observation]);
  _ok(nBatch == 1 && core4.logOf('math-m').length == 1, 'ingestMany 同批去重');
  _ok(core4.ingestMany('math-m', [extra.observation]) == 0, 'ingestMany 重复调用幂等');
  final beforeMerge = core2.logOf('math-m').length;
  _ok(core2.merge(core4.toJson()) == 1 && core2.logOf('math-m').length == beforeMerge + 1, 'merge 补入新观测');
  _ok(core2.merge(core4.toJson()) == 0 && core2.logOf('math-m').length == beforeMerge + 1, 'merge 重复调用幂等');

  // 8. 总结（带考试目标 / 到期错题）
  final sGoal = summarize(
    graph: math.graph,
    stats: core.stats('math-m'),
    goal: {'examAt': now + 30 * 86400000, 'minutesPerDay': 45},
    dueCount: 2,
    nowMs: now,
  );
  _ok((sGoal['text'] as String).contains('距考试 30 天'), '总结含考试倒计时');
  _ok((sGoal['text'] as String).contains('错题本到期的 2 题'), '总结含到期错题建议');
  _ok(sGoal['forecast'] != null && (sGoal['forecast'] as Map)['verdict'] is String, '总结含 forecast');
  _ok((sGoal['nextActions'] as List).isNotEmpty, '总结含 nextActions');

  // 9. 跨会话对比
  final snap1 = core.report('math-m')!['snapshot'] as Map<String, dynamic>;
  final snap2 = core2.report('math-m')!['snapshot'] as Map<String, dynamic>;
  final cmp = compareSessions(snap1, snap2, math.graph);
  _ok((cmp['shared'] as int) > 0, '跨会话对比有共同点');

  // 10. SM-2 间隔复习
  final s0 = initialSchedule(now);
  _ok(s0.interval == 0 && s0.dueAtMs == now, '新错题立即到期');
  final s1 = reviewSchedule(s0, true, now);
  _ok(s1.interval >= 1 && s1.dueAtMs > now + 12 * 3600000, '答对 → 至少 1 天后');
  final s2 = reviewSchedule(s1, true, now);
  _ok(s2.interval >= s1.interval, '连续答对 → 间隔不回退');
  final s3 = reviewSchedule(s2, true, now);
  _ok(isSteady(s3.correctStreak), '连续 3 次 → 已稳定');
  final sBad = reviewSchedule(s1, false, now);
  _ok(sBad.interval == 0 && sBad.dueAtMs == now + 10 * 60000, '答错 → 10 分钟后再来');
  _ok(isDue(sBad.dueAtMs, now + 10 * 60000), '到期判定');

  // 11. 引擎底层：fit / 选择 / 区间
  final items = math.prepared;
  final vars0 = [for (final s in prior.sigma) s * s];
  final picked = selectGreedy(items, 10, prior.mu, vars0);
  _ok(picked.length == 10 && picked.map((e) => e.id).toSet().length == 10, 'selectGreedy 10 道不重复');
  final responses = <GradedResponse>[];
  for (var i = 0; i < picked.length; i++) {
    final it = picked[i];
    final g = gradedFromAnswer(it, it.parts != null ? [for (final p in it.parts!) p.answer] : it.raw['answer']);
    responses.add(GradedResponse(itemIndex: i, correct: g.correct, parts: g.parts, choice: g.choice));
  }
  final fitRes = fit(math.graph, picked, responses, prior);
  _ok(fitRes.theta.length == 40 && fitRes.theta.every((x) => x.isFinite), 'fit 输出有限 theta');
  final vars = posteriorVar(math.graph, picked, responses, fitRes.theta, prior);
  _ok(vars.every((v) => v > 0 && v.isFinite), '后验方差为正');
  final mi = masteryInterval(fitRes.theta[0], vars[0]);
  _ok(mi.lo <= mi.m && mi.m <= mi.hi && mi.lo >= 0 && mi.hi <= 1, '掌握度区间合法');
  final delta = calibrateOffset(picked, responses, fitRes.theta, 0.05);
  _ok(delta.isFinite && delta.abs() <= 4, '整体偏移 δ 在合理范围');

  // 12. 适配层汇总
  final combined = combinedSummaryText(core, dueCount: 2);
  _ok(combined.contains('【高中数学】'), '合并总结含高中数学');
  _ok(combinedWeakKps(core).isNotEmpty, '合并薄弱点非空');
  final plan = combinedPracticePlan(core);
  _ok(plan.isNotEmpty && plan.first['subjectId'] != null, '合并练习计划');
  _ok(combinedDailyWeak(core).isNotEmpty, '合并每日薄弱点');
  _ok(weakNameHits('导数与单调性', ['导数与单调性极值']), '薄弱点名称包含匹配');
  _ok(!weakNameHits('椭圆', ['函数概念与性质']) && !weakNameHits('', ['椭圆']), '薄弱点名称不误匹配');

  stdout.writeln('learn_core 自测：$_pass 通过，$_fail 失败');
  if (_fail > 0) throw StateError('learn_core 自测失败 $_fail 项');
}

/// 用「题目 + 原始答案」构造一条 GradedResponse（与 JS 版判分等价）。
GradedResponse gradedFromAnswer(PreparedItem item, dynamic answer) {
  if (item.parts != null) {
    final answers = answer is List ? answer : [answer];
    final parts = <bool>[];
    for (var k = 0; k < item.parts!.length; k++) {
      parts.add(_same(answers.length > k ? answers[k] : null, item.parts![k].answer));
    }
    return GradedResponse(itemIndex: item.rawIndex, correct: parts.every((x) => x), parts: parts);
  }
  final choice = answer is String ? answer : (answer is Map ? answer['choice'] : null);
  return GradedResponse(itemIndex: item.rawIndex, correct: choice == item.raw['answer'], choice: choice is String ? choice : null);
}

bool _same(dynamic a, dynamic b) {
  String norm(dynamic s) => '${s ?? ''}'.trim().replaceAll(RegExp(r'[，,。\s]'), '').replaceAll('−', '-');
  if (norm(a) == norm(b)) return true;
  final na = double.tryParse(norm(a));
  final nb = double.tryParse(norm(b));
  return na != null && nb != null && (na - nb).abs() < 1e-6;
}
