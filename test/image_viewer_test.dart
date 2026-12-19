import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

/// 1×1 透明 PNG，确保 Image.memory 可以真实解码
const _png =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

Future<AppState> _pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final app = AppState();
  await tester.runAsync(() async {
    await AppStore.clearData();
    await app.init();
  });
  await tester.pumpWidget(ShixueApp(app));
  await tester.pump(const Duration(milliseconds: 350));
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppStore.debugPickImage = null;
  });

  testWidgets('点击聊天图片弹出预览窗口，支持双击缩放、拖动、复原与关闭', (tester) async {
    final app = await _pumpApp(tester);
    app.tab = 'ask';
    app.ask.messages.add(ChatMsg(role: 'user', text: '看下这张图', image: _png));
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // 让 1×1 测试图完成解码，聊天图片按原始宽高比撑开
    await tester.runAsync(() async {
      final bytes = base64Decode(_png.substring(_png.indexOf(',') + 1));
      await precacheImage(MemoryImage(bytes), tester.element(find.byType(MaterialApp)));
    });
    await tester.pump();

    final chatImg = find.byKey(const ValueKey('chat-image'));
    await tester.ensureVisible(chatImg);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(chatImg);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));

    final viewer = find.byType(InteractiveViewer);
    expect(viewer, findsOneWidget);
    expect(find.text('图片'), findsOneWidget); // 预览窗口右上角标签
    final ctrl = tester.widget<InteractiveViewer>(viewer).transformationController!;
    expect(ctrl.value.getMaxScaleOnAxis(), closeTo(1.0, 0.001));

    // 双击放大到 2.5 倍，并出现「复原」
    final c = tester.getCenter(viewer);
    await tester.tapAt(c);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(c);
    await tester.pump(const Duration(milliseconds: 160));
    expect(ctrl.value.getMaxScaleOnAxis(), closeTo(2.5, 0.05));
    expect(find.text('复原'), findsOneWidget);

    // 放大后拖动平移
    final before = ctrl.value.getTranslation();
    await tester.drag(viewer, const Offset(-50, -40));
    await tester.pump(const Duration(milliseconds: 160));
    final after = ctrl.value.getTranslation();
    expect((after - before).length, greaterThan(4));

    // 复原并关闭
    await tester.tap(find.text('复原'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(ctrl.value.getMaxScaleOnAxis(), closeTo(1.0, 0.001));
    await tester.tap(find.byKey(const ValueKey('viewer-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byType(InteractiveViewer), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('点击待发送图片缩略图弹出预览，关闭后仍可移除', (tester) async {
    final app = await _pumpApp(tester);
    app.tab = 'ask';
    app.ask.pendingImage = _png;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.byKey(const ValueKey('ask-pending-image')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('待发送图片'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('viewer-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byType(InteractiveViewer), findsNothing);

    // 缩略图右上角叉号仍能移除待发送图片
    await tester.tap(find.byKey(const ValueKey('ask-remove-pending-image')));
    await tester.pump();
    expect(app.ask.pendingImage, isEmpty);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('批改上传图：点击弹出预览，「更换」仍打开图片来源面板', (tester) async {
    final app = await _pumpApp(tester);
    final picked = <String>[];
    AppStore.debugPickImage = (source) async {
      picked.add(source);
      return _png;
    };
    app.goCorrect('single');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    app.single.form.qImg = _png;
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byKey(const ValueKey('preview-题目照片')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('题目照片'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('viewer-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byType(InteractiveViewer), findsNothing);

    // 更换按钮仍弹出相册/拍摄面板
    await tester.tap(find.byKey(const ValueKey('replace-题目照片')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('相册'), findsOneWidget);
    await tester.tap(find.text('相册'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(picked, ['gallery']);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
