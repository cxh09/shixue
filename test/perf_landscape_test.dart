import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    C.setPerfMode(true);
    C.forceLandscape = false;
    C.forcePortrait = false;
  });

  test('设置默认值：强制横屏/竖屏默认关闭、性能模式默认关闭（毛玻璃），旧数据缺省也按此处理', () {
    final d = Settings();
    expect(d.forceLandscape, false);
    expect(d.forcePortrait, false);
    expect(d.perfMode, false);
    final legacy = Settings.fromJson({'theme': 'dark', 'llmKey': 'k'});
    expect(legacy.forceLandscape, false);
    expect(legacy.forcePortrait, false);
    expect(legacy.perfMode, false);
    final json = d.toJson();
    expect(json['forceLandscape'], false);
    expect(json['forcePortrait'], false);
    expect(json['perfMode'], false);
    final off = Settings.fromJson({
      'forceLandscape': false,
      'forcePortrait': false,
      'perfMode': false,
    });
    expect(off.forceLandscape, false);
    expect(off.forcePortrait, false);
    expect(off.perfMode, false);
    // 互斥：旧数据若同时为 true，以强制横屏为准
    final both = Settings.fromJson({
      'forceLandscape': true,
      'forcePortrait': true,
    });
    expect(both.forceLandscape, true);
    expect(both.forcePortrait, false);
  });

  test('开发者开关：性能模式与强制横屏立即生效并可持久化', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    expect(app.settings.perfMode, false);
    expect(app.settings.forceLandscape, false);
    expect(C.perfMode, false);
    expect(C.forceLandscape, false);

    app.setPerfMode(true);
    expect(app.settings.perfMode, true);
    expect(C.perfMode, true);
    expect(app.toast.text, '性能模式已开启');

    app.setPerfMode(false);
    expect(app.settings.perfMode, false);
    expect(C.perfMode, false);
    expect(app.toast.text, '性能模式已关闭');

    app.setForceLandscape(true);
    expect(app.settings.forceLandscape, true);
    expect(C.forceLandscape, true);
    expect(app.toast.text, '已强制横屏');
    await app.saveNow();

    final loaded = AppState();
    await loaded.init();
    expect(loaded.settings.perfMode, false);
    expect(loaded.settings.forceLandscape, true);
    expect(loaded.settings.forcePortrait, false);
    expect(C.perfMode, false);
    expect(C.forceLandscape, true);
    expect(C.forcePortrait, false);

    loaded.setPerfMode(true);
    loaded.setForceLandscape(false);
    expect(C.perfMode, true);
    expect(C.forceLandscape, false);

    // 强制竖屏：立即生效、与强制横屏互斥且可持久化
    loaded.setForcePortrait(true);
    expect(loaded.settings.forcePortrait, true);
    expect(loaded.settings.forceLandscape, false);
    expect(C.forcePortrait, true);
    expect(C.forceLandscape, false);
    expect(loaded.toast.text, '已强制竖屏');
    await loaded.saveNow();
    final loaded2 = AppState();
    await loaded2.init();
    expect(loaded2.settings.forcePortrait, true);
    expect(loaded2.settings.forceLandscape, false);
    expect(C.forcePortrait, true);
    expect(C.forceLandscape, false);
    // 再开强制横屏会反关竖屏
    loaded2.setForceLandscape(true);
    expect(loaded2.settings.forceLandscape, true);
    expect(loaded2.settings.forcePortrait, false);
    expect(C.forceLandscape, true);
    expect(C.forcePortrait, false);
    loaded2.setForceLandscape(false);
    app.dispose();
    loaded.dispose();
    loaded2.dispose();
  });

  testWidgets('开发者选项页提供强制横屏、强制竖屏与性能模式开关', (tester) async {
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 200));
    app.openSheet('dev');
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('dev-force-landscape-row')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-force-portrait-row')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-perf-mode-row')), findsOneWidget);
    expect(find.text('强制横屏'), findsWidgets);
    expect(find.text('强制竖屏'), findsWidgets);
    expect(find.text('性能模式'), findsWidgets);

    // 点击「强制竖屏」行：弹出选择面板，提供开启/关闭两项
    final row = find.byKey(const ValueKey('dev-force-portrait-row'));
    await tester.ensureVisible(row);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('开启（强制竖屏）'), findsOneWidget);
    expect(find.text('关闭（自动旋转，默认）'), findsOneWidget);
  });
}
