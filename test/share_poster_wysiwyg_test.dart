import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/share_card.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

Future<Uint8List> _makePng(Color color, int w, int h) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = color);
  final img = await rec.endRecording().toImage(w, h);
  final bd = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return bd!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('分享海报与对话一致：复用 UserBubble、卡片按 offset 穿插、不截断、保留链接，导出全宽 PNG', (tester) async {
    final imgPng = (await tester.runAsync(() => _makePng(Colors.blue, 360, 270)))!;
    final cardPng = (await tester.runAsync(() => _makePng(Colors.orange, 700, 300)))!;
    final photoDataUrl = 'data:image/png;base64,${base64Encode(imgPng)}';

    final longTail = List.filled(40, '补充说明：这一段内容很长，用来验证不会被六千字符截断。').join('\n');
    final beforeText = '第一部分：法向量的定义如下。';
    final afterText = '第二部分：结合上面的卡片继续讲解，以及最后的总结。';
    final aiMsg = ChatMsg(
      role: 'ai',
      text: '$beforeText\n$afterText\n\n$longTail',
      actionUrl: 'https://example.com/offline',
      cards: [
        HtmlCard(
          title: '法向量演示卡',
          html: '<div>card body</div>',
          offset: beforeText.length,
        ),
      ],
    );
    final userMsg = ChatMsg(role: 'user', text: '帮我讲一下法向量', image: photoDataUrl);

    final key = GlobalKey();
    tester.view.physicalSize = const Size(390 * 2, 3000 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    app.ask.messages = [userMsg, aiMsg];
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Scaffold(
            backgroundColor: Colors.white,
            body: SingleChildScrollView(
              child: Center(
                child: RepaintBoundary(
                  key: key,
                  child: SizedBox(
                    width: 390,
                    child: SharePosterCard(
                      ai: true,
                      content: aiMsg.text,
                      accent: const Color(0xFF1455A8),
                      msg: aiMsg,
                      userContextMsg: userMsg,
                      cards: aiMsg.cards,
                      cardShots: [cardPng],
                      cardTitles: const ['法向量演示卡'],
                      cardFallbacks: const ['fallback'],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // 1. 复用真实用户气泡（含图片与文本）
    expect(find.byType(UserBubble), findsOneWidget);
    expect(find.text('帮我讲一下法向量'), findsOneWidget);

    // 2. 卡片按 offset 穿插在两部分正文之间
    final posBefore = tester.getBottomLeft(find.textContaining('第一部分：法向量的定义如下。')).dy;
    final posCardTitle = tester.getTopLeft(find.text('法向量演示卡')).dy;
    final posAfter = tester.getTopLeft(find.textContaining('第二部分：结合上面的卡片继续讲解')).dy;
    expect(posCardTitle, greaterThan(posBefore), reason: '卡片应在第一段正文之后');
    expect(posCardTitle, lessThan(posAfter), reason: '卡片应在第二段正文之前');

    // 3. 不截断 + 超链接保留
    expect(find.textContaining('已截断'), findsNothing);
    expect(find.text('点击链接'), findsOneWidget);

    // 4. 导出 PNG：宽度等于 390 * 2，完整无异常，并保存预览图供人工核对
    // 给 Image.memory 留出解码帧
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    });
    await tester.pump();
    final png = await tester.runAsync(() => captureBoundaryPng(key, targetWidth: kShareImageWidthPx));
    expect(png, isNotNull);
    final raw = png!;
    // 直接从 PNG IHDR 头读取宽高（不引入未释放的原生 codec）
    final bd = ByteData.sublistView(raw);
    final w = bd.getUint32(16);
    final h = bd.getUint32(20);
    expect(w, 1080);
    expect(h, greaterThan(800));
    // 确认导出的位图里确实包含橙色卡片截图内容（非空白）
    final uiImg = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(raw);
      final f = await codec.getNextFrame();
      codec.dispose();
      return f.image;
    }) as ui.Image;
    final rgba = (await tester.runAsync(() async {
      final b = await uiImg.toByteData(format: ui.ImageByteFormat.rawRgba);
      return b!.buffer.asUint8List();
    }))!;
    var orangeCount = 0;
    for (var i = 0; i + 2 < rgba.length; i += 40) {
      if (rgba[i] > 220 && rgba[i + 1] > 110 && rgba[i + 1] < 180 && rgba[i + 2] < 80) {
        orangeCount++;
      }
    }
    expect(orangeCount, greaterThan(500), reason: '导出图里应真实画出了网页卡片截图');
    uiImg.dispose();
    app.dispose();
  });

  testWidgets('分享海报包含函数图像：正文之后绘制 PlotView 与公式角标', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 1200 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    final msg = ChatMsg(role: 'ai', text: '我们来看这个二次函数图像。', plot: 'quad');
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 390,
                child: SharePosterCard(
                  ai: true,
                  content: msg.text,
                  accent: const Color(0xFF10B981),
                  msg: msg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final plotCard = find.byKey(const ValueKey('share-plot-card'));
    expect(plotCard, findsOneWidget);
    expect(find.byKey(const ValueKey('share-plot-formula')), findsOneWidget);
    final plotView = find.descendant(of: plotCard, matching: find.byType(PlotView));
    expect(plotView, findsOneWidget);
    final plotRect = tester.getRect(plotView);
    expect(plotRect.width, greaterThan(200));
    expect(plotRect.height, greaterThan(150));
    final textBottom = tester.getBottomLeft(find.text('我们来看这个二次函数图像。')).dy;
    expect(tester.getTopLeft(plotCard).dy, greaterThanOrEqualTo(textBottom),
        reason: '函数图像应位于正文下方');
    app.dispose();
  });
}
