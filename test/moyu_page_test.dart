import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugUrlViewBuilder = null;
  });

  testWidgets('新对话首句「摸鱼一刻」不调模型直接回复超链接，关于页入口已删除', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    String? lastUrl;
    debugUrlViewBuilder = (url) {
      lastUrl = url;
      return const ColoredBox(
        key: ValueKey('fake-moyu-webview'),
        color: Colors.white,
      );
    };

    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.tab = 'ask';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    // 1. 关于软件页不再显示摸鱼入口
    app.openSheet('about');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey('about-moyu-entry')), findsNothing);
    expect(find.text('摸鱼一下'), findsNothing);
    app.goBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 2. 新对话第一句发送「摸鱼一刻」：不请求大模型，直接回复文案+超链接
    app.ask.input = '摸鱼一刻';
    await tester.pump();
    await app.sendAsk();
    expect(app.ask.asking, isFalse);
    expect(app.ask.messages.last.role, 'ai');
    expect(app.ask.messages.last.text, '懂你意思😉');
    expect(app.ask.messages.last.error, isFalse);
    expect(app.ask.messages.last.actionUrl, kMoyuUrl);
    expect(app.ask.messages.where((m) => m.role == 'user').map((m) => m.text), [
      '摸鱼一刻',
    ]);
    // 序列化往返保留超链接字段
    expect(
      ChatMsg.fromJson(app.ask.messages.last.toJson()).actionUrl,
      kMoyuUrl,
    );

    await tester.pump(const Duration(milliseconds: 400));
    final link = find.byKey(const ValueKey('moyu-action-link'));
    expect(link, findsOneWidget);
    expect(find.text('懂你意思😉'), findsWidgets);
    expect(find.text('点击链接'), findsOneWidget);

    // 3. 点击超链接先进入「云游二高」小程序详情页，再点进入小程序打开内嵌页面
    await tester.ensureVisible(link);
    await tester.pump();
    await tester.tap(link);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.sheet, 'moyuIntro');
    expect(find.byKey(const ValueKey('moyu-intro-page')), findsOneWidget);
    expect(find.text('云游二高'), findsOneWidget);
    expect(find.text('汤镕彰@二高创客'), findsOneWidget);
    expect(find.byKey(const ValueKey('moyu-intro-enter')), findsOneWidget);
    for (final banned in ['交易保障', '交易评价', '客服', '该账号的相关小程序', '该账号的相关公众号']) {
      expect(find.textContaining(banned), findsNothing, reason: banned);
    }

    await tester.tap(find.byKey(const ValueKey('moyu-intro-enter')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.sheet, 'moyu');
    expect(find.byKey(const ValueKey('moyu-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('fake-moyu-webview')), findsOneWidget);
    expect(lastUrl, kMoyuUrl);

    // 返回先回到小程序详情页，再返回一次回到对话
    expect(find.byKey(const ValueKey('moyu-more-btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('moyu-fullscreen-exit')), findsNothing);
    app.goBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.sheet, 'moyuIntro');
    await tester.tap(find.byKey(const ValueKey('moyu-intro-back')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(app.sheet, isEmpty);

    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });
}
