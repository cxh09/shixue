import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/engine.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';

void main() {
  testWidgets('routes: reset / history / leave to daily', (WidgetTester tester) async {
    tester.binding.window.physicalSizeTestValue = const Size(390 * 3, 844 * 3);
    tester.binding.window.devicePixelRatioTestValue = 3.0;
    addTearDown(() {
      tester.binding.window.clearPhysicalSizeTestValue();
      tester.binding.window.clearDevicePixelRatioTestValue();
    });

    final app = AppState();
    // 该流程覆盖离线示例报告，需要开启演示模式
    app.settings.demoMode = true;
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    // 首页 → 输入 → 批改 → 报告
    app.goCorrect('single');
    await tester.pump(const Duration(milliseconds: 450));
    app.fillSampleForCurrent();
    final f = app.runSingle();
    await tester.pump(const Duration(milliseconds: 1200));
    await f;
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.correctView, 'report');
    expect(tester.takeException(), isNull);
    // 示例报告不再写入历史；这里补一条真实记录以验证历史打开流程
    expect(app.history.isEmpty, true);
    app.pushHistory(HistoryEntry(
      kind: 'single',
      title: '历史记录',
      time: DateTime.now().toIso8601String(),
      report: app.single.report!.toJson(),
      form: app.single.form.toJson(),
    ));

    // 报告 → 重新批改（应回到输入页，不报错）
    app.resetCurrent();
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.correctView, 'input');
    expect(find.text('开始批改'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 返回首页，再从抽屉历史打开记录
    app.backToIdle();
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.correctView, 'idle');
    expect(app.history.isNotEmpty, true);
    app.openHistoryItem(app.history.first);
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.correctView, 'report');
    expect(tester.takeException(), isNull);

    // 报告返回首页
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.correctView, 'idle');

    // 讲题 → 去每日一题（清栈切 Tab）
    app.goCorrect('single');
    await tester.pump(const Duration(milliseconds: 450));
    app.fillSampleForCurrent();
    final f2 = app.runSingle();
    await tester.pump(const Duration(milliseconds: 1200));
    await f2;
    await tester.pump(const Duration(milliseconds: 450));
    app.startTutor();
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.correctView, 'tutor');
    app.goHomeAfterSession();
    await tester.pump(const Duration(milliseconds: 500));
    expect(app.tab, 'home');
    expect(tester.takeException(), isNull);

    // 每日页练习 → 输入页，返回应回每日
    app.practiceDaily(dailyPool().first);
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.tab, 'correct');
    expect(app.correctView, 'input');
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.correctView, 'idle');
    expect(tester.takeException(), isNull);

    // 输入页切换单题/整卷（原地更新，不报错）
    app.goCorrect('single');
    await tester.pump(const Duration(milliseconds: 450));
    app.setCorrectMode('exam');
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.correctMode, 'exam');
    expect(tester.takeException(), isNull);

    // 等 Toast 计时器结束
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 500));
  });
}
