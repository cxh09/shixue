// 学习分析核心与 AppState 的接线测试：存错题 → 学情总结/薄弱点/练习计划、
// SM-2 间隔复习、快照与备份（整体恢复 / 合并导入 / 旧备份回填 / 历史单题回填）。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

Future<AppState> _freshApp() async {
  await AppStore.clearData();
  final app = AppState();
  await app.init();
  return app;
}

ReportItem _functionItem() => ReportItem(
  no: '1',
  stem: '求函数 f(x)=x²-2x 的单调区间',
  score: 2,
  fullScore: 10,
  knowledge: ['函数概念与性质', '导数与单调性极值'],
  weakPoints: ['函数概念与性质'],
  errors: [ReportError(title: '单调区间判断错误', detail: '未先求定义域')],
  tips: const ['先求导再判号'],
);

ReportItem _ellipseItem() => ReportItem(
  no: '2',
  stem: '求椭圆 x²/4+y²=1 的离心率',
  score: 6,
  fullScore: 10,
  knowledge: ['椭圆'],
  weakPoints: ['椭圆'],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('错题进入 learn_core：总结/薄弱点/练习计划、SM-2 与快照', () async {
    final app = await _freshApp();
    addTearDown(app.dispose);
    expect(app.learnCore.ready, isTrue, reason: '测试资产包应能加载 assets/learn_core');
    expect(app.learnCore.hasData, isFalse);
    expect(app.learnSummaryText, isEmpty);

    // 存入一道错题 → 两个知识点观测 → 重算 → 总结 / 薄弱点 / 练习计划
    expect(app.saveMistake(_functionItem()), isTrue);
    expect(app.learnCore.hasLog, isTrue);
    expect(app.learnCore.hasData, isTrue);
    expect(app.learnCore.observationCount, 1);
    expect(app.learnSummaryText, contains('【高中数学】'));
    expect(app.learnSummaryText, contains('函数概念与性质'));
    expect(app.learnWeakKps.any((w) => w['name'] == '函数概念与性质'), isTrue);
    expect(app.dueMistakeCount, 1);

    final plan = app.learnPracticePlan;
    expect(plan, isNotEmpty, reason: '总结应给出下一步练什么');
    final first = plan.first;
    final practice = app.learnPractice(
      subjectId: first['subjectId'] as String,
      kps: (first['kpIds'] as List).cast<String>(),
      count: 3,
    );
    expect(practice, isNotEmpty, reason: '应按薄弱知识点从题库挑出练习');
    expect(practice.length, lessThanOrEqualTo(3));

    // SM-2：新错题立即到期
    final m = app.mistakes.first;
    expect(m.isDue, isTrue);
    expect(m.interval, 0);
    expect(m.isSteady, isFalse);

    // 记住了 → 至少 1 天后；连续 3 次 → 已稳定
    app.markMistakeReview(m, correct: true);
    expect(app.mistakes.first.interval, greaterThanOrEqualTo(1));
    expect(app.mistakes.first.correctStreak, 1);
    expect(app.mistakes.first.isDue, isFalse);
    expect(app.dueMistakeCount, 0);
    app.markMistakeReview(app.mistakes.first, correct: true);
    app.markMistakeReview(app.mistakes.first, correct: true);
    expect(app.mistakes.first.isSteady, isTrue);

    // 还不会 → 间隔归零、10 分钟后再来
    app.markMistakeReview(app.mistakes.first, correct: false);
    expect(app.mistakes.first.interval, 0);
    expect(app.mistakes.first.correctStreak, 0);
    expect(app.mistakes.first.isDue, isFalse);
    expect(
      app.mistakes.first.dueAt,
      greaterThan(DateTime.now().millisecondsSinceEpoch),
    );

    // 本地快照包含 learnCore，可供启动恢复
    final snap = app.stSnapshot();
    expect(snap['learnCore'], isA<Map>());
    expect(snap['mistakes'], isA<List>());
    expect(app.learnCore.observationCount, 1, reason: '复习只更新 SM-2，不重复记观测');
  });

  test('备份导出/导入：整体恢复、旧备份回填、合并导入与历史单题回填', () async {
    final app = await _freshApp();
    addTearDown(app.dispose);
    expect(app.saveMistake(_functionItem()), isTrue);
    final logCount = app.learnCore.observationCount;
    expect(logCount, 1);

    final backup = app.buildBackupJson();
    final payload = jsonDecode(backup) as Map<String, dynamic>;
    expect(payload['learnCore'], isA<Map>());
    expect(payload['mistakes'], isA<List>());

    // 1) 新机整体导入：模型从备份恢复，不额外重复记观测
    final restored = await _freshApp();
    addTearDown(restored.dispose);
    expect(await restored.importBackupText(backup), isTrue);
    expect(restored.mistakes, hasLength(1));
    expect(restored.learnCore.hasLog, isTrue);
    expect(restored.learnCore.observationCount, logCount);
    expect(restored.learnSummaryText, contains('【高中数学】'));

    // 2) 不含 learnCore 的旧备份：导入后按错题本冷启动回填，重复回填幂等
    final legacy = Map<String, dynamic>.from(payload)..remove('learnCore');
    final upgraded = await _freshApp();
    addTearDown(upgraded.dispose);
    expect(await upgraded.importBackupText(jsonEncode(legacy)), isTrue);
    expect(upgraded.mistakes, hasLength(1));
    expect(upgraded.learnCore.hasLog, isTrue, reason: '旧备份应由错题本回填观测');
    expect(upgraded.learnCore.observationCount, logCount);
    expect(upgraded.learnSummaryText, isNotEmpty);
    expect(await upgraded.stBackfillLearnCore(), 0, reason: '重复回填不应新增观测');

    // 3) 合并导入：本机已有错题 + 另一台设备的备份（含 learnCore），两边的观测都保留
    final merged = await _freshApp();
    addTearDown(merged.dispose);
    expect(merged.saveMistake(_ellipseItem()), isTrue);
    expect(merged.learnCore.observationCount, 1);
    expect(await merged.importBackupText(backup), isTrue);
    expect(merged.mistakes, hasLength(2), reason: '合并导入应追加另一台设备的错题');
    expect(merged.learnCore.observationCount, 2, reason: '合并后应有两道错题的观测');
    expect(merged.learnSummaryText, contains('椭圆'));
    expect(merged.learnSummaryText, contains('函数概念与性质'));

    // 4) 历史单题批改回填（三档判定 → 得分率）
    final histApp = await _freshApp();
    addTearDown(histApp.dispose);
    histApp.history.add(
      HistoryEntry(
        id: 'h-backfill',
        kind: 'single',
        title: '历史批改',
        time: DateTime.now().toIso8601String(),
        report: {
          'score': 1,
          'fullScore': 1,
          'verdict': '全对',
          'knowledge': ['椭圆'],
          'weakPoints': <String>[],
          'errors': <Map<String, dynamic>>[],
        },
        form: {'question': '历史题'},
      ),
    );
    expect(await histApp.stBackfillLearnCore(), 1);
    final obs = histApp.learnCore.core!.logOf('math-m').single;
    expect(obs.kpIds, ['HM26']);
    expect(obs.correct, [true]);
    expect(await histApp.stBackfillLearnCore(), 0, reason: '历史回填应按 itemId 幂等');
  });
}
