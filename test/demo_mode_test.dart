import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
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

  test('未开启演示模式：未配置 API 时答疑直接报错，不生成示例回复与图像', () async {
    final app = await _freshApp();
    expect(app.demoMode, isFalse);

    await app.sendAsk('怎么求导数？');
    // 最后一条 AI 消息是错误卡片，而非示例回复
    final last = app.ask.messages.last;
    expect(last.role, 'ai');
    expect(last.error, isTrue);
    expect(last.text, '未配置API');
    expect(last.plot, isNull);
    expect(last.note, isEmpty);
    expect(app.toast.text, contains('请求失败'));
    // 错误消息不作为会话摘要展示
    expect(app.askSessionList, hasLength(1));
    expect(app.askSessionList.first.title, '怎么求导数？');
    expect(app.askSessionList.first.preview, isEmpty);
    app.dispose();
  });

  test('未开启演示模式：未配置 API 时批改直接报错并停留在输入页', () async {
    final app = await _freshApp();
    app.goCorrect('single');
    // 示例数据入口在非演示模式下不可用
    app.fillSampleForCurrent();
    expect(app.single.form.question, isEmpty);
    app.single.form.question = '已知 f(x)=x²，求 f\'(1)。';
    app.single.form.answer = 'f\'(x)=2x，f\'(1)=2。';
    await app.runSingle();
    expect(app.correctView, 'input');
    expect(app.single.report, isNull);
    expect(app.single.requestError, '未配置API');
    expect(app.history, isEmpty);
    expect(app.toast.text, contains('批改失败'));

    app.setCorrectMode('exam');
    app.exam.form.answers = '1. A';
    app.exam.form.rubric = '每题 5 分';
    await app.runExam();
    expect(app.correctView, 'input');
    expect(app.exam.report, isNull);
    expect(app.exam.requestError, '未配置API');
    app.dispose();
  });

  test('未开启演示模式：讲题与相似题请求失败时报错而非示例数据', () async {
    final app = await _freshApp();
    app.single.report = SingleReport(score: 8, fullScore: 10, comment: '示例报告');
    app.single.chat = [ChatMsg(role: 'ai', text: '批改完成')];
    await app.askTutor('为什么？');
    final err = app.single.chat.last;
    expect(err.error, isTrue);
    expect(err.text, '未配置API');
    expect(app.toast.text, contains('请求失败'));

    await app.generateSimilar();
    expect(app.single.report!.similar, isEmpty);
    expect(app.single.similarLoading, isFalse);
    expect(app.toast.text, '未配置API');
    app.dispose();
  });

  test('开启演示模式：允许使用本地示例回复与示例报告', () async {
    final app = await _freshApp();
    app.settings.demoMode = true;

    await app.sendAsk('介绍一下导数');
    final last = app.ask.messages.last;
    expect(last.error, isFalse);
    expect(last.text, isNotEmpty);
    expect(last.note, contains('本地示例回复'));

    app.goCorrect('single');
    app.fillSampleForCurrent();
    expect(app.single.form.question, isNotEmpty);
    await app.runSingle();
    expect(app.correctView, 'report');
    expect(app.single.report, isNotNull);
    expect(app.single.report!.offline, isTrue);
    expect(app.history, isEmpty);
    app.dispose();
  });

  test('开发者选项：演示模式可开关；关闭开发者选项时同步关闭演示模式', () async {
    final app = await _freshApp();
    app.toggleDevMode(value: true);
    expect(app.devMode, isTrue);
    app.setDemoMode(true);
    expect(app.demoMode, isTrue);
    expect(app.settings.toJson()['demoMode'], true);

    app.toggleDevMode(value: false);
    expect(app.devMode, isFalse);
    expect(app.demoMode, isFalse);
    app.dispose();
  });

  testWidgets('开发者选项页面提供演示模式开关', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    app.toggleDevMode(value: true);
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    app.openSheet('dev');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('演示模式'), findsOneWidget);
    expect(find.text('已关闭'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('dev-demo-row')));
    await tester.pumpAndSettle();
    expect(find.text('演示模式'), findsWidgets);
    await tester.tap(find.text('开启').last);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.byKey(const ValueKey('choice-sheet-confirm')));
    await tester.pumpAndSettle();
    expect(app.demoMode, isTrue);
    app.dispose();
  });
}
