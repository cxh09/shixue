import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/tabs/ask.dart';

Future<AppState> _boot(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final app = AppState();
  await tester.runAsync(() async {
    await AppStore.clearData();
    await app.init();
  });
  app.ask.messages = [
    ChatMsg(role: 'user', text: '请帮我解释这道题。'),
    ChatMsg(role: 'ai', text: '这是回答内容。'),
  ];
  app.tab = 'ask';
  await tester.pumpWidget(ShixueApp(app));
  await tester.pump(const Duration(milliseconds: 400));
  return app;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _openMenu(WidgetTester tester, Finder target) async {
  await tester.longPress(target);
  await _settle(tester);
  expect(find.byKey(const ValueKey('msg-action-menu')), findsOneWidget);
}

final List<String> _clipboard = <String>[];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _clipboard.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map;
            _clipboard.add((args['text'] ?? '').toString());
            return null;
          }
          if (call.method == 'Clipboard.getData') {
            return {'text': _clipboard.isEmpty ? '' : _clipboard.last};
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('shixue/native'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('长按已发送的用户消息弹出操作菜单并支持复制', (tester) async {
    final app = await _boot(tester);
    expect(find.byType(AskTab), findsOneWidget);

    await _openMenu(tester, find.byKey(const ValueKey('user-msg-0')));
    expect(find.text('复制内容'), findsOneWidget);
    expect(find.text('节选复制'), findsOneWidget);
    expect(find.text('再发送一次'), findsOneWidget);
    expect(find.text('分享'), findsOneWidget);
    // 非开发者模式不显示消息调试
    expect(find.byKey(const ValueKey('msg-action-debug')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('msg-action-copy')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('msg-action-menu')), findsNothing);
    expect(app.toast.text, '已复制');
    expect(_clipboard.last, '请帮我解释这道题。');

    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });

  testWidgets('长按菜单：节选复制打开可选文本面板，可复制全文', (tester) async {
    final app = await _boot(tester);
    await _openMenu(tester, find.byKey(const ValueKey('user-msg-0')));
    await tester.tap(find.byKey(const ValueKey('msg-action-select')));
    await _settle(tester);

    expect(find.byKey(const ValueKey('msg-select-copy-sheet')), findsOneWidget);
    final selectable = tester.widget<Text>(
      find.byKey(const ValueKey('msg-select-copy-text')),
    );
    expect(selectable.data, '请帮我解释这道题。');

    await tester.tap(find.byKey(const ValueKey('msg-select-copy-all')));
    await _settle(tester);
    expect(app.toast.text, '已复制全文');
    expect(_clipboard.last, '请帮我解释这道题。');
    expect(find.byKey(const ValueKey('msg-select-copy-sheet')), findsNothing);

    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });

  testWidgets('长按菜单：再发送一次重发内容且不覆盖输入框草稿', (tester) async {
    final app = await _boot(tester);
    app.ask.input = '正在输入的草稿';
    await tester.pump();

    await _openMenu(tester, find.byKey(const ValueKey('user-msg-0')));
    await tester.tap(find.byKey(const ValueKey('msg-action-resend')));
    await _settle(tester);

    // 新增了一条用户消息与一条 AI 占位/错误回复
    expect(app.ask.messages.length, greaterThan(3));
    expect(app.ask.messages[app.ask.messages.length - 2].role, 'user');
    expect(app.ask.messages[app.ask.messages.length - 2].text, '请帮我解释这道题。');
    expect(app.ask.input, '正在输入的草稿');

    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });

  testWidgets('长按 AI 回复：菜单不含朗读，分享打开文字/图片分享面板', (tester) async {
    final app = await _boot(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('shixue/native'), (
          call,
        ) async {
          if (call.method == 'share') return false;
          return null;
        });

    final aiKey = find.byKey(ValueKey('ai-dev-${'这是回答内容。'.hashCode}'));
    await _openMenu(tester, aiKey);
    expect(find.byKey(const ValueKey('msg-action-speak')), findsNothing);
    expect(find.text('朗读'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('msg-action-share')));
    await _settle(tester);
    // 点击分享打开「分享」面板（无副标题），提供文字分享 / 生成图片 / 复制文字
    expect(find.byKey(const ValueKey('msg-share-sheet')), findsOneWidget);
    expect(find.text('分享'), findsOneWidget);
    expect(find.text('支持直接分享文字，或生成卡片图片后保存、分享'), findsNothing);
    expect(find.byKey(const ValueKey('share-opt-text')), findsOneWidget);
    expect(find.byKey(const ValueKey('share-opt-image')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('share-opt-copy')));
    await _settle(tester);
    expect(app.toast.text, '已复制');

    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });
}
