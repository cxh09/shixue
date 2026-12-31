import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';

/// 侧边栏答疑会话：同一列内分成「置顶」「最近」两个分区
void main() {
  AskSession sess(String id, String title, {bool pinned = false}) => AskSession(
        id: id,
        createdAt: '2026-12-23T21:00:00.000',
        updatedAt: '2026-12-23T21:05:00.000',
        pinned: pinned,
        messages: [
          ChatMsg(role: 'user', text: title),
          ChatMsg(role: 'ai', text: '回复 $title'),
        ],
      );

  testWidgets('置顶与最近同列分区展示，置顶在上、最近在下，两部分同时可见',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    app.askSessions
      ..clear()
      ..addAll([
        sess('s-p1', '置顶会话一', pinned: true),
        sess('s-p2', '置顶会话二', pinned: true),
        sess('s-normal', '普通会话'),
      ]);
    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));

    // 同列两个分区标题都在，不再有横向切换按钮
    expect(find.byKey(const ValueKey('drawer-section-pinned')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-section-recent')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-filter-pinned')), findsNothing);
    expect(find.byKey(const ValueKey('drawer-filter-recent')), findsNothing);

    // 三部分会话同时可见
    expect(find.byKey(const ValueKey('ask-session-s-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('ask-session-s-p2')), findsOneWidget);
    expect(find.byKey(const ValueKey('ask-session-s-normal')), findsOneWidget);

    final pinnedTop = tester.getTopLeft(
        find.byKey(const ValueKey('drawer-section-pinned'))).dy;
    final recentTop = tester.getTopLeft(
        find.byKey(const ValueKey('drawer-section-recent'))).dy;
    final pinnedRowTop = tester.getTopLeft(
        find.byKey(const ValueKey('ask-session-s-p1'))).dy;
    final normalRowTop = tester.getTopLeft(
        find.byKey(const ValueKey('ask-session-s-normal'))).dy;

    expect(pinnedTop, lessThan(pinnedRowTop));
    expect(pinnedRowTop, lessThan(recentTop));
    expect(recentTop, lessThan(normalRowTop));

    app.dispose();
  });

  testWidgets('没有置顶会话时仍显示置顶分区并给出长按提示，最近分区正常显示',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    app.askSessions
      ..clear()
      ..add(sess('s-normal', '普通会话'));
    app.drawerOpen = true;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 520));

    expect(find.byKey(const ValueKey('drawer-section-pinned')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-section-recent')), findsOneWidget);
    expect(find.text('长按会话可置顶'), findsOneWidget);
    expect(find.byKey(const ValueKey('ask-session-s-normal')), findsOneWidget);

    app.dispose();
  });
}
