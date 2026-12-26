import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/tabs/ask.dart';
import 'package:shixue_ai/widgets.dart';

// 1x1 透明 PNG（最小合法图片）
const _pngDataUrl =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  _stabilityTests();

  test('decodeDataUrl 缓存复用：同一 dataUrl 多次解码返回同一个字节实例', () {
    final a = decodeDataUrl(_pngDataUrl);
    final b = decodeDataUrl(_pngDataUrl);
    expect(a, isNotNull);
    expect(a, isNotEmpty);
    expect(identical(a, b), isTrue);
    // 非法内容仍返回 null
    expect(decodeDataUrl('not-a-data-url'), isNull);
  });

  testWidgets('有图片消息时输入文字只更新按钮区，不重建消息列表',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages.add(
      ChatMsg(role: 'user', text: '看这张图', image: _pngDataUrl),
    );
    app.ask.messages.add(ChatMsg(role: 'ai', text: '收到，我看看。'));
    app.switchTab('ask');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    ListView askList() => tester
        .widgetList<ListView>(
          find.descendant(
            of: find.byType(AskTab),
            matching: find.byType(ListView),
          ),
        )
        .first;
    final listBefore = askList();
    expect(find.byKey(const ValueKey('chat-image')), findsOneWidget);

    final field = find.descendant(
      of: find.byType(PlainInput),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, '再解释一下');
    await tester.pump(const Duration(milliseconds: 100));

    // 按钮实时切换为发送
    expect(find.bySemanticsLabel('发送'), findsOneWidget);
    expect(app.ask.input, '再解释一下');
    // 消息列表没有被整页重建，图片保持不动
    final listAfter = askList();
    expect(identical(listBefore, listAfter), isTrue);
    expect(find.byKey(const ValueKey('chat-image')), findsOneWidget);

    app.dispose();
  });
}

// 解码缓存容量与图片稳定性回归：长会话里图片不能因为反复逐出缓存而闪烁。
void _stabilityTests() {
  String dataUrlOf(int seed) =>
      'data:image/png;base64,${base64Encode(<int>[137, 80, 78, 71, seed >> 8 & 255, seed & 255])}';

  Uint8List? bytesOf(WidgetTester tester) {
    final img = tester.widget<Image>(find.byType(Image));
    final provider = img.image;
    if (provider is ResizeImage) {
      final inner = provider.imageProvider;
      if (inner is MemoryImage) return inner.bytes;
    }
    if (provider is MemoryImage) return provider.bytes;
    return null;
  }

  test('超过 8 张图片时缓存不再互相逐出，返回同一字节实例', () {
    final urls = List.generate(24, dataUrlOf);
    final first = decodeDataUrl(urls.first);
    expect(first, isNotNull);
    for (final u in urls.skip(1)) {
      expect(decodeDataUrl(u), isNotNull);
    }
    // 24 张仍在缓存内，首张应直接命中同一实例
    expect(identical(decodeDataUrl(urls.first), first), isTrue);
  });

  testWidgets('多图会话流式更新时所有图片字节实例保持不变', (WidgetTester tester) async {
    // 加高视口让 12 张图片消息全部进入可见区域
    tester.view.physicalSize = const Size(390 * 2, 4200 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    for (var i = 0; i < 12; i++) {
      app.ask.messages.add(
        ChatMsg(role: 'user', text: '图$i', image: dataUrlOf(i + 1)),
      );
    }
    app.ask.messages.add(ChatMsg(role: 'ai', text: '开始', typing: true));
    app.switchTab('ask');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    List<Uint8List?> imageBytes() => tester
        .widgetList<Image>(
          find.descendant(
            of: find.byType(AskTab),
            matching: find.byType(Image),
          ),
        )
        .map((img) {
          final p = img.image;
          if (p is ResizeImage) {
            final inner = p.imageProvider;
            return inner is MemoryImage ? inner.bytes : null;
          }
          return p is MemoryImage ? p.bytes : null;
        })
        .toList();

    final before = imageBytes();
    expect(before.length, 12);
    expect(before.every((b) => b != null), isTrue);

    // 模拟流式输出多次通知重建
    for (var i = 0; i < 6; i++) {
      app.ask.messages.last.text += '字';
      app.touch();
      await tester.pump(const Duration(milliseconds: 60));
    }
    final after = imageBytes();
    expect(after.length, 12);
    for (var i = 0; i < 12; i++) {
      expect(identical(after[i], before[i]), isTrue, reason: '第 $i 张图不应重新解码');
    }
    app.dispose();
  });

  testWidgets('DataImage 重建时不重新解码，缓存被顶掉也保持原字节实例',
      (WidgetTester tester) async {
    final url = dataUrlOf(99);
    late StateSetter setState;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: StatefulBuilder(
            builder: (context, set) {
              setState = set;
              return DataImage(url, width: 180, cacheWidth: 540);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    final before = bytesOf(tester);
    expect(before, isNotNull);

    // 用大量不同图片把解码缓存顶掉（模拟长会话 + 多界面共用缓存）
    for (var i = 0; i < 300; i++) {
      decodeDataUrl(dataUrlOf(1000 + i));
    }
    final afterEvict = decodeDataUrl(url);
    expect(identical(afterEvict, before), isFalse);

    // 父级重建（流式输出 / 滚动 / 输入都会触发）：State 保留字节，图片不重新解码
    setState(() {});
    await tester.pump();
    expect(identical(bytesOf(tester), before), isTrue);
    // 再来一轮重建同样稳定
    setState(() {});
    await tester.pump();
    expect(identical(bytesOf(tester), before), isTrue);
  });
}
