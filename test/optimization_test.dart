import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/engine.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

Future<AppState> _freshApp() async {
  await AppStore.clearData();
  final app = AppState();
  await app.init();
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('抽屉内容按 Tab 区分：答疑是会话列表，批改是批改记录', () async {
    final app = await _freshApp();
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '你好'),
      ChatMsg(role: 'user', text: '用导数判断单调性的步骤是什么？'),
      ChatMsg(role: 'ai', text: '先求导再看符号'),
    ];
    app.history = [
      HistoryEntry(
        kind: 'single',
        title: '单调性错题',
        time: DateTime.now().toIso8601String(),
        report: {'score': 6, 'fullScore': 12},
      ),
    ];

    expect(app.tab, 'ask');
    expect(app.askSessionList.length, 1);
    expect(app.askSessionList.first.title, contains('单调性'));
    expect(app.askSessionList.first.preview, contains('先求导'));

    // 新建会话后旧会话仍保留，可切回
    final oldId = app.askSessionList.first.id;
    app.newAskSession();
    expect(app.ask.messages.length, 1);
    expect(app.askSessionList.length, 1);
    app.openAskSession(oldId);
    expect(app.ask.messages.length, 3);
    expect(app.tab, 'ask');

    app.switchTab('correct');
    expect(app.history.length, 1);
    // 等待异步落盘完成，避免与下一个用例的清库互相覆盖
    await Future<void>.delayed(const Duration(milliseconds: 60));
    app.dispose();
  });

  test('启动默认进入第一个 Tab 答疑，且答疑是返回键根 Tab', () async {
    final app = await _freshApp();
    expect(app.tab, 'ask');
    expect(app.handleBack(), false);
    app.switchTab('mine');
    expect(app.handleBack(), true);
    expect(app.tab, 'ask');
    app.dispose();
  });

  test('旧 weak 字符串列表迁移为 WeakPoint，且 mastery=0.4', () {
    final m = Memory.fromJson({'weak': ['导数与单调性', '错位相减'], 'days': 3});
    expect(m.points.length, 2);
    expect(m.points.first.kp, '导数与单调性');
    expect(m.points.first.mastery, 0.4);
    expect(m.weak.contains('导数与单调性'), true);
    final j = m.toJson();
    expect((j['points'] as List).length, 2);
  });

  test('normalizeReport 解析 weakPoints', () {
    final r = normalizeReport({
      'score': 6,
      'fullScore': 12,
      'weakPoints': ['导数符号判断'],
      'knowledge': ['导数与单调性'],
    });
    expect(r.weakPoints, ['导数符号判断']);
  });

  test('演示模式下离线示例不写入统计、历史与薄弱点', () async {
    final app = await _freshApp();
    app.settings.demoMode = true;
    app.goCorrect('single');
    app.fillSampleForCurrent();
    await app.runSingle();
    expect(app.single.report!.offline, true);
    expect(app.history.isEmpty, true);
    expect(app.memory.checked, 0);
    expect(app.memory.days, 0);
    expect(app.memory.weak.isEmpty, true);
    app.dispose();
  });

  test('换一批排除当前三题，题库覆盖多学科', () async {
    final app = await _freshApp();
    final first = app.dailyList.map((q) => q.stem).toList();
    await app.nextDaily();
    final second = app.dailyList.map((q) => q.stem).toList();
    expect(first.toSet().intersection(second.toSet()).isEmpty, true);
    final pool = dailyPool();
    expect(pool.length >= 20, true);
    expect(pool.map((q) => q.subject).toSet().length >= 5, true);
    expect(pool.every((q) => q.answer.isNotEmpty), true);
    app.dispose();
  });

  test('能力门控：Dify 下整卷/讲题返回 llmOnly，单题可配置', () async {
    final app = await _freshApp();
    app.settings.mode = 'dify';
    app.settings.workflowKey = 'app-test';
    expect(app.capability('single'), 'noImage');
    expect(app.capability('exam'), 'llmOnly');
    expect(app.capability('tutor'), 'llmOnly');
    app.settings.mode = 'llm';
    app.settings.llmKey = 'sk-test';
    expect(app.capability('exam'), 'ok');
    app.dispose();
  });

  test('输入草稿写入快照并可恢复', () async {
    final app = await _freshApp();
    app.single.form.question = '草稿题目';
    app.exam.form.answers = '草稿作答';
    app.saveDraftSoon();
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final raw = await AppStore.readData();
    expect(raw, isNotNull);
    final j = jsonDecode(raw!) as Map<String, dynamic>;
    final drafts = j['drafts'] as Map<String, dynamic>;
    expect((drafts['single'] as Map)['question'], '草稿题目');
    expect((drafts['exam'] as Map)['answers'], '草稿作答');

    final restored = AppState();
    await restored.init();
    expect(restored.single.form.question, '草稿题目');
    expect(restored.exam.form.answers, '草稿作答');
    app.dispose();
    restored.dispose();
  });
}
