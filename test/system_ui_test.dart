import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/image_viewer.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/theme.dart';

bool _matches(AnnotatedRegion<SystemUiOverlayStyle> w, Brightness icon) =>
    w.value.statusBarColor == Colors.transparent &&
    w.value.statusBarIconBrightness == icon &&
    w.value.systemStatusBarContrastEnforced == false;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    C.setDark(true);
  });

  test('系统栏样式：状态栏透明、关闭对比度蒙层，图标随明暗切换', () {
    final light = appSystemUiStyle(dark: false, bg: const Color(0xFFF2F2F5));
    expect(light.statusBarColor, Colors.transparent);
    expect(light.statusBarIconBrightness, Brightness.dark);
    expect(light.statusBarBrightness, Brightness.light);
    expect(light.systemStatusBarContrastEnforced, isFalse);
    // 导航栏（小白条）必须透明沉浸：实色会在小白条区域产生独立色带
    expect(light.systemNavigationBarColor, Colors.transparent);
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);
    expect(light.systemNavigationBarContrastEnforced, isFalse);

    final dark = appSystemUiStyle(dark: true, bg: const Color(0xFF111112));
    expect(dark.statusBarIconBrightness, Brightness.light);
    expect(dark.statusBarBrightness, Brightness.dark);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);
    expect(dark.systemStatusBarContrastEnforced, isFalse);
  });

  testWidgets('根节点常驻状态栏样式，浅色/深色切换后图标亮度同步', (tester) async {
    final app = AppState();
    app.settings.theme = 'light';
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    expect(C.dark, isFalse);
    final regions = find.byType(AnnotatedRegion<SystemUiOverlayStyle>);
    expect(
      tester
          .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(regions)
          .where((w) => _matches(w, Brightness.dark)),
      isNotEmpty,
      reason: '浅色主题下状态栏图标应为深色，且透明、无对比度蒙层',
    );

    app.setTheme('dark');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(C.dark, isTrue);
    expect(
      tester
          .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(regions)
          .where((w) => _matches(w, Brightness.light)),
      isNotEmpty,
      reason: '深色主题下状态栏图标应为浅色',
    );

    app.dispose();
  });

  testWidgets('深色全屏查看器强制使用浅色状态栏图标', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        ctx = c;
        return const Scaffold(body: SizedBox.expand());
      }),
    ));
    // 即使应用处于浅色主题，查看器黑底也必须使用浅色状态栏图标
    C.setDark(false);
    showPlotViewer(ctx, 'quad', accent: const Color(0xFF04D99A));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final styles = tester
        .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        )
        .map((w) => w.value)
        .toList();
    expect(
      styles.any((s) =>
          s.statusBarColor == Colors.transparent &&
          s.statusBarIconBrightness == Brightness.light &&
          s.statusBarBrightness == Brightness.dark &&
          s.systemStatusBarContrastEnforced == false),
      isTrue,
      reason: '查看器深色底上状态栏图标必须为浅色',
    );
  });
}
