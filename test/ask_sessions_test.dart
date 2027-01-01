import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/engine.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await AppStore.clearData();
  });

  test('会话模型：标题取首条提问，摘要取最近 AI 回复，序列化往返', () {
    final s = AskSession(
      id: 's1',
      createdAt: '2026-12-23T21:00:00.000',
      updatedAt: '2026-12-23T21:05:00.000',
      messages: [
        ChatMsg(role: 'ai', text: kWarmWelcome),
        ChatMsg(role: 'user', text: '用导数判断单调性的步骤是什么？'),
        ChatMsg(role: 'ai', text: '先求导，再看导函数的符号。'),
      ],
    );
    expect(s.title, '用导数判断单调性的步骤是什么？');
    expect(s.preview, contains('先求导'));
    expect(AskSession.hasUser(s.messages), isTrue);

    final back = AskSession.fromJson(s.toJson());
    expect(back.id, 's1');
    expect(back.messages.length, 3);
    expect(back.messages.last.text, '先求导，再看导函数的符号。');

    // 只有欢迎语的空白会话不算有效会话
    expect(
      AskSession.hasUser([ChatMsg(role: 'ai', text: kWarmWelcome)]),
      isFalse,
    );
    expect(AskSession().title, '新会话');
  });

  test('新建与切换会话：消息互相独立，重启后恢复会话列表与当前会话', () async {
    final app = AppState();
    await app.init();
    app.ask.messages.add(ChatMsg(role: 'user', text: '第一问：导数怎么判断单调性？'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '先求导再看符号'));
    final firstId = app.currentAskId;

    app.newAskSession();
    expect(app.ask.messages.length, 1);
    expect(app.askSessionList.length, 1);

    app.ask.messages.add(ChatMsg(role: 'user', text: '第二问：数列求和'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '错位相减'));
    final secondId = app.currentAskId;
    expect(app.askSessionList.length, 2);
    // 最近活跃的会话排在前面
    expect(app.askSessionList.first.id, secondId);
    expect(app.askSessionList.map((s) => s.title), contains('第二问：数列求和'));

    // 切回第一个会话：只看到第一问的内容
    app.openAskSession(firstId);
    expect(app.currentAskId, firstId);
    expect(app.ask.messages.any((m) => m.text.contains('单调性')), isTrue);
    expect(app.ask.messages.any((m) => m.text.contains('错位相减')), isFalse);

    String? raw;
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final r = await AppStore.readData();
      if (r != null && r.contains(secondId)) {
        try {
          final jj = jsonDecode(r) as Map<String, dynamic>;
          final aa = jj['ask'] as Map<String, dynamic>;
          if (aa['currentId'] == firstId &&
              (aa['sessions'] as List).length == 2) {
            raw = r;
            break;
          }
        } catch (_) {}
      }
    }
    expect(raw, isNotNull);
    final j = jsonDecode(raw!) as Map<String, dynamic>;
    final ask = j['ask'] as Map<String, dynamic>;
    expect((ask['sessions'] as List).length, 2);
    expect(ask['currentId'], firstId);

    // 重启恢复：两个会话都在，且停留在切换后的当前会话
    final again = AppState();
    await again.init();
    expect(again.askSessionList.length, 2);
    expect(again.currentAskId, firstId);
    expect(again.ask.messages.any((m) => m.text.contains('单调性')), isTrue);
    expect(again.askSessionList.map((s) => s.title), contains('第二问：数列求和'));

    app.dispose();
    again.dispose();
  });

  test('删除会话：删除当前会话后切到最近的其他会话，删光后回到空白会话', () async {
    final app = AppState();
    await app.init();
    app.ask.messages.add(ChatMsg(role: 'user', text: '会话 A'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '回答 A'));
    final a = app.currentAskId;
    app.newAskSession();
    app.ask.messages.add(ChatMsg(role: 'user', text: '会话 B'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '回答 B'));
    final b = app.currentAskId;
    expect(app.askSessionList.length, 2);

    // 删除当前会话 B → 自动切回 A
    app.deleteAskSession(b);
    expect(app.askSessionList.length, 1);
    expect(app.currentAskId, a);
    expect(app.ask.messages.any((m) => m.text.contains('回答 A')), isTrue);

    // 再删最后一个 → 生成新的空白会话
    app.deleteAskSession(a);
    expect(app.askSessionList, isEmpty);
    expect(app.ask.messages.length, 1);
    expect(app.ask.messages.first.text, kWarmWelcome);
    expect(app.toast.text, '已删除');

    app.dispose();
  });

  test('旧版单会话数据自动迁移为会话列表', () {
    final app = AppState();
    app.progressFromJson({
      'ask': {
        'messages': [
          {'role': 'user', 'text': '旧版的问题'},
          {'role': 'ai', 'text': '旧版的回答'},
        ],
      },
    }, initial: true);
    expect(app.ask.messages.any((m) => m.text == '旧版的问题'), isTrue);
    expect(app.askSessionList.length, 1);
    expect(app.askSessionList.first.title, '旧版的问题');
    expect(app.askSessionList.first.preview, '旧版的回答');
    app.dispose();
  });

  testWidgets('侧边栏切换会话并删除会话', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    addTearDown(app.dispose);
    app.ask.messages.add(ChatMsg(role: 'user', text: '会话一的问题'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '会话一的回答'));
    final firstId = app.currentAskId;
    app.newAskSession();
    app.ask.messages.add(ChatMsg(role: 'user', text: '会话二的问题'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '会话二的回答'));
    final secondId = app.currentAskId;

    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    await tester.pump(const Duration(milliseconds: 100));
    final drawer = find.byKey(const ValueKey('drawer-panel'));
    expect(
      find.descendant(
        of: drawer,
        matching: find.byKey(const ValueKey('drawer-section-pinned')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: drawer,
        matching: find.byKey(const ValueKey('drawer-section-recent')),
      ),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('ask-session-$firstId')), findsOneWidget);
    expect(find.byKey(ValueKey('ask-session-$secondId')), findsOneWidget);

    // 点击左侧另一个会话：切换并自动关闭抽屉
    await tester.tap(find.byKey(ValueKey('ask-session-$firstId')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.currentAskId, firstId);
    expect(app.ask.messages.any((m) => m.text == '会话一的问题'), isTrue);
    expect(app.drawerOpen, isFalse);

    // 删除入口不常驻每行：平时没有任何删除按钮
    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(ValueKey('ask-session-del-$firstId')), findsNothing);

    // 长按会话才弹操作面板，面板里才有删除会话
    await tester.longPress(find.byKey(ValueKey('ask-session-$firstId')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(ValueKey('ask-session-del-$firstId')), findsOneWidget);

    // 删除当前会话需二次确认，确认后切到剩余会话
    await tester.tap(find.byKey(ValueKey('ask-session-del-$firstId')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.currentAskId, secondId);
    expect(app.ask.messages.any((m) => m.text == '会话二的问题'), isTrue);
    // 冲刷删除提示的 toast 定时器，避免测试结束时残留 pending timer
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('侧边栏：搜索框右侧圆形新建会话按钮，点按后新建、收起抽屉且不弹 toast', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    addTearDown(app.dispose);
    app.ask.messages.add(ChatMsg(role: 'user', text: '旧会话的问题'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '旧会话的回答'));
    final oldId = app.currentAskId;

    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    await tester.pump(const Duration(milliseconds: 100));

    final newBtn = find.byKey(const ValueKey('drawer-new-session'));
    expect(newBtn, findsOneWidget);
    // 搜索框右侧的圆形加号按钮，不再显示「新建会话」文字胶囊
    expect(find.text('新建会话'), findsNothing);
    final btnSize = tester.getSize(newBtn);
    expect(btnSize.width, btnSize.height);
    expect(btnSize.width, lessThan(50));
    // 位置在搜索框右侧（高于会话列表区）
    expect(tester.getTopLeft(newBtn).dy, lessThan(220));
    // 行内不再常驻删除按钮
    expect(find.byKey(ValueKey('ask-session-del-$oldId')), findsNothing);

    await tester.tap(newBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.currentAskId, isNot(oldId));
    expect(app.drawerOpen, isFalse);
    expect(app.toast.text, isEmpty);
  });

  testWidgets('侧边栏：长按批改记录才出现删除操作', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    addTearDown(app.dispose);
    app.history.add(
      HistoryEntry(
        id: 'h1',
        kind: 'single',
        title: '导数单调性错题',
        time: '2026-12-23T10:00:00.000Z',
        report: {'score': 3},
        chat: [ChatMsg(role: 'user', text: '导数怎么判断单调性')],
      ),
    );
    app.tab = 'correct';

    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('批改记录'), findsOneWidget);
    expect(find.byKey(const ValueKey('history-del-h1')), findsNothing);

    await tester.longPress(find.byKey(const ValueKey('history-item-h1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('history-del-h1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('history-del-h1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.history, isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });
}
