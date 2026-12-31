import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/image_sheet.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  test('加号面板选项复用同一套电脑模式规则：隐藏拍摄，提供手机联动', () {
    final phoneImage = imageAddActions(false).map((a) => a.value).toList();
    final pcImage = imageAddActions(true).map((a) => a.value).toList();
    expect(phoneImage, ['gallery', 'camera']);
    expect(pcImage, ['gallery', 'phone']);

    final phoneAsk = askAddActions(false).map((a) => a.value).toList();
    final pcAsk = askAddActions(true).map((a) => a.value).toList();
    expect(phoneAsk, ['gallery', 'camera', 'doc']);
    expect(pcAsk, ['gallery', 'doc', 'phone']);

    // 与手机端基线常量保持一致
    expect(imageAddActions(false), kImageActions);
    expect(askAddActions(false), kAskAddActions);
    for (final a in [...pcImage, ...pcAsk]) {
      expect(a, isNot('camera'));
    }
  });

  testWidgets('SectionTitle 支持紧跟说明与右对齐说明两种布局', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('键盘来源', sub: '选择键盘来源'),
              const SectionTitle('错误标注', trailing: '3 处'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('键盘来源'), findsOneWidget);
    expect(find.text('选择键盘来源'), findsOneWidget);
    expect(find.text('错误标注'), findsOneWidget);
    expect(find.text('3 处'), findsOneWidget);

    // sub 紧跟标题左对齐，trailing 推到最右侧（扣除 SectionTitle 的 2px 右边距）
    final subRect = tester.getRect(find.text('选择键盘来源'));
    final trailingRect = tester.getRect(find.text('3 处'));
    final width = tester.getSize(find.byType(Column)).width;
    expect(subRect.left, lessThan(width * 0.5));
    expect(trailingRect.right, closeTo(width - 2, 1));
  });

  testWidgets('MHead 标题仅展示，不拦截点击手势', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MHead(
            title: '答疑',
            right: GestureDetector(
              onTap: () => taps++,
              child: const Icon(Icons.add),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('答疑'), warnIfMissed: false);
    await tester.pump();
    expect(taps, 0);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
    expect(taps, 1);
  });
}
