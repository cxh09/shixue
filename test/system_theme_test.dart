import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/theme.dart';
import 'package:shixue_ai/store.dart';

void main() {
  testWidgets('外观面板提供跟随系统，选择后主题随平台亮度变化', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    // init 里有真实文件 I/O，必须放在 runAsync 里，否则 fake-async 下永远挂起
    await tester.runAsync(() async {
      await app.init();
    });
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    app.switchTab('mine');
    await tester.pump(const Duration(milliseconds: 420));

    // 从「我的」页进入外观选项，应看到三种显示模式
    await tester.tap(find.text('外观选项'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.sheet, 'appearance');
    expect(find.text('跟随系统'), findsOneWidget);
    expect(find.text('浅色'), findsOneWidget);
    expect(find.text('深色'), findsOneWidget);

    // 选「跟随系统」即时生效，且仍停留在外观选项页
    await tester.tap(find.byKey(const ValueKey('appearance-theme-system')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.settings.theme, 'system');
    expect(app.sheet, 'appearance');

    final dispatcher = tester.binding.platformDispatcher;
    expect(app.isDark, dispatcher.platformBrightness == Brightness.dark);

    // 系统切到深色：框架经 observer 通知，主题自动跟随
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    app.didChangePlatformBrightness();
    await tester.pump(const Duration(milliseconds: 120));
    expect(app.isDark, isTrue);
    expect(C.dark, isTrue);

    // 系统切回浅色
    dispatcher.platformBrightnessTestValue = Brightness.light;
    app.didChangePlatformBrightness();
    await tester.pump(const Duration(milliseconds: 120));
    expect(app.isDark, isFalse);
    expect(C.dark, isFalse);

    app.dispose();
  });

  testWidgets('全新安装默认跟随系统深浅色且默认使用系统键盘', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    addTearDown(app.dispose);
    expect(app.settings.theme, 'system');
    expect(app.settings.imeEnabled, isFalse);
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(
      () => dispatcher.platformBrightnessTestValue = Brightness.light,
    );

    dispatcher.platformBrightnessTestValue = Brightness.light;
    app.didChangePlatformBrightness();
    expect(app.isDark, isFalse);
    expect(C.dark, isFalse);

    dispatcher.platformBrightnessTestValue = Brightness.dark;
    app.didChangePlatformBrightness();
    expect(app.isDark, isTrue);
    expect(C.dark, isTrue);
    expect(app.ime.enabled, isFalse);
  });
}
