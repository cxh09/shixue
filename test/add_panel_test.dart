import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/image_sheet.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

const _tinyJpeg = 'data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/yQALCAABAAEBAREA/8wABgAQEAX/2gAIAQEAAD8A0s8g/9k=';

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
    AppStore.debugPickMultiImages = null;
  });

  testWidgets('答疑加号：在输入栏下方展开微信式网格面板，再点收起', (tester) async {
    final app = await _pumpApp(tester);
    app.tab = 'ask';
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final addBtn = find.byKey(const ValueKey('ask-add-btn'));
    expect(addBtn, findsOneWidget);
    expect(find.byType(AddGridPanel), findsNothing);

    await tester.tap(addBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(AddGridPanel), findsOneWidget);
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('拍摄'), findsOneWidget);
    // 内联加号面板不显示底部弹层的标题区
    expect(find.text('添加图片'), findsNothing);
    // 面板在输入栏正下方，展开时底部 4 个 Tab 收起，面板贴到屏幕底部
    final panel = tester.getRect(find.byType(AddGridPanel));
    expect(panel.left, closeTo(0, 0.5));
    expect(panel.width, closeTo(390, 1));
    expect(panel.bottom, lessThanOrEqualTo(844.0));
    expect(panel.top, greaterThan(500));
    expect(
      find.byKey(const ValueKey('root-bottom-bar')).hitTestable(),
      findsNothing,
    );

    // 再点一次加号收起
    await tester.tap(addBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AddGridPanel), findsNothing);
    // 面板收起后底部 Tab 栏恢复
    expect(
      find.byKey(const ValueKey('root-bottom-bar')).hitTestable(),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('答疑加号面板：点相册后收起面板并带上待发送图片', (tester) async {
    final app = await _pumpApp(tester);
    final picked = <String>[];
    AppStore.debugPickImage = (source) async {
      picked.add(source);
      return _tinyJpeg;
    };
    app.tab = 'ask';
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byKey(const ValueKey('ask-add-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AddGridPanel), findsOneWidget);

    await tester.tap(find.text('相册'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(picked, ['gallery']);
    expect(app.ask.pendingImage, _tinyJpeg);
    expect(find.byType(AddGridPanel), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('已上传文档后仍可展开加号面板继续选择图片', (tester) async {
    final app = await _pumpApp(tester);
    final picked = <String>[];
    AppStore.debugPickImage = (source) async {
      picked.add(source);
      return _tinyJpeg;
    };
    app.ask.pendingDocs.add(
      DocAttachment(
        name: '题目.pdf',
        size: 2048,
        purpose: 'user_data',
        fileId: 'file-1',
        uploading: false,
      ),
    );
    app.tab = 'ask';
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byKey(const ValueKey('ask-add-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AddGridPanel), findsOneWidget);
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('文档'), findsOneWidget);

    await tester.tap(find.text('相册'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(picked, ['gallery']);
    expect(app.ask.pendingImage, _tinyJpeg);
    // 文档保留，图片追加成功
    expect(app.ask.pendingDocs.length, 1);
    expect(find.byType(AddGridPanel), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('批改输入页上传图片：弹出同款微信式网格面板', (tester) async {
    final app = await _pumpApp(tester);
    final picked = <String>[];
    AppStore.debugPickImage = (source) async {
      picked.add(source);
      return _tinyJpeg;
    };
    app.goCorrect('single');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('题目照片'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AddGridPanel), findsOneWidget);
    expect(find.text('添加图片'), findsOneWidget);
    expect(find.text('选择拍摄或从相册上传'), findsOneWidget);
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('拍摄'), findsOneWidget);

    await tester.tap(find.text('拍摄'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(picked, ['camera']);
    expect(app.single.form.qImg, _tinyJpeg);
    expect(find.byType(AddGridPanel), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('电脑模式：图片来源面板多出「手机联动」，点击弹出手机联动', (tester) async {
    final app = await _pumpApp(tester);
    app.setPcMode(true);
    await tester.pump();
    app.goCorrect('single');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('题目照片'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AddGridPanel), findsOneWidget);
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('拍摄'), findsNothing);
    expect(find.text('手机联动'), findsOneWidget);
    expect(find.text('添加图片（电脑端）'), findsOneWidget);

    // 点击手机联动：收起面板并弹出手机联动弹层（真实 server 启动失败时也显示错误态）
    await tester.tap(find.text('手机联动'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AddGridPanel), findsNothing);
    expect(find.text('手机联动'), findsOneWidget);

    // 关闭弹层：返回时清空状态
    final done = find.byKey(const ValueKey('phone-sync-done'));
    if (done.evaluate().isNotEmpty) {
      await tester.tap(done);
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('电脑模式：答疑加号面板点「相册」走本地选图，不再弹手机联动', (tester) async {
    final app = await _pumpApp(tester);
    app.tab = 'ask';
    app.setPcMode(true);
    await tester.pump(const Duration(milliseconds: 300));

    AppStore.debugPickMultiImages = () async => const [_tinyJpeg];
    await tester.tap(find.byKey(const ValueKey('ask-add-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('拍摄'), findsNothing);

    await tester.tap(find.text('相册'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('手机联动'), findsNothing);
    expect(app.ask.pendingImages, contains(_tinyJpeg));

    await tester.pump(const Duration(seconds: 3));
    app.dispose();
  });
}
