import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/tabs/ask.dart';
import 'package:shixue_ai/tabs/mine.dart';
import 'package:shixue_ai/widgets.dart';

class _CountingBadge extends BadgeTag {
  final VoidCallback onBuild;
  const _CountingBadge(this.onBuild, String text) : super(text);

  @override
  Widget build(BuildContext context) {
    onBuild();
    return super.build(context);
  }
}

class _CountingSubscriber extends StatelessWidget {
  final VoidCallback onBuild;
  const _CountingSubscriber(this.onBuild, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    onBuild();
    AppScope.of(context);
    return const SizedBox.shrink();
  }
}

Offstage? _nearestOffstage(Element element) {
  Offstage? found;
  element.visitAncestorElements((ancestor) {
    final w = ancestor.widget;
    if (w is Offstage) {
      found = w;
      return false;
    }
    return true;
  });
  return found;
}

void main() {
  testWidgets('纯展示组件只读取主题色，不随全局状态通知重建',
      (WidgetTester tester) async {
    final app = AppState();
    var badgeBuilds = 0;
    var subscriberBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Column(
            children: [
              _CountingBadge(() => badgeBuilds++, '已掌握'),
              _CountingSubscriber(() => subscriberBuilds++),
            ],
          ),
        ),
      ),
    );
    expect(badgeBuilds, 1);
    expect(subscriberBuilds, 1);

    for (var i = 0; i < 6; i++) {
      app.touch();
      await tester.pump();
    }
    // 订阅全局状态的组件随通知重建，纯展示组件保持不变
    expect(subscriberBuilds, 7);
    expect(badgeBuilds, 1);
  });

  testWidgets('非活跃 Tab 通过 Offstage 跳过布局与绘制，切回后恢复',
      (WidgetTester tester) async {
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    final mineOffstage = _nearestOffstage(
      tester.element(find.byType(MineTab, skipOffstage: false)),
    );
    expect(mineOffstage, isNotNull);
    expect(mineOffstage!.offstage, isTrue);

    app.tab = 'mine';
    app.touch();
    await tester.pumpAndSettle();
    final activeMine = _nearestOffstage(
      tester.element(find.byType(MineTab)),
    );
    expect(activeMine?.offstage, isFalse);

    final askOffstage = _nearestOffstage(
      tester.element(find.byType(AskTab, skipOffstage: false)),
    );
    expect(askOffstage?.offstage, isTrue);
  });
}
