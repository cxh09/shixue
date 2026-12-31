import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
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

  testWidgets('我的页：帮助与反馈入口可打开，自助服务、搜索与常见问题可用',
      (WidgetTester tester) async {
    final app = await boot(tester);
    await openHelp(tester, app);

    expect(find.text('帮助与反馈'), findsWidgets);
    expect(find.byKey(const ValueKey('help-banner')), findsOneWidget);
    expect(find.byKey(const ValueKey('help-self-services')), findsOneWidget);
    expect(find.byKey(const ValueKey('help-faq-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('help-feedback-card')), findsOneWidget);

    // 自助服务：清除缓存给出提示
    await tester.tap(find.byKey(const ValueKey('help-action-cache')));
    await tester.pump();
    expect(app.toast.text, '已清除图片缓存');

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

  testWidgets('帮助与反馈：提交反馈后展示记录', (WidgetTester tester) async {
    final app = await boot(tester);
    await openHelp(tester, app);

    // 反馈表单在页面下方，先滚动到可见区域
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('help-feedback-submit')),
      300,
      scrollable: find
          .ancestor(
            of: find.byKey(const ValueKey('help-feedback-card')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('help-tag-卡顿')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('help-feedback-input')),
      '滑动列表时偶尔卡顿',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('help-feedback-submit')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(app.feedbacks.length, 1);
    expect(app.feedbacks.first['text'], '滑动列表时偶尔卡顿');
    expect(app.toast.text, '反馈已提交，感谢你的反馈');
    expect(find.byKey(const ValueKey('help-feedback-history')), findsOneWidget);
    expect(find.text('我的反馈 · 1 条'), findsOneWidget);
    expect(find.text('滑动列表时偶尔卡顿'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 4500));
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
