import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/tabs/mine.dart';

void main() {
  testWidgets('我的页：学习档案区块与各行右侧说明已删除，入口仍可用', (WidgetTester tester) async {
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('我的').last);
    await tester.pump(const Duration(milliseconds: 300));

    final mine = find.byType(MineTab);
    expect(mine, findsOneWidget);
    Finder inMine(String text) => find.descendant(of: mine, matching: find.text(text));
    Finder inMineContaining(String text) =>
        find.descendant(of: mine, matching: find.textContaining(text));

    // 学习档案整块（标题、连续天数说明、去批改按钮）已删除
    expect(inMine('学习档案'), findsNothing);
    expect(inMine('去批改'), findsNothing);
    expect(inMineContaining('连续 '), findsNothing);
    expect(inMineContaining('已批改'), findsNothing);

    // 设置落地页仍保留三个入口标题；设备检测已从「我的」页移除
    expect(inMine('外观模式'), findsOneWidget);
    expect(inMine('模型接入'), findsOneWidget);
    expect(inMine('数据备份'), findsOneWidget);
    expect(inMine('设备检测'), findsNothing);
    expect(inMine('关于软件'), findsOneWidget);

    // 优化后的引导与页脚文案（页脚在列表底部，先滚动到可见区域）
    expect(inMine('尚未接入 AI 模型'), findsOneWidget);
    expect(inMine('去接入'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('内容由 AI 生成，仅供学习参考'),
      300,
      scrollable: find.descendant(of: mine, matching: find.byType(Scrollable)).first,
    );
    expect(inMineContaining('内容由 AI 生成，仅供学习参考'), findsOneWidget);
    expect(inMineContaining('错题助教'), findsNothing);

    // 各行右侧的说明文字（模式、占用、能力等）已删除
    expect(inMine('大模型 API'), findsNothing);
    expect(inMineContaining('项能力'), findsNothing);
    expect(inMineContaining('本地 '), findsNothing);
    expect(inMineContaining(' · 蓝'), findsNothing);
  });
}
