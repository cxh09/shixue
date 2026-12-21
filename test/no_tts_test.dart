import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';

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

  testWidgets('答疑与 AI 讲题的消息操作栏不再出现朗读按钮', (WidgetTester tester) async {
    final app = await boot(tester);
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '你好，我是拾学 AI'),
      ChatMsg(role: 'user', text: '这道题怎么做？'),
      ChatMsg(role: 'ai', text: '先看定义域与对称轴。'),
    ];
    app.switchTab('home');
    app.switchTab('ask');
    await tester.pump(const Duration(milliseconds: 350));
    // 直接检查消息操作栏的语义标签：不再有朗读，保留复制 / 分享
    List<String> semanticsLabels() => find
        .byType(Semantics)
        .evaluate()
        .map((e) => (e.widget as Semantics).properties.label)
        .whereType<String>()
        .toList();
    expect(semanticsLabels().where((l) => l.contains('朗读')), isEmpty);
    expect(semanticsLabels(), contains('复制'));
    expect(semanticsLabels(), contains('分享'));

    app.single.chat = [
      ChatMsg(role: 'ai', text: '先读题。'),
      ChatMsg(role: 'user', text: '为什么对称轴是 x=1？'),
      ChatMsg(role: 'ai', text: '因为配方后得到 (x-1)²。'),
    ];
    app.goCorrect('single');
    app.startTutor();
    await tester.pump(const Duration(milliseconds: 450));
    expect(semanticsLabels().where((l) => l.contains('朗读')), isEmpty);

    app.dispose();
  });

  testWidgets('更多菜单与设备检测页不再出现朗读入口，语音识别仍保留', (WidgetTester tester) async {
    final app = await boot(tester);
    app.openSheet('more');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('朗读最近一条回复'), findsNothing);
    expect(find.text('复制整段对话'), findsOneWidget);
    expect(find.text('分享这段对话'), findsOneWidget);

    app.openSheet('device');
    await tester.pump(const Duration(milliseconds: 500));
    expect(app.sheet, 'device');
    expect(find.textContaining('语音朗读'), findsNothing);

    app.dispose();
  });

  test('源码层不再包含 TTS 实现、方法通道与清单声明', () {
    const files = [
      'lib/native.dart',
      'lib/state.dart',
      'lib/chat.dart',
      'lib/tabs/ask.dart',
      'lib/tabs/correct.dart',
      'lib/overlays.dart',
      'android/app/src/main/kotlin/com/cxh09/shixue/MainActivity.kt',
      'android/app/src/main/AndroidManifest.xml',
    ];
    const forbidden = [
      'speak',
      'stopSpeak',
      'speakingKey',
      'onTtsDone',
      'TextToSpeech',
      'TTS_SERVICE',
      '朗读',
    ];
    for (final f in files) {
      final src = File(f).readAsStringSync();
      for (final token in forbidden) {
        expect(
          src.toLowerCase().contains(token.toLowerCase()),
          isFalse,
          reason: '$f 不应包含 $token',
        );
      }
    }
    // 语音识别（按住说话）是独立功能，必须保留
    expect(File('lib/speech.dart').existsSync(), isTrue);
    expect(File('lib/state.dart').readAsStringSync(), contains('语音输入（语音识别）'));
  });
}
