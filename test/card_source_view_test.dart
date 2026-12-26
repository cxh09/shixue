import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_runner.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/theme.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugHtmlViewBuilder = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('render_card 提示词：标题只由外框显示、HTML 内不写标题、背景冷白色', () {
    final fn = Llm.renderCardTool['function'] as Map;
    final props = (fn['parameters'] as Map)['properties'] as Map;
    final htmlDesc = props['html']['description'] as String;
    final titleDesc = props['title']['description'] as String;
    expect(htmlDesc, contains('#F7F9FC'));
    expect(htmlDesc.contains('不写标题') || htmlDesc.contains('不要放标题'), isTrue);
    expect(titleDesc, contains('外框上方'));

    final src = Llm.renderCardTool.toString();
    expect(src, contains('标题由 App 显示在卡片上方'));

    final fullPrompt = File('lib/llm.dart').readAsStringSync();
    expect(fullPrompt, contains('冷白色 #F7F9FC'));
    expect(fullPrompt, contains('严禁再写标题'));
  });

  testWidgets('运行页右上角源码按钮：弹出源码面板、显示冷白背景与可复制代码', (tester) async {
    String copied = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'].toString();
          }
          return null;
        });

    final html = normalizeHtmlDocument(
      '<div style="padding:8px">④ 参数化 M</div>',
    );
    final code = '<div style="padding:8px">④ 参数化 M</div>';
    debugHtmlViewBuilder = (h, {key}) =>
        ColoredBox(key: key, color: Colors.white);

    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                key: const ValueKey('open-runner'),
                onPressed: () =>
                    showHtmlRunner(ctx, code, title: '④设M与求法向量n', app: app),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-runner')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 右上角顺序：关闭 / 标题 / 查看源代码 / 收藏 / 刷新
    expect(find.byKey(const ValueKey('html-runner-source')), findsOneWidget);
    final sourceLeft = tester
        .getTopLeft(find.byKey(const ValueKey('html-runner-source')))
        .dx;
    final favLeft = tester
        .getTopLeft(find.byKey(const ValueKey('html-runner-fav')))
        .dx;
    expect(sourceLeft, lessThan(favLeft));

    await tester.tap(find.byKey(const ValueKey('html-runner-source')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const ValueKey('html-runner-source-sheet')),
      findsOneWidget,
    );
    final text = tester.widget<Text>(
      find.byKey(const ValueKey('html-runner-source-text')),
    );
    expect(text.data, contains('④ 参数化 M'));

    await tester.tap(find.byKey(const ValueKey('html-runner-source-copy')));
    await tester.pump();
    expect(copied, html);
    expect(find.text('已复制'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('html-runner-source-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('html-runner-source-sheet')),
      findsNothing,
    );
  });

  test('平台视图圆角裁剪：Android 使用混合合成 + ClipRRect，Web 设置 iframe 圆角', () {
    final io = File('lib/html_view_io.dart').readAsStringSync();
    expect(io, contains('displayWithHybridComposition: true'));
    expect(io, contains('ClipRRect('));

    final web = File('lib/html_view_web.dart').readAsStringSync();
    expect(web, contains("host.style.borderRadius = '12px'"));
    expect(web, contains("f.style.borderRadius = '12px'"));
  });

  testWidgets('源码弹层：入场动画期间不排版正文，动画结束后再挂载', (tester) async {
    debugHtmlViewBuilder = (h, {key}) => SizedBox.expand(key: key);
    addTearDown(() => debugHtmlViewBuilder = null);
    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const AppScrollBehavior(),
        home: AppScope(
          app: app,
          child: HtmlRunnerPage(
            html:
                '<div>${List.generate(200, (i) => '<p>line $i</p>').join()}</div>',
            title: '源码延迟挂载',
            app: app,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byKey(const ValueKey('html-runner-source')));
    await tester.pump(); // 弹层滑入首帧
    expect(
      find.byKey(const ValueKey('html-runner-source-sheet')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('html-runner-source-text')), findsNothing);

    await tester.pump(const Duration(milliseconds: 300)); // 入场动画 250ms 结束
    expect(
      find.byKey(const ValueKey('html-runner-source-text')),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('内嵌网页卡片：外框为 14 圆角与 1px 清晰边框', (tester) async {
    debugAdaptiveHtmlViewBuilder = (html, {key, onHeight}) =>
        ColoredBox(key: key, color: Colors.white);
    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Builder(
            builder: (_) => Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 320,
                child: InlineHtmlCard(
                  HtmlCard(title: '边框卡', html: '<div>hi</div>', offset: 0),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    final box = tester.widget<Container>(
      find.byKey(const ValueKey('html-inline-card')),
    );
    final deco = box.decoration as BoxDecoration;
    final radius = (deco.borderRadius as BorderRadius).topLeft.x;
    expect(radius, 14);
    final border = deco.border as Border;
    expect(border.top.width, 1);
    expect(border.top.color.a, greaterThan(0.5));
  });
}
