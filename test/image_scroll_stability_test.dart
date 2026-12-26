import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/tabs/ask.dart';

Future<String> _portraitDataUrl() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 120, 360),
    Paint()..color = const Color(0xFF336699),
  );
  final img = await recorder.endRecording().toImage(120, 360);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  return 'data:image/png;base64,${base64Encode(Uint8List.fromList(bytes!.buffer.asUint8List()))}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('带图用户气泡：图片解码前后尺寸固定为 180x135，不撑开消息高度', (tester) async {
    final url = await tester.runAsync(_portraitDataUrl);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              UserBubble(ChatMsg(role: 'user', text: '看图', image: url!)),
            ],
          ),
        ),
      ),
    );
    final target = find.byKey(const ValueKey('chat-image'));
    final sizeBefore = tester.getSize(target);
    // 给图片解码器充分时间产出首帧，再测一次尺寸
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    final sizeAfter = tester.getSize(target);
    expect(sizeBefore, const Size(180, 135));
    expect(sizeAfter, sizeBefore);
  });

  testWidgets('无网页卡片的会话切换：不使用超大预挂载范围，不一次性解码全部历史图片', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    final tinyUrl =
        'data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7';
    for (var i = 0; i < 40; i++) {
      app.ask.messages.add(
        ChatMsg(role: 'user', text: '第 $i 题', image: tinyUrl),
      );
    }
    app.tab = 'ask';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 50));

    ListView askList() => tester.widget<ListView>(
      find.descendant(of: find.byType(AskTab), matching: find.byType(ListView)),
    );
    // 没有网页卡片时保持默认 cacheExtent，不放大到 200000
    expect(askList().cacheExtent, isNull);

    // 切到带网页卡片的会话才会临时展开，让历史卡片入队加载
    final oldAdaptive = debugAdaptiveHtmlViewBuilder;
    debugAdaptiveHtmlViewBuilder =
        (html, {Key? key, ValueChanged<double>? onHeight}) =>
            ColoredBox(key: key, color: Colors.white);
    addTearDown(() => debugAdaptiveHtmlViewBuilder = oldAdaptive);

    app.newAskSession();
    app.ask.messages.add(ChatMsg(role: 'user', text: '有卡片的提问'));
    app.ask.messages.add(
      ChatMsg(
        role: 'ai',
        text: '卡片回答',
        cards: [HtmlCard(title: 'c', html: '<div>1</div>', offset: 4)],
      ),
    );
    app.touch();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
