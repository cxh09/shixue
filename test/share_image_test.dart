import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/share_card.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugAdaptiveHtmlViewBuilder = null;
    AppStore.debugDownloadImage = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('shixue/native'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('分享面板：文字分享走系统文本分享；生成图片可导出有效 PNG 并调用分享/保存', (tester) async {
    debugAdaptiveHtmlViewBuilder = (html, {key, onHeight}) =>
        ColoredBox(key: key, color: Colors.white);
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('shixue/native'), (
          call,
        ) async {
          calls.add(call);
          if (call.method == 'renderHtmlImage') {
            return base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
            );
          }
          if (call.method == 'shareImage' || call.method == 'saveImage') {
            return true;
          }
          if (call.method == 'share') return true;
          return null;
        });

    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages = [
      ChatMsg(role: 'user', text: '什么是法向量？'),
      ChatMsg(
        role: 'ai',
        text: '垂直于平面的向量叫做**平面的法向量**。',
        cards: [
          HtmlCard(
            title: '法向量公式卡',
            html: '<div>法向量 n = (a,b,c)</div>',
            offset: 0,
          ),
        ],
      ),
    ];
    app.tab = 'ask';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
    }

    // 1. 文字分享
    final aiArea = find.byKey(
      ValueKey('ai-dev-${'垂直于平面的向量叫做**平面的法向量**。'.hashCode}'),
    );
    await tester.longPress(aiArea);
    await settle();
    await tester.tap(find.byKey(const ValueKey('msg-action-share')));
    await settle();
    expect(find.byKey(const ValueKey('msg-share-sheet')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('share-opt-text')));
    await settle();
    final shareTextCall = calls.lastWhere((c) => c.method == 'share');
    expect(
      (shareTextCall.arguments as Map)['text'].toString(),
      contains('法向量'),
    );

    // 2. 生成图片分享
    await tester.longPress(aiArea);
    await settle();
    await tester.tap(find.byKey(const ValueKey('msg-action-share')));
    await settle();
    await tester.tap(find.byKey(const ValueKey('share-opt-image')));
    await settle();

    expect(find.byKey(const ValueKey('share-image-sheet')), findsOneWidget);
    expect(find.byType(SharePosterCard), findsOneWidget);
    // 网页卡片被离屏渲染为 PNG 后嵌进了海报
    expect(calls.where((c) => c.method == 'renderHtmlImage'), isNotEmpty);
    expect(
      find.descendant(of: find.byType(SharePosterCard), matching: find.byType(Image)),
      findsWidgets,
    );
    // 海报里带有用户提问作为上下文
    expect(
      find.descendant(
        of: find.byType(SharePosterCard),
        matching: find.text('什么是法向量？'),
      ),
      findsOneWidget,
    );

    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await tester.tap(find.byKey(const ValueKey('share-image-send')));
      for (var i = 0; i < 30; i++) {
        if (calls.any((c) => c.method == 'shareImage')) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    });
    await settle();
    final imgCall = calls.lastWhere((c) => c.method == 'shareImage');
    final png = (imgCall.arguments as Map)['bytes'] as List<int>;
    expect(png.length, greaterThan(1000));
    // PNG 文件魔数 89 50 4E 47
    expect(png.sublist(0, 4), [137, 80, 78, 71]);

    // 3. 保存图片
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('share-image-save')));
      for (var i = 0; i < 30; i++) {
        if (calls.any((c) => c.method == 'saveImage')) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    });
    await settle();
    expect(find.byKey(const ValueKey('share-image-status')), findsOneWidget);
    expect(find.textContaining('已保存到系统相册'), findsOneWidget);
    final saveCall = calls.lastWhere((c) => c.method == 'saveImage');
    expect(
      ((saveCall.arguments as Map)['bytes'] as List).length,
      greaterThan(1000),
    );

    await tester.tap(find.byKey(const ValueKey('share-image-close')));
    await settle();
    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });

  testWidgets('平板宽屏下分享海报仍按手机端固定逻辑宽度排版，字号不随 DPI/屏幕变化', (tester) async {
    debugAdaptiveHtmlViewBuilder = (html, {key, onHeight}) =>
        ColoredBox(key: key, color: Colors.white);
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('shixue/native'), (
          call,
        ) async {
          calls.add(call);
          if (call.method == 'renderHtmlImage') {
            return base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
            );
          }
          if (call.method == 'shareImage' || call.method == 'saveImage') {
            return true;
          }
          return null;
        });

    // 平板逻辑宽度 800dp
    tester.view.physicalSize = const Size(800 * 2, 1280 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages = [
      ChatMsg(role: 'user', text: '什么是法向量？'),
      ChatMsg(
        role: 'ai',
        text: '垂直于平面的向量叫做平面的法向量。',
        cards: [
          HtmlCard(
            title: '法向量公式卡',
            html: '<div>法向量 n = (a,b,c)</div>',
            offset: 0,
          ),
        ],
      ),
    ];
    app.tab = 'ask';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
    }

    final aiArea = find.byKey(
      ValueKey('ai-dev-${'垂直于平面的向量叫做平面的法向量。'.hashCode}'),
    );
    await tester.longPress(aiArea);
    await settle();
    await tester.tap(find.byKey(const ValueKey('msg-action-share')));
    await settle();
    await tester.tap(find.byKey(const ValueKey('share-opt-image')));
    await settle();

    expect(find.byKey(const ValueKey('share-image-sheet')), findsOneWidget);

    // 海报排版宽度固定为手机端宽度，不受平板屏幕宽度影响
    final posterSize = tester.getSize(find.byType(SharePosterCard).first);
    expect(posterSize.width, kSharePosterLogicalWidth);

    // 网页卡片离屏截图宽度跟随海报内容区宽度（390 - 32 = 358）
    await tester.runAsync(() async {
      for (var i = 0; i < 20; i++) {
        if (calls.any((c) => c.method == 'renderHtmlImage')) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    final renderCall = calls.firstWhere((c) => c.method == 'renderHtmlImage');
    expect(
      (renderCall.arguments as Map)['widthCss'],
      (kSharePosterLogicalWidth - 32).round(),
    );

    await tester.tap(find.byKey(const ValueKey('share-image-close')));
    await settle();
    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });
}
