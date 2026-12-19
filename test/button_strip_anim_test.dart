import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/widgets.dart';

void main() {
  testWidgets('ButtonStrip：切换选中项时高亮块滑动而非瞬间变色',
      (WidgetTester tester) async {
    final options = [
      const MapEntry<String, String>('关闭', 'off'),
      const MapEntry<String, String>('开启', 'on'),
    ];
    String value = 'off';

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (ctx, setState) {
          return SizedBox(
            width: 320,
            child: ButtonStrip(
              options: options,
              value: value,
              onChanged: (v) => setState(() => value = v),
            ),
          );
        }),
      ),
    ));

    final indicator = find.byKey(const ValueKey('button-strip-indicator'));
    expect(indicator, findsOneWidget);
    final before = indicator.evaluate().first.widget as AnimatedPositioned;
    expect(before.duration.inMilliseconds, greaterThan(0));
    // 初始选中第 0 项：高亮块在最左，宽度为一半（(320-8)/2）。
    expect(before.left, 0);
    expect(before.width, 156);
    final beforeLeft = before.left ?? 0;

    // 点「开启」后高亮块的目标位置应立即变为第二项，由动画平滑滑过去。
    await tester.tap(find.text('开启'));
    await tester.pump();
    final after = indicator.evaluate().first.widget as AnimatedPositioned;
    expect(after.left, greaterThan(beforeLeft));
    expect(after.left, 156);
  });
}
