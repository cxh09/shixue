import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/overlays.dart';
import 'package:shixue_ai/state.dart';

void main() {
  testWidgets('sheet pages: push / nested back / theme / system back', (WidgetTester tester) async {
    tester.binding.window.physicalSizeTestValue = const Size(390 * 3, 844 * 3);
    tester.binding.window.devicePixelRatioTestValue = 3.0;
    addTearDown(() {
      tester.binding.window.clearPhysicalSizeTestValue();
      tester.binding.window.clearDevicePixelRatioTestValue();
    });

    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    // 打开「外观选项」为独立路由页
    app.openSheet('appearance');
    await settle();
    expect(app.sheet, 'appearance');
    expect(find.byType(SheetPage), findsOneWidget);
    expect(find.text('外观选项'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 页内切换浅色后仍停留在页面
    app.setTheme('light');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SheetPage), findsOneWidget);

    // 系统返回关闭页面
    await tester.binding.handlePopRoute();
    await settle();
    expect(app.sheet, '');
    expect(find.byType(SheetPage), findsNothing);

    // 嵌套：外观选项 → 模型接入，逐页返回
    app.switchTab('ask');
    await tester.pump(const Duration(milliseconds: 400));
    app.openAppearance();
    await settle();
    expect(app.sheet, 'appearance');
    app.openSettings();
    await settle();
    expect(app.sheet, 'settings');
    expect(app.sheetBack, ['appearance']);
    expect(find.text('模型接入'), findsOneWidget);

    app.goBack();
    await settle();
    expect(app.sheet, 'appearance');
    expect(app.sheetBack, isEmpty);
    app.goBack();
    await settle();
    expect(app.sheet, '');
    expect(find.byType(SheetPage), findsNothing);

    // 从记录页进入历史记录会清空设置页返回栈
    app.openSheet('products');
    await settle();
    expect(find.byType(SheetPage), findsOneWidget);
    app.closeSheet();
    await settle();
    expect(app.sheet, '');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });
}
