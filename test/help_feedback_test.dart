import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/manual.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

void main() {
  Future<AppState> boot(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    return app;
  }

  Future<void> openHelp(WidgetTester tester, AppState app) async {
    await tester.tap(find.text('我的').last, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byKey(const ValueKey('help-feedback-entry-row')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(app.sheet, 'help');
  }

  testWidgets('帮助与反馈：移除横幅与反馈卡，自助服务八项与常见问题可用', (WidgetTester tester) async {
    final app = await boot(tester);
    await openHelp(tester, app);

    expect(find.text('帮助与反馈'), findsWidgets);
    // 顶部问候横幅与底部问题反馈区已删除
    expect(find.byKey(const ValueKey('help-banner')), findsNothing);
    expect(find.byKey(const ValueKey('help-feedback-card')), findsNothing);
    expect(find.byKey(const ValueKey('help-feedback-history')), findsNothing);

    // 自助服务：新的八项入口
    expect(find.byKey(const ValueKey('help-self-services')), findsOneWidget);
    for (final key in [
      'settings',
      'memory',
      'data',
      'appearance',
      'ime',
      'deviceType',
      'feedback',
      'manual',
    ]) {
      expect(find.byKey(ValueKey('help-action-$key')), findsOneWidget);
    }
    for (final label in [
      '模型接入',
      '记忆管理',
      '储存空间',
      '外观设置',
      '输入法',
      '设备类型',
      '反馈与建议',
      '使用说明',
    ]) {
      expect(find.text(label), findsWidgets);
    }
    // 旧的入口文案已不在自助服务中
    expect(find.byKey(const ValueKey('help-action-cache')), findsNothing);
    expect(find.byKey(const ValueKey('help-action-history')), findsNothing);

    // 自助服务：模型接入跳转后返回仍回到帮助页
    await tester.tap(find.byKey(const ValueKey('help-action-settings')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(app.sheet, 'settings');
    app.closeSheet();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(app.sheet, 'help');

    // 分类切换与 FAQ 展开
    await tester.tap(find.byKey(const ValueKey('help-category-1')));
    await tester.pump();
    expect(find.text('单题批改和整卷批改有什么区别？'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('help-faq-0')));
    await tester.pump();
    expect(find.textContaining('单题批改用于一道题的逐步骤诊断'), findsOneWidget);

    // 搜索跨分类过滤（问题与答案均参与匹配）
    await tester.enterText(find.byKey(const ValueKey('help-search')), '评分细则');
    await tester.pump();
    expect(
      find.text('没有评分细则时为什么只显示全对 / 半对 / 全错？'),
      findsOneWidget,
    );
    expect(find.text('怎么接入 AI 模型？'), findsNothing);
    // 等待 toast 计时器结束，避免测试结束时残留定时器
    await tester.pump(const Duration(milliseconds: 4500));
  });

  testWidgets('设备类型：电脑模式开关可切换并保留返回栈', (WidgetTester tester) async {
    final app = await boot(tester);
    await openHelp(tester, app);

    await tester.tap(find.byKey(const ValueKey('help-action-deviceType')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.sheet, 'deviceType');
    expect(find.byKey(const ValueKey('device-type-card')), findsOneWidget);
    expect(app.pcActive, false);

    await tester.tap(find.byKey(const ValueKey('device-type-pc-switch')));
    await tester.pump();
    expect(app.pcActive, true);
    expect(app.toast.text, '电脑模式已开启');

    app.closeSheet();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.sheet, 'help');
    await tester.pump(const Duration(milliseconds: 4500));
  });

  testWidgets('反馈与建议：新页面可填写文字与提交，仅展示感谢状态不落盘', (WidgetTester tester) async {
    final app = await boot(tester);
    await openHelp(tester, app);

    await tester.tap(find.byKey(const ValueKey('help-action-feedback')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.sheet, 'feedback');
    expect(find.byKey(const ValueKey('feedback-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('feedback-add-image')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('feedback-tag-卡顿')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('feedback-input')),
      '滑动列表时偶尔卡顿',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('feedback-submit')));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byKey(const ValueKey('feedback-done')), findsOneWidget);
    expect(find.text('感谢你的反馈'), findsOneWidget);
    expect(app.toast.text, '反馈已提交，感谢你的反馈');
    expect(app.feedbacks, isEmpty);

    await tester.tap(find.byKey(const ValueKey('feedback-again')));
    await tester.pump();
    expect(find.byKey(const ValueKey('feedback-card')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 4500));
  });

  testWidgets('使用说明：章节内容完整，顶部章节可跳转滚动', (WidgetTester tester) async {
    final app = await boot(tester);
    expect(kManualChapters.length, greaterThanOrEqualTo(10));

    await openHelp(tester, app);
    await tester.tap(find.byKey(const ValueKey('help-action-manual')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.sheet, 'manual');
    expect(find.text('使用说明'), findsWidgets);
    expect(find.byKey(const ValueKey('manual-chapter-bar')), findsOneWidget);
    expect(find.textContaining('1. 快速开始'), findsOneWidget);
    expect(find.textContaining('第一次使用：接入 AI 模型'), findsOneWidget);

    final vertical = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(const ValueKey('manual-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(vertical.position.pixels, 0);

    // 横向章节栏滚动到靠后的章节并点击跳转
    final bar = find
        .descendant(
          of: find.byKey(const ValueKey('manual-chapter-bar')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('manual-chapter-storage')),
      120,
      scrollable: bar,
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('manual-chapter-storage')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(vertical.position.pixels, greaterThan(0));
    expect(find.textContaining('数据备份'), findsWidgets);
  });

  test('反馈记录随本机数据持久化恢复', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.submitFeedback('批改报告希望支持导出 PDF');
    await app.saveNow();

    final loaded = AppState();
    await loaded.init();
    expect(loaded.feedbacks.length, 1);
    expect(loaded.feedbacks.first['text'], '批改报告希望支持导出 PDF');
    expect(loaded.feedbacks.first['time'], isNotEmpty);
    app.dispose();
    loaded.dispose();
  });
}
