import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/transitions.dart';

void main() {
  testWidgets('模型接入页顶部显示三步步骤条', (tester) async {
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
    app.openSettings();
    await settle();

    expect(find.text('填入信息'), findsOneWidget);
    expect(find.text('测试接口'), findsOneWidget);
    expect(find.text('选模型保存'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    app.dispose();
  });

  testWidgets('EdgeSwipeDismiss 左缘右滑可关闭弹层', (tester) async {
    tester.binding.window.physicalSizeTestValue = const Size(390 * 3, 844 * 3);
    tester.binding.window.devicePixelRatioTestValue = 3.0;
    addTearDown(() {
      tester.binding.window.clearPhysicalSizeTestValue();
      tester.binding.window.clearDevicePixelRatioTestValue();
    });

    var closed = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (ctx) => EdgeSwipeDismiss(
                    child: Container(
                      color: const Color(0xFF0A0A0C),
                      child: const Center(child: Text('全屏内容')),
                    ),
                  ),
                ).then((_) => closed = true),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('全屏内容'), findsOneWidget);

    // 从最左缘向右拖动超过半屏并松手
    final g = await tester.startGesture(const Offset(8, 400));
    await g.moveBy(const Offset(60, 0),
        timeStamp: const Duration(milliseconds: 80));
    await g.moveBy(const Offset(240, 0),
        timeStamp: const Duration(milliseconds: 260));
    await tester.pump(const Duration(milliseconds: 16));
    await g.up(timeStamp: const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(closed, true);
    expect(find.text('全屏内容'), findsNothing);
  });
}
