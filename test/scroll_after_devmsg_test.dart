import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/tabs/ask.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('长按消息调试返回后滚动位置保持，回到底部按钮可用', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.settings.devMode = true;
    for (var i = 0; i < 14; i++) {
      app.ask.messages.add(ChatMsg(
        role: 'ai',
        text:
            '第 $i 条回复\n\n${List.generate(6, (j) => '这是一段用于撑开列表高度的说明文字 $j。').join('\n\n')}',
      ));
    }
    app.tab = 'ask';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    ScrollPosition askPos() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(AskTab, skipOffstage: false),
                matching: find.byType(Scrollable, skipOffstage: false),
                skipOffstage: false,
              )
              .first,
        )
        .position;
    expect(askPos().pixels, greaterThan(100));
    // 位于底部时不显示回到底部按钮
    final toBottom = find.byKey(const ValueKey('ask-to-bottom'));
    expect(toBottom.hitTestable(), findsNothing);

    await tester.longPress(find.byType(AiTextBlock).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const ValueKey('msg-action-menu')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('msg-action-debug')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.sheet, 'devMsg');
    // 打开子页面期间底层会话滚动位置保持不变
    expect(askPos().pixels, greaterThan(100));
    await tester.tap(find.byIcon(LucideIcons.chevronLeft).first);
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.sheet, '');
    // 返回后仍停留在原位置（不再跳回对话最上面）
    expect(askPos().pixels, greaterThan(100));
    expect(toBottom.hitTestable(), findsNothing);

    // 上滑查看历史：出现悬浮的「回到底部」按钮
    final list = find.descendant(
      of: find.byType(AskTab),
      matching: find.byType(ListView),
    );
    await tester.drag(list, const Offset(0, 320));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(askPos().pixels, lessThan(askPos().maxScrollExtent - 100));
    expect(toBottom.hitTestable(), findsOneWidget);

    // 点击按钮平滑回到底部，按钮自动隐藏
    await tester.tap(toBottom);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(askPos().pixels, closeTo(askPos().maxScrollExtent, 1));
    expect(toBottom.hitTestable(), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
