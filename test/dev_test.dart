import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/tabs/ask.dart';

void main() {
  Future<AppState> boot(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    return app;
  }

  testWidgets('关于软件：展示版本号与包名，短按版本号 7 次开启开发者选项且无提示文案',
      (WidgetTester tester) async {
    final app = await boot(tester);
    await tester.tap(find.text('我的').last);
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(find.text('关于软件'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(app.sheet, 'about');
    expect(find.text('v$kAppVersion'), findsOneWidget);
    expect(find.text('com.cxh09.shixue'), findsOneWidget);
    // 页面不再展示解锁提示文案；未开启开发者选项时不展示该入口行
    expect(find.textContaining('版本号 7 次'), findsNothing);
    expect(find.text('开发者选项'), findsNothing);

    final version = find.byKey(const ValueKey('about-version'));
    expect(version, findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await tester.tap(version);
      await tester.pump(const Duration(milliseconds: 80));
    }
    // 第 4 次短按后给出剩余次数提示，但尚未开启
    expect(app.devMode, isFalse);
    expect(app.toast.text, '还需点击3次');
    for (var i = 0; i < 2; i++) {
      await tester.tap(version);
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(app.devMode, isFalse);
    // 第 7 次弹出选择框，尚未开启
    await tester.tap(version);
    await tester.pumpAndSettle();
    expect(app.devMode, isFalse);
    expect(find.text('开发者选项'), findsWidgets);
    expect(find.text('开启后可查看请求日志并调试 AI 回复'), findsOneWidget);
    expect(find.byKey(const ValueKey('choice-sheet-confirm')), findsOneWidget);
    // 默认选中「关闭」：确认后保持关闭状态
    final indicator = tester.widget<AnimatedPositioned>(
        find.byKey(const ValueKey('button-strip-indicator')));
    expect(indicator.left, 0);
    await tester.tap(find.byKey(const ValueKey('choice-sheet-confirm')));
    await tester.pumpAndSettle();
    expect(app.devMode, isFalse);
    // 再次触发并改选「开启」，确认后才真正开启
    for (var i = 0; i < 7; i++) {
      await tester.tap(version);
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('choice-sheet-confirm')));
    await tester.pumpAndSettle();
    expect(app.devMode, isTrue);
    expect(app.toast.text, contains('开发者已开启'));
    // 开启后才出现「开发者选项 / 已开启」入口行
    expect(find.text('开发者选项'), findsWidgets);
    expect(find.text('已开启'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('about-dev-entry')));
    await tester.pump(const Duration(milliseconds: 700));
    expect(app.sheet, 'dev');
    expect(find.text('请求日志'), findsOneWidget);
    expect(find.text('演示模式'), findsOneWidget);
    expect(find.text('性能监控浮窗'), findsOneWidget);
    expect(find.text('复制最近一条日志'), findsNothing);

    app.dispose();
  });

  testWidgets('开发者模式下长按 AI 回复打开消息调试面板并可查看请求详情', (WidgetTester tester) async {
    final app = await boot(tester);
    app.toggleDevMode(value: true);
    final log = LlmLog(
      id: 'test-log-1',
      at: DateTime.now().toIso8601String(),
      tag: '对话请求',
      method: 'POST',
      url: 'https://api.example.com/v1/chat/completions',
      headers: 'authorization: Bearer ***',
      request: '{"model":"demo","api_key":"***"}',
      response: '{"choices":[{"message":{"content":"你好"}}]}',
      status: 200,
      ms: 123,
      ok: true,
    );
    app.devLogs.insert(0, log);
    final msg = ChatMsg(role: 'ai', text: '这是 AI 的回复内容', logId: log.id);
    app.ask.messages = [msg];
    app.switchTab('ask');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AskTab), findsOneWidget);

    await tester.longPress(find.byKey(ValueKey('ai-dev-${log.id}')));
    await tester.pump(const Duration(milliseconds: 200));
    // 长按先弹出消息操作菜单，开发者模式下提供「消息调试」入口
    expect(find.byKey(const ValueKey('msg-action-menu')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('msg-action-debug')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(app.sheet, 'devMsg');
    expect(find.text('消息调试'), findsWidgets);
    expect(find.textContaining('角色：ai'), findsOneWidget);
    expect(find.textContaining('对话请求'), findsWidgets);

    await tester.tap(find.textContaining('对话请求').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(app.sheet, 'devLog');
    expect(find.text('请求详情'), findsOneWidget);
    expect(find.text('authorization: Bearer ***'), findsOneWidget);
    expect(find.text('{"model":"demo","api_key":"***"}'), findsOneWidget);
    expect(find.text('复制完整日志（密钥已脱敏）'), findsOneWidget);

    app.dispose();
  });

  test('开发者选项关闭时清空日志并关闭性能浮层', () {
    final app = AppState();
    app.toggleDevMode(value: true);
    app.devLogs.add(LlmLog(id: 'x', at: DateTime.now().toIso8601String(), tag: 't', method: 'GET', url: 'u'));
    app.settings.devFps = true;
    expect(app.devLogs, isNotEmpty);
    expect(app.devFps, isTrue);
    app.toggleDevMode(value: false);
    expect(app.devLogs, isEmpty);
    expect(app.devFps, isFalse);
    app.dispose();
  });
}
