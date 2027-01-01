import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/overlays.dart';
import 'package:shixue_ai/responsive.dart';
import 'package:shixue_ai/scan.dart';
import 'package:shixue_ai/shell.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/tabs/daily.dart';
import 'package:shixue_ai/widgets.dart';

Future<AppState> bootTablet(WidgetTester tester,
    {Size logical = const Size(1280, 800)}) async {
  tester.view.physicalSize = logical * 2;
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final app = AppState();
  await tester.pumpWidget(ShixueApp(app));
  await tester.pump(const Duration(milliseconds: 350));
  return app;
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('平板横屏：使用左侧导航栏，四个 Tab 切换正常且无溢出',
      (WidgetTester tester) async {
    final app = await bootTablet(tester);
    expect(find.byKey(const ValueKey('root-nav-rail')), findsOneWidget);
    expect(find.byKey(const ValueKey('root-bottom-bar')), findsNothing);
    expect(find.byKey(const ValueKey('rail-ask')), findsOneWidget);
    expect(find.byKey(const ValueKey('rail-home')), findsOneWidget);
    expect(find.byKey(const ValueKey('rail-correct')), findsOneWidget);
    expect(find.byKey(const ValueKey('rail-mine')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('rail-home')));
    await settle(tester);
    expect(app.tab, 'home');
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('rail-ask')));
    await settle(tester);
    expect(app.tab, 'ask');
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('rail-mine')));
    await settle(tester);
    expect(app.tab, 'mine');
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('rail-correct')));
    await settle(tester);
    expect(app.tab, 'correct');
    expect(tester.takeException(), isNull);

    app.dispose();
  });

  testWidgets('只要横屏就启用平板端 UI（不看设备类型）', (WidgetTester tester) async {
    final app = await bootTablet(tester, logical: const Size(844, 390));
    expect(find.byKey(const ValueKey('root-nav-rail')), findsOneWidget);
    expect(find.byKey(const ValueKey('root-bottom-bar')), findsNothing);
    expect(tester.takeException(), isNull);
    app.dispose();
  });

  testWidgets('小屏横屏（词典笔 640x360）同样启用平板端 UI', (WidgetTester tester) async {
    final app = await bootTablet(tester, logical: const Size(640, 360));
    expect(find.byKey(const ValueKey('root-nav-rail')), findsOneWidget);
    expect(find.byKey(const ValueKey('root-bottom-bar')), findsNothing);
    expect(tester.takeException(), isNull);
    app.dispose();
  });

  testWidgets('只要竖屏就启用手机端 UI（不看设备类型）', (WidgetTester tester) async {
    final app = await bootTablet(tester, logical: const Size(800, 1280));
    expect(find.byKey(const ValueKey('root-bottom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('root-nav-rail')), findsNothing);
    expect(tester.takeException(), isNull);
    app.dispose();
  });

  testWidgets('运行中旋转屏幕：横竖屏切换实时切换平板/手机端 UI',
      (WidgetTester tester) async {
    final app = await bootTablet(tester, logical: const Size(800, 1280));
    // 竖屏：手机端底栏
    expect(find.byKey(const ValueKey('root-bottom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('root-nav-rail')), findsNothing);

    // 转为横屏：立即切换为平板端左侧导航
    tester.view.physicalSize = const Size(1280 * 2, 800 * 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('root-nav-rail')), findsOneWidget);
    expect(find.byKey(const ValueKey('root-bottom-bar')), findsNothing);

    // 再转回竖屏：恢复手机端底栏
    tester.view.physicalSize = const Size(800 * 2, 1280 * 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('root-bottom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('root-nav-rail')), findsNothing);
    expect(tester.takeException(), isNull);
    app.dispose();
  });

  testWidgets('平板横屏抽屉：主页面随抽屉一起右移，点蒙层可关闭',
      (WidgetTester tester) async {
    final app = await bootTablet(tester);
    final page = find.byType(RootTabs);
    expect(tester.getTopLeft(page).dx, closeTo(0, 0.5));

    // 抽屉面板宽 340（封顶），打开后主页面同步右移整幅面板宽度，与面板贴合无间隙
    final panelW = drawerPanelWidth(1280);
    expect(panelW, 340);
    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final mid = tester.getTopLeft(page).dx;
    expect(mid, greaterThan(20));
    expect(mid, lessThan(panelW - 5));
    await tester.pump(const Duration(milliseconds: 550));
    expect(find.byKey(const ValueKey('drawer-panel')), findsOneWidget);
    expect(tester.getTopLeft(page).dx, closeTo(panelW, 0.5));

    await tester.tapAt(const Offset(1000, 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(app.drawerOpen, isFalse);
    expect(find.byKey(const ValueKey('drawer-panel')), findsNothing);
    expect(tester.getTopLeft(page).dx, closeTo(0, 0.5));
    expect(tester.takeException(), isNull);

    app.dispose();
  });

  testWidgets('平板横屏：答疑推荐问题两列、用户气泡与函数图限宽',
      (WidgetTester tester) async {
    final app = await bootTablet(tester);
    app.switchTab('ask');
    await settle(tester);

    // 内容列宽与「个人资料」设置页一致（720），左右留白对称；
    // 横屏下消息列表铺满整屏，留白做成 ListView 的 padding（留白区也能拖动滚动）
    final listFinder = find.byType(ListView).first;
    final listPad = tester.widget<ListView>(listFinder).padding as EdgeInsets;
    expect(listPad.left, listPad.right, reason: '左右留白应对称');
    final listW = tester.getSize(listFinder).width;
    expect(
      listW - (listPad.left - 16) - (listPad.right - 16),
      closeTo(kSheetMaxWidth, 1.0),
      reason: '内容列宽应为 720',
    );

    // 首屏四条推荐问题为两列布局：前两条在同一行
    final p1 = tester.getTopLeft(find.text('用导数判断单调性的步骤是什么？'));
    final p2 = tester.getTopLeft(find.text('如何绘制二次函数 y=x²-2x-3 的图像？'));
    expect(p1.dy, closeTo(p2.dy, 1.0));
    expect(p1.dx, lessThan(p2.dx));
    expect(tester.takeException(), isNull);

    // 长文本用户气泡与函数图像均有最大宽度
    app.ask.messages.add(ChatMsg(role: 'user', text: '请详细讲一下这道函数题。' * 8));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '这是函数图像。', plot: 'quad'));
    app.touch();
    await settle(tester);
    // 大卡片输入框占高更多、消息区变矮：先滚回顶部检查用户气泡，再滚到底检查函数图
    final list = find.byType(ListView).first;
    await tester.drag(list, const Offset(0, 600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final bubble = find.byType(UserBubble);
    expect(bubble, findsOneWidget);
    final bubbleBox = find
        .descendant(of: bubble, matching: find.byType(ConstrainedBox))
        .first;
    expect(tester.getSize(bubbleBox).width, lessThanOrEqualTo(620.5));
    await tester.drag(list, const Offset(0, -600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final plot = find.byType(PlotCard);
    expect(plot, findsOneWidget);
    final plotBox = find
        .descendant(of: plot, matching: find.byType(ConstrainedBox))
        .first;
    expect(tester.getSize(plotBox).width, lessThanOrEqualTo(420.5));
    expect(tester.takeException(), isNull);

    app.dispose();
  });

  testWidgets('平板横屏：每日题卡两列，顶部分段控件固定宽度并居中',
      (WidgetTester tester) async {
    final app = await bootTablet(tester);
    app.switchTab('home');
    await settle(tester);

    final q1 = tester.getTopLeft(find.text('已知函数 f(x) = x³ − 3x，求 f(x) 的单调区间与极值。'));
    final q2 = tester.getTopLeft(find.text('求函数 y = ln(2x + 1) 的导数，并求曲线在 x = 0 处的切线方程。'));
    expect(q1.dy, closeTo(q2.dy, 1.0));
    expect(q1.dx, lessThan(q2.dx));
    expect(tester.takeException(), isNull);

    // 每日页顶部为「每日」标题，不再有推荐/记忆分段；顶部不再显示「拾学 AI」入口
    final daily = find.byType(DailyTab);
    expect(find.byKey(const ValueKey('daily-sub-switch')), findsNothing);
    expect(find.descendant(of: daily, matching: find.text('每日')), findsOneWidget);
    expect(find.descendant(of: daily, matching: find.text('拾学 AI')), findsNothing);

    // 刷新入口位于「今日推荐」标题行内（随列表滚动），不悬浮在题卡操作之上
    final refresh = find.byKey(const ValueKey('daily-refresh'));
    expect(refresh, findsOneWidget);
    expect(tester.getTopLeft(refresh).dy, lessThan(q1.dy));

    // 「记忆」入口已移到「我的」页
    app.switchTab('mine');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('memory-entry-row')));
    await settle(tester);
    expect(app.sheet, 'memory');
    expect(tester.takeException(), isNull);

    app.dispose();
  });

  testWidgets('平板横屏：应用页展示批改入口，进入后直接输入与提交，无每日一题入口',
      (WidgetTester tester) async {
    final app = await bootTablet(tester);
    app.switchTab('correct');
    await settle(tester);
    // 应用页：单题 / 全卷两个批改入口，不在首页直接堆表单
    expect(find.byKey(const ValueKey('app-single')), findsOneWidget);
    expect(find.byKey(const ValueKey('app-exam')), findsOneWidget);
    expect(find.text('题目'), findsNothing);
    expect(find.text('每日一题'), findsNothing);

    // 点击单题批改进入输入页：直接展示表单与提交按钮
    await tester.tap(find.byKey(const ValueKey('app-single')));
    await settle(tester);
    expect(app.correctMode, 'single');
    expect(app.correctView, 'input');
    expect(find.text('题目'), findsOneWidget);
    expect(find.text('你的作答'), findsOneWidget);
    expect(find.text('开始批改'), findsOneWidget);
    expect(find.text('每日一题'), findsNothing);
    expect(tester.takeException(), isNull);

    // 返回应用页，再进入全卷批改：表单改为整卷字段
    app.backToIdle();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('app-exam')));
    await settle(tester);
    expect(app.correctMode, 'exam');
    expect(app.correctView, 'input');
    expect(find.text('作答内容'), findsOneWidget);
    expect(find.text('开始批改'), findsOneWidget);
    expect(find.text('每日一题'), findsNothing);
    expect(tester.takeException(), isNull);
    app.dispose();
  });

  testWidgets('平板横屏：单题/整卷输入页双栏，报告页双栏，讲题页限宽',
      (WidgetTester tester) async {
    final app = await bootTablet(tester);
    // 该用例使用示例题目与离线示例报告，需要开启演示模式
    app.settings.demoMode = true;

    // 单题输入页
    app.goCorrect('single');
    await settle(tester);
    expect(find.text('单题答疑'), findsWidgets);
    final qPhoto = tester.getTopLeft(find.text('题目照片'));
    final answerLabel = tester.getTopLeft(find.text('你的作答'));
    final questionLabel = tester.getTopLeft(find.text('题目'));
    expect(answerLabel.dx, greaterThan(qPhoto.dx));
    expect(answerLabel.dx, greaterThan(questionLabel.dx));
    expect(answerLabel.dy, lessThan(questionLabel.dy));
    final startBtn = find.widgetWithText(CtaBtn, '开始批改');
    expect(startBtn, findsOneWidget);
    expect(tester.getSize(startBtn).width, lessThanOrEqualTo(420.5));
    expect(tester.takeException(), isNull);

    // 整卷输入页
    app.setCorrectMode('exam');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final ea = tester.getTopLeft(find.text('作答内容'));
    final er = tester.getTopLeft(find.text('评分回执 / 评分标准'));
    expect(er.dx, greaterThan(ea.dx));
    expect(tester.takeException(), isNull);

    // 单题报告页
    app.setCorrectMode('single');
    await tester.pump(const Duration(milliseconds: 200));
    app.goCorrect('single');
    await tester.pump(const Duration(milliseconds: 450));
    app.fillSampleForCurrent();
    final f = app.runSingle();
    await tester.pump(const Duration(milliseconds: 1200));
    await f;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.correctView, 'report');
    final errCard = tester.getTopLeft(find.text('错因分析'));
    final similarCard = tester.getTopLeft(find.text('相似题 · 举一反三'));
    expect(similarCard.dx, greaterThan(errCard.dx));
    expect(tester.getSize(find.widgetWithText(CtaBtn, '开始讲题')).width,
        lessThanOrEqualTo(420.5));
    expect(tester.takeException(), isNull);

    // 讲题页
    app.startTutor();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('AI 讲题'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 整卷报告页
    app.backToIdle();
    await tester.pump(const Duration(milliseconds: 450));
    app.goCorrect('exam');
    await tester.pump(const Duration(milliseconds: 450));
    app.fillSampleForCurrent();
    final f2 = app.runExam();
    await tester.pump(const Duration(milliseconds: 1200));
    await f2;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.correctView, 'report');
    final score = tester.getTopLeft(find.text('各小题分数'));
    final cause = tester.getTopLeft(find.text('错因一览'));
    expect(cause.dx, greaterThan(score.dx));
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });

  testWidgets('平板横屏：我的页与手机端一致竖直单列，设置页与表单限宽', (WidgetTester tester) async {
    final app = await bootTablet(tester);
    app.switchTab('mine');
    await settle(tester);
    // 内容列宽与「个人资料」设置页一致（720），卡片宽 688 且左右留白对称
    final frame = tester.widget<MaxWidthFrame>(find
        .ancestor(of: find.text('高三学习者'), matching: find.byType(MaxWidthFrame))
        .first);
    expect(frame.maxWidth, kSheetMaxWidth);
    final profileCard = find
        .ancestor(of: find.text('高三学习者'), matching: find.byType(CardBox))
        .first;
    expect(tester.getSize(profileCard).width, closeTo(kSheetMaxWidth - 32, 1.0));
    final profile = tester.getTopLeft(find.text('高三学习者'));
    final appearance = tester.getTopLeft(find.text('外观选项'));
    final about = tester.getTopLeft(find.text('关于软件'));
    expect(appearance.dy, greaterThan(profile.dy));
    expect(about.dy, greaterThan(appearance.dy));
    expect(tester.takeException(), isNull);

    app.openSheet('settings');
    await settle(tester);
    expect(find.text('模型接入'), findsOneWidget);
    final input = find.byType(MInput).first;
    expect(tester.getSize(input).width, lessThanOrEqualTo(720.5));
    expect(tester.takeException(), isNull);

    for (final name in ['appearance', 'profile', 'products', 'data']) {
      app.closeSheet();
      await settle(tester);
      app.openSheet(name);
      await settle(tester);
      expect(tester.takeException(), isNull);
    }

    app.dispose();
  });

  testWidgets('平板横屏：扫码结果卡片限宽，语音浮层按钮宽度固定',
      (WidgetTester tester) async {
    final app = AppState();
    app.onScanDetect('这是一段二维码文字');
    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(body: Stack(children: [ScanResultPanel(app)])),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('scan-result-card')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('scan-result-card'))).width,
        lessThanOrEqualTo(560.5));
    app.dispose();

    final app2 = await bootTablet(tester);
    app2.voice
      ..active = true
      ..phase = 'ready'
      ..target = 'ask';
    app2.touch();
    await settle(tester);
    final cancel = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '取消');
    final done =
        find.byWidgetPredicate((w) => w is Semantics && w.properties.label == '完成');
    expect(cancel, findsOneWidget);
    expect(done, findsOneWidget);
    expect(tester.getSize(cancel).width, closeTo(240, 0.5));
    expect(tester.getSize(done).width, closeTo(240, 0.5));
    expect(tester.takeException(), isNull);

    app2.cancelVoice();
    await settle(tester);
    app2.dispose();
  });
}
