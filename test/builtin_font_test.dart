import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/theme.dart';

void main() {
  tearDown(() {
    setAppFontFamily(kSystemFont);
    C.setDark(true);
  });

  test('内置字体开关默认关闭，并随备份 JSON 往返保存', () {
    expect(Settings().useBuiltinFont, isFalse);
    expect(Settings.fromJson({}).useBuiltinFont, isFalse);

    final saved = Settings.fromJson(
      (Settings()..useBuiltinFont = true).toJson(),
    );
    expect(saved.useBuiltinFont, isTrue);
  });

  testWidgets('外观选项中可切换内置字体，并立即应用到全局主题和文字样式', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      tester
          .widget<MaterialApp>(find.byType(MaterialApp))
          .theme!
          .textTheme
          .bodyMedium!
          .fontFamily,
      kSystemFont,
    );
    expect(ts(14).fontFamily, kSystemFont);

    app.openAppearance();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('外观选项'), findsWidgets);
    expect(find.byKey(const ValueKey('builtin-font-switch')), findsOneWidget);
    expect(find.text('内置字体为 HarmonyOS Sans SC，随应用打包，离线可用。'), findsOneWidget);
    final strip = find.byKey(const ValueKey('builtin-font-switch'));
    await tester.ensureVisible(strip);
    await tester.pump();

    await tester.tap(find.descendant(of: strip, matching: find.text('内置字体')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(app.settings.useBuiltinFont, isTrue);
    expect(appFontFamily, kBuiltinFont);
    expect(ts(14).fontFamily, kBuiltinFont);
    expect(
      tester
          .widget<MaterialApp>(find.byType(MaterialApp))
          .theme!
          .textTheme
          .bodyMedium!
          .fontFamily,
      kBuiltinFont,
    );

    app.openAppearance();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    final strip2 = find.byKey(const ValueKey('builtin-font-switch'));
    await tester.ensureVisible(strip2);
    await tester.pump();
    await tester.tap(find.descendant(of: strip2, matching: find.text('系统字体')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(app.settings.useBuiltinFont, isFalse);
    expect(appFontFamily, kSystemFont);
    expect(ts(14).fontFamily, kSystemFont);

    app.dispose();
  });

  testWidgets('内置开关在「我的 → 外观选项」入口可访问', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    app.switchTab('mine');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    final row = find.byKey(const ValueKey('appearance-row'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 500));

    expect(app.sheet, 'appearance');
    expect(find.byKey(const ValueKey('builtin-font-switch')), findsOneWidget);
    expect(find.text('系统字体'), findsOneWidget);
    expect(find.text('内置字体'), findsOneWidget);
    app.dispose();
  });
}
