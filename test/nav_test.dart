import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';

void main() {
  testWidgets('page stack + system back', (WidgetTester tester) async {
    tester.binding.window.physicalSizeTestValue = const Size(390 * 3, 844 * 3);
    tester.binding.window.devicePixelRatioTestValue = 3.0;
    addTearDown(() {
      tester.binding.window.clearPhysicalSizeTestValue();
      tester.binding.window.clearDevicePixelRatioTestValue();
    });

    final app = AppState();
    app.settings.demoMode = true;
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.tab, 'ask');
    expect(app.correctView, 'idle');

    // 首页 → 输入页（带前进动画）
    app.goCorrect('single');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.correctView, 'input');
    expect(find.text('开始批改'), findsOneWidget);
    expect(app.navStack.length, 1);

    // 系统返回键：输入页 → 首页
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.correctView, 'idle');
    expect(app.navStack.isEmpty, true);

    // 再进入并批改
    app.goCorrect('single');
    await tester.pump(const Duration(milliseconds: 420));
    app.fillSampleForCurrent();
    final f = app.runSingle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    await f;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.correctView, 'report');
    expect(app.navStack.last.view, 'input');

    // 报告 → 讲题
    app.startTutor();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.correctView, 'tutor');

    // 系统返回：讲题 → 报告
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.correctView, 'report');

    // 返回：报告 → 输入页（保留已填内容）
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.correctView, 'input');

    // 返回：输入页 → 首页
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.correctView, 'idle');

    // 切 Tab 动画
    app.switchTab('mine');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.tab, 'mine');

    // 系统返回：我的 → 根 Tab（答疑）
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.tab, 'ask');
    expect(app.correctView, 'idle');

    // 弹层返回：先关弹层，再退出
    app.openSettings();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.sheet, 'settings');
    expect(app.handleBack(), true);
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.sheet, '');
    expect(app.handleBack(), false);
  });
}
