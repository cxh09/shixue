import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/widgets.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 380));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ListRow 在 320px 窄屏下超长 value 省略显示且不横向溢出', (tester) async {
    tester.view.physicalSize = const Size(320 * 2, 568 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: ListRow(
              icon: Icons.tag,
              title: '包名',
              value: 'com.cxh09.shixue.very.long.package.name.suffix',
              trailing: Icons.chevron_right,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final textSize = tester.getSize(
      find.text('com.cxh09.shixue.very.long.package.name.suffix'),
    );
    expect(textSize.width, lessThan(320 * 0.45 + 1));
  });

  for (final (label, size) in <(String, Size)>[
    ('320窄屏', const Size(320, 568)),
    ('568x320横屏', const Size(568, 320)),
  ]) {
    testWidgets('$label 常用设置与详情 sheet 均无布局溢出', (tester) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      final app = AppState();
      await tester.runAsync(() async {
        await AppStore.clearData();
        await app.init();
      });
      app.tab = 'ask';
      await tester.pumpWidget(ShixueApp(app));
      await tester.pump(const Duration(milliseconds: 350));

      for (final sheet in [
        'settings',
        'profile',
        'more',
        'about',
        'moyuIntro',
      ]) {
        app.openSheet(sheet);
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: '$label sheet=$sheet');
        app.goBack();
        await _settle(tester);
      }

      await tester.pump(const Duration(seconds: 4));
      app.dispose();
    });
  }

  testWidgets('重命名弹窗在横屏小高度键盘上方居中且不被键盘遮挡', (tester) async {
    tester.view.physicalSize = const Size(568 * 2, 320 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    addTearDown(() => tester.view.viewInsets = const FakeViewPadding());

    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages.add(ChatMsg(role: 'user', text: '横屏重命名测试'));
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    app.drawerOpen = true;
    app.touch();
    await _settle(tester);

    // 横屏键盘占 180 逻辑像素，键盘上方可见区域仅 140 高
    tester.view.viewInsets = const FakeViewPadding(bottom: 360);
    final sid = app.askSessionList.first.id;
    await tester.longPress(find.byKey(ValueKey('ask-session-$sid')));
    await _settle(tester);
    await tester.tap(find.byKey(ValueKey('ask-session-rename-$sid')));
    await _settle(tester);
    await tester.pump(const Duration(milliseconds: 260));

    expect(find.byKey(const ValueKey('ask-rename-input')), findsOneWidget);
    final dlg = find.byKey(const ValueKey('ask-rename-dialog-card'));
    final rect = tester.getRect(dlg);
    expect((rect.center.dy - 70).abs(), lessThan(3.0));
    expect(rect.bottom, lessThanOrEqualTo(140.0 + 1));
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
