import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/shell.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/tabs/ask.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> boot(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await app.init();
    });
    return app;
  }

  Future<void> swipe(WidgetTester tester, Offset start, double dx) async {
    final g = await tester.startGesture(start);
    await tester.pump();
    await g.moveBy(Offset(dx * 0.2, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveBy(Offset(dx * 0.8, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
  }

  Future<void> closeDrawer(WidgetTester tester, AppState app) async {
    app.drawerOpen = false;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  String longAnswer() =>
      '## 解题思路\n\n' +
      '先找定义域，再看对称轴与顶点，最后结合图象判断单调性并核对端点。\n\n' * 8;

  testWidgets('答疑对话文本区域仅从左到右滑拉出侧边栏，左滑不拉出；非对话区域维持原限制', (WidgetTester tester) async {
    final app = await boot(tester);
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '你好，我是拾学 AI，有什么题想一起看看？'),
      ChatMsg(role: 'user', text: '这道函数题怎么入手？'),
      ChatMsg(role: 'ai', text: longAnswer()),
    ];
    app.switchTab('ask');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));
    final page = find.byType(RootTabs);

    // 对话区域、屏幕右侧起手「左滑」：不再拉出侧边栏
    await swipe(tester, const Offset(340, 320), -160);
    expect(app.drawerOpen, isFalse);
    expect(tester.getTopLeft(page).dx, 0);

    // 同一区域起手「右滑」（从左到右）：拉出侧边栏
    await swipe(tester, const Offset(210, 320), 150);
    expect(app.drawerOpen, isTrue);
    expect(tester.getTopLeft(page).dx, greaterThan(100));
    expect(find.byKey(const ValueKey('drawer-panel')), findsOneWidget);

    // 切到「我的」：非对话区域仍保持左 30% 起手右滑限制，左滑也不拉出
    await closeDrawer(tester, app);
    app.switchTab('mine');
    await tester.pump(const Duration(milliseconds: 500));
    await swipe(tester, const Offset(210, 320), 150);
    expect(app.drawerOpen, isFalse);
    await swipe(tester, const Offset(80, 320), -100);
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.drawerOpen, isFalse);
    expect(tester.getTopLeft(page).dx, 0);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('二级页面侧滑不拉出侧边栏：批改输入页、报告页、AI 讲题、设置页', (WidgetTester tester) async {
    final app = await boot(tester);
    app.single.report =
        SingleReport(score: 10, fullScore: 12, comment: '思路清晰');
    app.single.chat = [
      ChatMsg(role: 'ai', text: '先读题：已知函数 f(x)=x²-2x-3，求它的单调区间。'),
      ChatMsg(role: 'user', text: '为什么对称轴是 x=1？'),
      ChatMsg(role: 'ai', text: longAnswer()),
    ];
    app.switchTab('correct');
    app.goCorrect('single');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('单题答疑'), findsWidgets);

    // 批改输入页（二级页面）：左滑 / 右滑都不拉出侧边栏
    await swipe(tester, const Offset(60, 340), 200);
    await swipe(tester, const Offset(210, 340), 150);
    expect(app.drawerOpen, isFalse);
    expect(find.byKey(const ValueKey('drawer-panel')), findsNothing);

    // 批改报告页（二级页面）：同样不拉出
    app.correctView = 'report';
    app.touch();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('批改报告'), findsOneWidget);
    await swipe(tester, const Offset(60, 340), 200);
    await swipe(tester, const Offset(210, 340), 150);
    expect(app.drawerOpen, isFalse);
    expect(find.byKey(const ValueKey('drawer-panel')), findsNothing);

    // AI 讲题（二级页面）：对话文本区左滑 / 右滑都不拉出
    app.startTutor();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('AI 讲题'), findsOneWidget);
    await swipe(tester, const Offset(330, 340), -150);
    await swipe(tester, const Offset(60, 340), 200);
    await swipe(tester, const Offset(210, 340), 150);
    expect(app.drawerOpen, isFalse);
    expect(find.byKey(const ValueKey('drawer-panel')), findsNothing);

    // 退回根页面：侧滑拉出恢复可用（批改首页现为表单，避开输入框起手）
    app.backToIdle();
    await tester.pump(const Duration(milliseconds: 500));
    await swipe(tester, const Offset(60, 120), 200);
    expect(app.drawerOpen, isTrue);
    expect(find.byKey(const ValueKey('drawer-panel')), findsOneWidget);

    // 设置类页面（二级页面）：侧滑不拉出
    await closeDrawer(tester, app);
    app.switchTab('mine');
    await tester.pump(const Duration(milliseconds: 500));
    app.openSheet('settings');
    await tester.pump(const Duration(milliseconds: 500));
    expect(app.sheet, 'settings');
    expect(find.text('模型接入'), findsWidgets);
    await swipe(tester, const Offset(60, 340), 200);
    await swipe(tester, const Offset(210, 340), 150);
    expect(app.drawerOpen, isFalse);
    expect(find.byKey(const ValueKey('drawer-panel')), findsNothing);

    // 关闭设置页回到根页面：侧滑拉出恢复可用
    app.closeSheet();
    await tester.pump(const Duration(milliseconds: 500));
    await swipe(tester, const Offset(60, 340), 200);
    expect(app.drawerOpen, isTrue);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('底部选择面板打开时横滑不拉出侧边栏，关闭面板后恢复', (WidgetTester tester) async {
    final app = await boot(tester);
    app.goCorrect('single');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 500));

    // 点当前批改模式打开底部选择面板
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Text && w.data == '单题答疑' && w.style?.fontSize == 16));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(ButtonStrip), findsOneWidget);

    // 面板打开时在蒙层上右滑：不拉出侧边栏
    await swipe(tester, const Offset(60, 320), 200);
    expect(app.drawerOpen, isFalse);
    expect(find.byKey(const ValueKey('drawer-panel')), findsNothing);

    // 收起面板后回到根 Tab 恢复可拉出
    await tester.tap(find.byKey(const ValueKey('choice-sheet-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(ButtonStrip), findsNothing);
    app.switchTab('mine');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await swipe(tester, const Offset(60, 320), 200);
    expect(app.drawerOpen, isTrue);
    expect(find.byKey(const ValueKey('drawer-panel')), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('代码块自动换行不再横向滚动，在代码块上左滑不拉出、右滑拉出侧边栏', (WidgetTester tester) async {
    final app = await boot(tester);
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '```\n${'x = 1; ' * 20}\n```'),
    ];
    app.switchTab('ask');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    final code = find.textContaining('x = 1;');
    expect(code, findsOneWidget);
    expect(tester.widget<Text>(code).softWrap, isNot(false));
    // 对话页内不再有横向滚动容器抢手势
    expect(
      find.descendant(
        of: find.byType(AskTab),
        matching: find.byWidgetPredicate(
            (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal),
      ),
      findsNothing,
    );

    // 代码块上左滑：不拉出侧边栏
    await swipe(tester, tester.getCenter(code), -150);
    expect(app.drawerOpen, isFalse);
    // 代码块上从左到右滑：拉出侧边栏
    await swipe(tester, tester.getCenter(code), 150);
    expect(app.drawerOpen, isTrue);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
