import 'package:shixue_ai/transitions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/shell.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/theme.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

ThemeData _appTheme(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).theme!;

void main() {
  tearDown(() {
    // 复位全局 C.dark，避免污染其他测试
    C.setDark(true);
  });

  testWidgets('深色模式注入 TDesign token 且保留现有 ThemeData 字段', (
    WidgetTester tester,
  ) async {
    final app = AppState();
    app.settings.theme = 'dark';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    expect(C.dark, isTrue);
    final theme = _appTheme(tester);
    final td = theme.extension<TThemeData>();

    expect(td, isNotNull);
    expect(td!.brandColor, const Color(0xFF04D99A));
    expect(td.bgColorPage, C.bg);
    expect(td.bgColorPage, const Color(0xFF111112));
    expect(td.bgColorContainer, C.card);
    expect(td.textColorPrimary, C.text);
    expect(td.textColorSecondary, C.text2);
    expect(td.textColorAnti, app.accent.ink);
    expect(td.componentBorder, C.line2);
    expect(td.componentStroke, C.line);
    expect(td.errorColor, C.red);
    expect(td.warningColor, C.amber);
    expect(td.brandColorFocus, app.accent.hover);
    expect(td.brandColorActive, app.accent.active);

    // 子树通过 context.tTheme 读取到同一套 token
    final ctx = tester.element(find.byType(Shell));
    expect(ctx.tTheme.brandColor, const Color(0xFF04D99A));

    // 现有 Material 主题基线字段保持不变
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, C.bg);
    expect(theme.colorScheme.primary, app.accent.hex);
    expect(theme.splashColor, Colors.transparent);
    expect(theme.highlightColor, app.accent.a(0.08));
    expect(theme.materialTapTargetSize, MaterialTapTargetSize.shrinkWrap);
    final builders = theme.pageTransitionsTheme.builders;
    expect(
      builders[TargetPlatform.android],
      isA<ParallaxBackPageTransitionsBuilder>(),
    );
    expect(
      builders[TargetPlatform.windows],
      isA<ParallaxBackPageTransitionsBuilder>(),
    );
    expect(
      builders[TargetPlatform.iOS],
      isA<ParallaxBackPageTransitionsBuilder>(),
    );
    expect(
      builders[TargetPlatform.macOS],
      isA<ParallaxBackPageTransitionsBuilder>(),
    );

    app.dispose();
  });

  testWidgets('浅色模式注入 TDesign token 且保留现有 ThemeData 字段', (
    WidgetTester tester,
  ) async {
    final app = AppState();
    app.settings.theme = 'light';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    expect(C.dark, isFalse);
    final theme = _appTheme(tester);
    final td = theme.extension<TThemeData>();

    expect(td, isNotNull);
    expect(td!.brandColor, const Color(0xFF05A97E));
    expect(td.bgColorPage, C.bg);
    expect(td.bgColorPage, const Color(0xFFF2F2F5));
    expect(td.bgColorContainer, C.card);
    expect(td.textColorPrimary, C.text);
    expect(td.textColorSecondary, C.text2);
    expect(td.textColorAnti, app.accent.ink);
    expect(td.componentBorder, C.line2);
    expect(td.componentStroke, C.line);
    expect(td.errorColor, C.red);
    expect(td.warningColor, C.amber);
    expect(td.brandColorFocus, app.accent.hover);
    expect(td.brandColorActive, app.accent.active);

    final ctx = tester.element(find.byType(Shell));
    expect(ctx.tTheme.brandColor, const Color(0xFF05A97E));

    expect(theme.brightness, Brightness.light);
    expect(theme.scaffoldBackgroundColor, C.bg);
    expect(theme.colorScheme.primary, app.accent.hex);
    expect(theme.splashColor, Colors.transparent);
    expect(theme.highlightColor, app.accent.a(0.08));
    expect(theme.materialTapTargetSize, MaterialTapTargetSize.shrinkWrap);
    final builders = theme.pageTransitionsTheme.builders;
    expect(
      builders[TargetPlatform.android],
      isA<ParallaxBackPageTransitionsBuilder>(),
    );
    expect(
      builders[TargetPlatform.iOS],
      isA<ParallaxBackPageTransitionsBuilder>(),
    );

    app.dispose();
  });

  testWidgets('深浅主题切换时注入的 TThemeData 同步变化', (WidgetTester tester) async {
    final app = AppState();
    app.settings.theme = 'dark';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    expect(
      _appTheme(tester).extension<TThemeData>()!.brandColor,
      const Color(0xFF04D99A),
    );
    expect(C.dark, isTrue);

    app.setTheme('light');
    await tester.pump(const Duration(milliseconds: 450));

    expect(app.isDark, isFalse);
    expect(C.dark, isFalse);
    final lightTheme = _appTheme(tester);
    expect(
      lightTheme.extension<TThemeData>()!.brandColor,
      const Color(0xFF05A97E),
    );
    expect(lightTheme.extension<TThemeData>()!.bgColorPage, C.bg);
    expect(
      lightTheme.extension<TThemeData>()!.bgColorPage,
      const Color(0xFFF2F2F5),
    );
    expect(lightTheme.scaffoldBackgroundColor, C.bg);
    expect(lightTheme.colorScheme.primary, app.accent.hex);

    app.setTheme('dark');
    await tester.pump(const Duration(milliseconds: 450));

    final darkTheme = _appTheme(tester);
    expect(
      darkTheme.extension<TThemeData>()!.brandColor,
      const Color(0xFF04D99A),
    );
    expect(darkTheme.extension<TThemeData>()!.bgColorPage, C.bg);
    expect(
      darkTheme.extension<TThemeData>()!.bgColorPage,
      const Color(0xFF111112),
    );
    expect(darkTheme.scaffoldBackgroundColor, C.bg);

    app.dispose();
  });

  test('applyTDesignTheme 仅附加 ThemeExtension，不修改其余字段', () {
    final base = ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xFF111112),
      colorScheme: const ColorScheme.dark(primary: Color(0xFF04D99A)),
      splashColor: Colors.transparent,
      highlightColor: const Color(0x1404D99A),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ParallaxBackPageTransitionsBuilder(),
        },
      ),
    );

    final dark = applyTDesignTheme(base, dark: true);
    final light = applyTDesignTheme(base, dark: false);

    expect(dark.extension<TThemeData>()!.brandColor, const Color(0xFF04D99A));
    expect(light.extension<TThemeData>()!.brandColor, const Color(0xFF05A97E));

    for (final merged in [dark, light]) {
      expect(merged.brightness, base.brightness);
      expect(merged.scaffoldBackgroundColor, base.scaffoldBackgroundColor);
      expect(merged.colorScheme, base.colorScheme);
      expect(merged.splashColor, base.splashColor);
      expect(merged.highlightColor, base.highlightColor);
      expect(merged.materialTapTargetSize, base.materialTapTargetSize);
      expect(
        merged.pageTransitionsTheme.builders.keys,
        base.pageTransitionsTheme.builders.keys,
      );
      expect(
        merged
            .pageTransitionsTheme
            .builders[TargetPlatform.android]
            ?.runtimeType,
        base.pageTransitionsTheme.builders[TargetPlatform.android]?.runtimeType,
      );
    }
  });

  testWidgets('TDesign 组件无需额外 TDTheme 包裹即可渲染并读取自定义主题', (
    WidgetTester tester,
  ) async {
    final base = ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xFF111112),
    );
    final theme = applyTDesignTheme(base, dark: true);

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              expect(context.tTheme.brandColor, const Color(0xFF04D99A));
              return const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TButton(onPressed: null, child: Text('TDesign 按钮')),
                    TText('TDesign 文本'),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('TDesign 按钮'), findsOneWidget);
    expect(find.text('TDesign 文本'), findsOneWidget);
  });
}
