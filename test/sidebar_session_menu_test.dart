import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

Future<void> _pumpDouble(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 220));
  await tester.pump(const Duration(milliseconds: 220));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('会话置顶与重命名：序列化往返且置顶排在最前', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.ask.messages.add(ChatMsg(role: 'user', text: '会话一的问题'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '会话一的回答'));
    final firstId = app.currentAskId;
    app.newAskSession();
    app.ask.messages.add(ChatMsg(role: 'user', text: '会话二的问题'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '会话二的回答'));
    final secondId = app.currentAskId;

    // 默认按最近活跃排序
    expect(app.askSessionList.first.id, secondId);
    app.toggleAskSessionPin(firstId);
    expect(app.askSessionList.first.id, firstId);
    expect(app.askSessionList.first.pinned, isTrue);

    app.renameAskSession(firstId, '  我的  重点会话  ');
    expect(app.askSessionList.first.title, '我的 重点会话');

    // 真正落盘后再重启恢复：置顶与重命名都不能丢。
    // 保存是异步队列，全量测试并发时写文件较慢，这里轮询等待落盘完成。
    String? rawDisk;
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final raw = await AppStore.readData();
      if (raw != null && raw.contains('我的 重点会话')) {
        rawDisk = raw;
        break;
      }
    }
    expect(rawDisk, isNotNull);
    final diskAsk =
        (jsonDecode(rawDisk!) as Map<String, dynamic>)['ask']
            as Map<String, dynamic>;
    final savedSession =
        (diskAsk['sessions'] as List).firstWhere(
              (e) => (e as Map)['id'] == firstId,
            )
            as Map;
    expect(savedSession['pinned'], isTrue);
    expect(savedSession['alias'], '我的 重点会话');
    final reopened = AppState();
    await reopened.init();
    expect(reopened.currentAskId, secondId);
    expect(reopened.askSessionList.first.id, firstId);
    expect(reopened.askSessionList.first.pinned, isTrue);
    expect(reopened.askSessionList.first.title, '我的 重点会话');
    reopened.dispose();

    // 序列化往返保留置顶与重命名
    final raw = app.askSessions.map((s) => s.toJson()).toList();
    final restored = raw
        .map((e) => AskSession.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final saved = restored.firstWhere((s) => s.id == firstId);
    expect(saved.pinned, isTrue);
    expect(saved.alias, '我的 重点会话');
    expect(saved.title, '我的 重点会话');

    // 再次置顶切换取消
    app.toggleAskSessionPin(firstId);
    expect(app.askSessionList.first.pinned, isFalse);
    expect(app.askSessionList.first.id, secondId);

    // 传入空名称恢复自动标题
    app.renameAskSession(firstId, '   ');
    final s = app.askSessions.firstWhere((s) => s.id == firstId);
    expect(s.title, '会话一的问题');
    app.dispose();
  });

  testWidgets('侧边栏长按会话：浮动菜单可置顶、重命名与删除', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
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
    await _pumpDouble(tester);

    // 长按会话一：弹出浮动菜单（置顶 / 重命名 / 删除）
    final row = find.byKey(ValueKey('ask-session-$firstId'));
    await tester.longPress(row);
    await _pumpDouble(tester);
    expect(find.byKey(const ValueKey('drawer-action-menu')), findsOneWidget);
    expect(find.byKey(ValueKey('ask-session-pin-$firstId')), findsOneWidget);
    expect(find.byKey(ValueKey('ask-session-rename-$firstId')), findsOneWidget);
    expect(find.byKey(ValueKey('ask-session-del-$firstId')), findsOneWidget);

    // 置顶：该会话排到列表最前
    await tester.tap(find.byKey(ValueKey('ask-session-pin-$firstId')));
    await _pumpDouble(tester);
    expect(app.askSessionList.first.id, firstId);
    expect(app.askSessionList.first.pinned, isTrue);

    // 重命名：修改标题后侧边栏立即更新
    await tester.longPress(find.byKey(ValueKey('ask-session-$firstId')));
    await _pumpDouble(tester);
    await tester.tap(find.byKey(ValueKey('ask-session-rename-$firstId')));
    await _pumpDouble(tester);
    expect(find.byKey(const ValueKey('ask-rename-input')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('ask-rename-input')),
      '重点复习计划',
    );
    await tester.tap(find.byKey(const ValueKey('ask-rename-ok')));
    await _pumpDouble(tester);
    expect(app.askSessionList.first.title, '重点复习计划');
    expect(find.text('重点复习计划'), findsOneWidget);

    // 删除仍走二次确认
    await tester.longPress(find.byKey(ValueKey('ask-session-$firstId')));
    await _pumpDouble(tester);
    await tester.tap(find.byKey(ValueKey('ask-session-del-$firstId')));
    await _pumpDouble(tester);
    expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await _pumpDouble(tester);
    expect(app.currentAskId, secondId);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
  testWidgets('当前会话置顶/取消置顶：抽屉列表立即出现与移除图钉', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages.add(ChatMsg(role: 'user', text: '会话一的问题'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '会话一的回答'));
    final firstId = app.currentAskId;
    app.newAskSession();
    app.ask.messages.add(ChatMsg(role: 'user', text: '会话二的问题'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '会话二的回答'));
    // 切回会话一：它既是当前会话，又本来就排在最前，
    // 置顶后排序不变，只有图钉能反映状态变化。
    app.openAskSession(firstId);

    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    app.drawerOpen = true;
    app.touch();
    await _pumpDouble(tester);
    expect(find.byIcon(LucideIcons.pin), findsNothing);

    await tester.longPress(find.byKey(ValueKey('ask-session-$firstId')));
    await _pumpDouble(tester);
    await tester.tap(find.byKey(ValueKey('ask-session-pin-$firstId')));
    await _pumpDouble(tester);

    // 置顶后列表项立刻出现小图钉（不依赖排序变化）
    expect(app.askSessionList.first.pinned, isTrue);
    expect(find.byIcon(LucideIcons.pin), findsWidgets);

    // 再次长按：菜单应显示「取消置顶」
    await tester.longPress(find.byKey(ValueKey('ask-session-$firstId')));
    await _pumpDouble(tester);
    expect(
      find.text('取消置顶'),
      findsOneWidget,
      reason: '当前会话置顶后菜单必须立刻切换为「取消置顶」',
    );

    // 取消置顶：图钉立刻消失
    await tester.tap(find.byKey(ValueKey('ask-session-pin-$firstId')));
    await _pumpDouble(tester);
    expect(app.askSessionList.first.pinned, isFalse);
    expect(find.byIcon(LucideIcons.pin), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('重命名弹窗键盘弹出时在键盘上方可视区正居中、收起时在屏幕正居中', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    addTearDown(() => tester.view.viewInsets = FakeViewPadding());
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages.add(ChatMsg(role: 'user', text: '用来重命名的会话'));
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));
    app.drawerOpen = true;
    app.touch();
    await _pumpDouble(tester);

    // 模拟系统键盘弹出 330 逻辑像素（物理 660 / dpr 2）
    tester.view.viewInsets = const FakeViewPadding(bottom: 660);
    final sid = app.askSessionList.first.id;
    await tester.longPress(find.byKey(ValueKey('ask-session-$sid')));
    await _pumpDouble(tester);
    await tester.tap(find.byKey(ValueKey('ask-session-rename-$sid')));
    await _pumpDouble(tester);
    expect(find.byKey(const ValueKey('ask-rename-input')), findsOneWidget);

    final dlgRect = tester.getRect(
      find
          .ancestor(
            of: find.byKey(const ValueKey('ask-rename-input')),
            matching: find.byType(Material),
          )
          .first,
    );
    const keyboardTop = 844 - 330.0;
    expect(dlgRect.bottom, lessThan(keyboardTop));
    final visibleCenter = keyboardTop / 2;
    final dlgCenterY = dlgRect.center.dy;
    // 位于键盘上方可视区域正中心
    expect((dlgCenterY - visibleCenter).abs(), lessThan(2.0));
    expect(dlgRect.bottom, lessThan(keyboardTop - 4));

    // 键盘收起后位于屏幕正中心
    tester.view.viewInsets = FakeViewPadding();
    await _pumpDouble(tester);
    await tester.pump(const Duration(milliseconds: 260));
    final closedRect = tester.getRect(
      find
          .ancestor(
            of: find.byKey(const ValueKey('ask-rename-input')),
            matching: find.byType(Material),
          )
          .first,
    );
    expect((closedRect.center.dy - 422.0).abs(), lessThan(2.0));

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
