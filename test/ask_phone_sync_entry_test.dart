import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

Future<AppState> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final app = AppState();
  await tester.runAsync(() async {
    await AppStore.clearData();
    await app.init();
  });
  await tester.pumpWidget(ShixueApp(app));
  await tester.pump(const Duration(milliseconds: 350));
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('答疑页：电脑模式顶栏出现「手机联动」按钮，关闭后消失', (tester) async {
    final app = await _pump(tester);
    app.tab = 'ask';
    app.touch();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('ask-phone-sync')), findsNothing);

    app.setPcMode(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('ask-phone-sync')), findsOneWidget);

    app.setPcMode(false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('ask-phone-sync')), findsNothing);

    await tester.pump(const Duration(seconds: 3));
    app.dispose();
  });

  testWidgets('答疑页：电脑模式加号面板多出「手机联动」入口', (tester) async {
    final app = await _pump(tester);
    app.tab = 'ask';
    app.setPcMode(true);
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const ValueKey('ask-add-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('相册'), findsOneWidget);
    expect(find.text('拍摄'), findsNothing);
    expect(find.text('文档'), findsOneWidget);
    expect(find.text('手机联动'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    app.dispose();
  });
}
