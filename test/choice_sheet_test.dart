import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/tabs/daily.dart';
import 'package:shixue_ai/theme.dart';
import 'package:shixue_ai/widgets.dart';

/// 模拟 Android 系统返回键
Future<void> popRoute(WidgetTester tester) async {
  final packet =
      const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
  await tester.binding.defaultBinaryMessenger
      .handlePlatformMessage('flutter/navigation', packet, (_) {});
}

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

  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 450));
  }

  testWidgets('外观模式：底部选择面板有收起/确认按钮，选浅色后点确认才生效',
      (WidgetTester tester) async {
    final app = await boot(tester);
    C.setDark(true);
    app.settings.theme = 'dark';
    app.touch();
    await settle(tester);

    app.switchTab('mine');
    await tester.pump(const Duration(milliseconds: 420));

    // 点击前不会切换：仍是深色
    expect(app.isDark, isTrue);
    await tester.tap(find.text('外观模式'));
    await settle(tester);

    // 弹出的是底部选择面板（含分段按钮条），左上角收起、右上角确认，不显示副标题
    expect(find.byType(ButtonStrip), findsOneWidget);
    expect(find.text('选择界面明暗外观，可跟随系统'), findsNothing);
    expect(find.byKey(const ValueKey('choice-sheet-close')), findsOneWidget);
    expect(find.byKey(const ValueKey('choice-sheet-confirm')), findsOneWidget);
    expect(app.isDark, isTrue);

    // 点选只切换高亮块，面板保持打开，主题不生效
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '浅色' && w.style?.fontSize == 14));
    await settle(tester);
    expect(find.byType(ButtonStrip), findsOneWidget);
    expect(app.isDark, isTrue);

    // 点右上角确认后才关闭面板并应用主题
    await tester.tap(find.byKey(const ValueKey('choice-sheet-confirm')));
    await settle(tester);
    expect(find.byType(ButtonStrip), findsNothing);
    expect(app.isDark, isFalse);
    expect(app.settings.theme, 'light');

    // 再打开，改选深色后点左上角收起：关闭面板但不应用修改
    await tester.tap(find.text('外观模式'));
    await settle(tester);
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '深色' && w.style?.fontSize == 14));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('choice-sheet-close')));
    await settle(tester);
    expect(find.byType(ButtonStrip), findsNothing);
    expect(app.settings.theme, 'light');
    expect(app.isDark, isFalse);

    app.dispose();
  });

  testWidgets('外观模式面板：切换选项时预览样式实时变化，确认前不应用',
      (WidgetTester tester) async {
    final app = await boot(tester);
    C.setDark(true);
    app.settings.theme = 'dark';
    app.touch();
    await settle(tester);
    app.switchTab('mine');
    await tester.pump(const Duration(milliseconds: 420));

    await tester.tap(find.text('外观模式'));
    await settle(tester);

    Color previewBg() {
      final box = tester.widget<Container>(find.byKey(const ValueKey('theme-preview')));
      return (box.decoration as BoxDecoration).color!;
    }

    // 初始选中深色：预览为深色背景
    expect(find.byKey(const ValueKey('theme-preview')), findsOneWidget);
    expect(previewBg(), const Color(0xFF111112));

    // 点选浅色：预览立即切为浅色，但主题尚未应用
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '浅色' && w.style?.fontSize == 14));
    await settle(tester);
    expect(previewBg(), const Color(0xFFF2F2F5));
    expect(app.isDark, isTrue);

    // 点选深色：预览切回深色
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '深色' && w.style?.fontSize == 14));
    await settle(tester);
    expect(previewBg(), const Color(0xFF111112));

    // 点选跟随系统：测试环境系统为浅色，预览显示浅色
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '跟随系统' && w.style?.fontSize == 14));
    await settle(tester);
    expect(previewBg(), const Color(0xFFF2F2F5));
    expect(app.isDark, isTrue);

    // 确认后才应用
    await tester.tap(find.byKey(const ValueKey('choice-sheet-confirm')));
    await settle(tester);
    expect(find.byType(ButtonStrip), findsNothing);
    expect(app.settings.theme, 'system');

    app.dispose();
  });

  testWidgets('每日页：顶部固定分段控件居中展示并直接切换「推荐 / 薄弱点」',
      (WidgetTester tester) async {
    final app = await boot(tester);
    app.switchTab('home');
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.dailySub, 'rec');

    // 分段控件固定宽度 168，水平居中；顶部已无「拾学 AI」入口按钮
    final sw = find.byKey(const ValueKey('daily-sub-switch'));
    expect(tester.getSize(sw).width, 168);
    expect(tester.getCenter(sw).dx, closeTo(195, 0.5));
    expect(
        find.descendant(of: find.byType(DailyTab), matching: find.text('拾学 AI')),
        findsNothing);

    // 直接点击切换，不再弹出选择面板
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '推荐' && w.style?.fontSize == 14));
    await settle(tester);
    expect(find.byType(ButtonStrip), findsNothing);
    expect(app.dailySub, 'rec');

    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '薄弱点' && w.style?.fontSize == 14));
    await settle(tester);
    expect(find.byType(ButtonStrip), findsNothing);
    expect(app.dailySub, 'weak');

    // 再点回「推荐」
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '推荐' && w.style?.fontSize == 14));
    await settle(tester);
    expect(app.dailySub, 'rec');
    expect(tester.getSize(sw).width, 168);
    expect(tester.takeException(), isNull);

    app.dispose();
  });

  testWidgets('批改页：点当前模式先弹面板，选「整卷批改」后才切换',
      (WidgetTester tester) async {
    final app = await boot(tester);
    app.goCorrect('single');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.correctMode, 'single');

    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '单题答疑' && w.style?.fontSize == 16));
    await settle(tester);
    expect(find.byType(ButtonStrip), findsOneWidget);
    expect(app.correctMode, 'single');

    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '整卷批改' && w.style?.fontSize == 14));
    await settle(tester);
    // 选中后面板保持打开，确认后才切换
    expect(find.byType(ButtonStrip), findsOneWidget);
    expect(app.correctMode, 'single');
    await tester.tap(find.byKey(const ValueKey('choice-sheet-confirm')));
    await settle(tester);
    expect(find.byType(ButtonStrip), findsNothing);
    expect(app.correctMode, 'exam');

    app.dispose();
  });

  testWidgets('面板打开时系统返回键先关闭面板，不穿透到后面的页面', (WidgetTester tester) async {
    final app = await boot(tester);
    app.goCorrect('single');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.correctView, isNot('idle'));

    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '单题答疑' && w.style?.fontSize == 16));
    await settle(tester);
    expect(find.byType(ButtonStrip), findsOneWidget);
    expect(openSheetCount, 1);

    // 第一次返回：只关闭面板，后面的批改子页面保持不动
    await popRoute(tester);
    await settle(tester);
    expect(find.byType(ButtonStrip), findsNothing);
    expect(openSheetCount, 0);
    expect(app.correctView, isNot('idle'));

    // 面板已关，再按返回才回退页面
    await popRoute(tester);
    await settle(tester);
    expect(app.correctView, 'idle');

    app.dispose();
  });

  test('setDevFps 显式设置开关，toggleDevFps 仍兼容取反', () {
    final app = AppState();
    expect(app.devFps, isFalse);
    app.setDevFps(true);
    expect(app.devFps, isTrue);
    app.toggleDevFps();
    expect(app.devFps, isFalse);
    app.dispose();
  });
}
