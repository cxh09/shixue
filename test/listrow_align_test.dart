import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/widgets.dart';

/// value 文字右边缘的全局 x 坐标。
double _valueRightX(WidgetTester tester, String value) {
  final textBox = tester.renderObject<RenderBox>(find.text(value));
  return textBox.localToGlobal(Offset.zero).dx + textBox.size.width;
}

void main() {
  testWidgets('同一列里长短不同的 value 都右对齐、紧贴箭头', (tester) async {
    const rowWidth = 320.0;
    final values = ['0 条', '已关闭', '密钥已打码', '暂无', '已开启'];
    Widget row(String value) => SizedBox(
          width: rowWidth,
          child: ListRow(
            icon: Icons.description,
            title: '标题',
            value: value,
            trailing: Icons.chevron_right,
          ),
        );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final v in values) row(v)],
        ),
      ),
    ));

    final rights = <String, double>{};
    for (final v in values) {
      rights[v] = _valueRightX(tester, v);
    }
    // 所有 value 的右边缘应在同一 x（右对齐）
    final base = rights['密钥已打码']!;
    for (final v in values) {
      expect((rights[v]! - base).abs(), lessThan(1.0),
          reason: '$v 未与其它 value 右对齐（${rights[v]} vs $base）');
    }

    // 且右边缘应靠近整行右侧（trailing 箭头在行宽-18 处，value 紧贴其左侧）
    const expectedRight = rowWidth - 18 - 4; // 行宽 - trailing 图标宽 - 间距
    expect((base - expectedRight).abs(), lessThan(14.0),
        reason: 'value 没有贴到右侧箭头附近（实际 $base，期望约 $expectedRight）');
  });
}
