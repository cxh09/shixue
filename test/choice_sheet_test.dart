import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/tabs/daily.dart';
import 'package:shixue_ai/tabs/mine.dart';
import 'package:shixue_ai/theme.dart';
import 'package:shixue_ai/widgets.dart';

/// 模拟 Android 系统返回键
Future<void> popRoute(WidgetTester tester) async {
  final packet = const JSONMethodCodec().encodeMethodCall(
    const MethodCall('popRoute'),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    packet,
    (_) {},
  );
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

  testWidgets('外观选项页：显示模式、字体大小、内置字体在同一页，选中即生效', (WidgetTester tester) async {
    final app = await boot(tester);
    C.setDark(true);
    app.settings.theme = 'dark';
    app.touch();
    await settle(tester);

    app.switchTab('mine');
    await tester.pump(const Duration(milliseconds: 420));

    // 点击「外观选项」进入独立页，三项设置同页可见
    await tester.tap(find.text('外观选项'));
    await settle(tester);
    expect(app.sheet, 'appearance');
    expect(find.text('显示模式'), findsOneWidget);
    expect(find.text('字体大小'), findsOneWidget);
    expect(find.text('软件内置字体'), findsOneWidget);
    expect(find.text('外观效果'), findsOneWidget);
    expect(find.byKey(const ValueKey('glass-effect-switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('appearance-theme-dark')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('appearance-theme-light')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('appearance-theme-system')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('font-scale-switch')), findsOneWidget);
    expect(find.byKey(const ValueKey('builtin-font-switch')), findsOneWidget);

    // 显示模式：点浅色即时生效，无需确认，页面不关闭
    await tester.tap(find.byKey(const ValueKey('appearance-theme-light')));
    await settle(tester);
    expect(app.isDark, isFalse);
    expect(app.settings.theme, 'light');
    expect(app.sheet, 'appearance');

    // 跟随系统
    await tester.tap(find.byKey(const ValueKey('appearance-theme-system')));
    await settle(tester);
    expect(app.settings.theme, 'system');

    // 外观效果：毛玻璃效果（默认）⇄ 纯透明遮罩，选中即切换性能模式并持久化
    final glassStrip = find.byKey(const ValueKey('glass-effect-switch'));
    await tester.ensureVisible(glassStrip);
    await tester.pump();
    expect(
      find.descendant(of: glassStrip, matching: find.text('纯透明遮罩')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: glassStrip, matching: find.text('毛玻璃效果')),
      findsOneWidget,
    );
    expect(app.settings.perfMode, isFalse);
    expect(find.byKey(const ValueKey('glass-effect-desc')), findsOneWidget);
    // 先切到纯透明遮罩再切回毛玻璃：默认值即毛玻璃，直接点它不触发回调
    await tester.tap(
      find.descendant(of: glassStrip, matching: find.text('纯透明遮罩')),
    );
    await settle(tester);
    expect(app.settings.perfMode, isTrue);
    expect(C.perfMode, isTrue);
    await tester.tap(
      find.descendant(of: glassStrip, matching: find.text('毛玻璃效果')),
    );
    await settle(tester);
    expect(app.settings.perfMode, isFalse);
    expect(C.perfMode, isFalse);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('glass-effect-desc'))).data,
      contains('当前为毛玻璃效果'),
    );
    await tester.tap(
      find.descendant(of: glassStrip, matching: find.text('纯透明遮罩')),
    );
    await settle(tester);
    expect(app.settings.perfMode, isTrue);
    expect(C.perfMode, isTrue);

    // 字体大小：点「大」即时生效并持久化档位
    final strip = find.byKey(const ValueKey('font-scale-switch'));
    await tester.ensureVisible(strip);
    await tester.pump();
    await tester.tap(find.descendant(of: strip, matching: find.text('大')));
    await settle(tester);
    expect(app.settings.fontScale, 1.2);
    expect(find.text('当前：大'), findsOneWidget);

    app.dispose();
  });

  testWidgets('字体大小：切换档位会改变全局文字缩放，异常值吸附到最近档位', (WidgetTester tester) async {
    final app = await boot(tester);
    await settle(tester);
    double scale() {
      final ctx = tester.element(find.byType(MineTab, skipOffstage: false));
      return MediaQuery.of(ctx).textScaler.scale(1);
    }

    expect(scale(), closeTo(1.1, 0.001));

    app.setFontScale(1.35);
    await settle(tester);
    expect(app.settings.fontScale, 1.35);
    expect(scale(), closeTo(1.35, 0.001));

    // 仅接受约定档位：0.95 吸附到 1.0，9 吸附到 1.35
    app.setFontScale(0.95);
    expect(app.settings.fontScale, 1.0);
    app.setFontScale(9);
    expect(app.settings.fontScale, 1.35);

    app.dispose();
  });

  test('字号设置随备份 JSON 往返保存，旧数据缺省为标准 1.1', () {
    expect(Settings().fontScale, 1.1);
    expect(Settings.fromJson({}).fontScale, 1.1);
    final saved = Settings.fromJson((Settings()..fontScale = 1.35).toJson());
    expect(saved.fontScale, 1.35);
  });

  testWidgets('记忆入口移到「我的」页：进入独立记忆页，每日页不再有推荐/记忆分段', (WidgetTester tester) async {
    final app = await boot(tester);
    app.switchTab('home');
    await tester.pump(const Duration(milliseconds: 420));
    expect(find.byKey(const ValueKey('daily-sub-switch')), findsNothing);
    expect(
      find.descendant(of: find.byType(DailyTab), matching: find.text('每日')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(DailyTab), matching: find.text('拾学 AI')),
      findsNothing,
    );

    app.switchTab('mine');
    await settle(tester);
    final entry = find.byKey(const ValueKey('memory-entry-row'));
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await settle(tester);
    expect(app.sheet, 'memory');
    expect(find.text('个人描述'), findsOneWidget);
    expect(find.text('薄弱点信息'), findsOneWidget);
    expect(find.byType(ButtonStrip), findsNothing);

    app.goBack();
    await settle(tester);
    expect(app.sheet, '');
    expect(tester.takeException(), isNull);

    app.dispose();
  });

  testWidgets('批改页：点当前模式先弹面板，选「整卷批改」后才切换', (WidgetTester tester) async {
    final app = await boot(tester);
    app.goCorrect('single');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(app.correctMode, 'single');

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is Text && w.data == '单题答疑' && w.style?.fontSize == 16,
      ),
    );
    await settle(tester);
    expect(find.byType(ButtonStrip), findsOneWidget);
    expect(app.correctMode, 'single');

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is Text && w.data == '整卷批改' && w.style?.fontSize == 14,
      ),
    );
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

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is Text && w.data == '单题答疑' && w.style?.fontSize == 16,
      ),
    );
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
