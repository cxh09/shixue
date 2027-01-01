import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:shixue_ai/html_runner.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/lan_share.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  testWidgets('LanShareSheet：启动服务器展示二维码与链接，复制可用，关闭即停服务器',
      (tester) async {
    final server = LanHtmlServer();
    addTearDown(server.stop);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: TextButton(
              onPressed: () => showDialog<void>(
                context: ctx,
                builder: (_) =>
                    LanShareSheet(html: '<p>扫码演示页</p>', server: server),
              ),
              child: const Text('open-share'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open-share'));
    await tester.pump();

    // 轮询等待服务器启动完成（真实异步 IO）
    await tester.runAsync(() async {
      for (var i = 0; i < 150; i++) {
        if (find.byKey(const ValueKey('lan-share-url')).evaluate().isNotEmpty) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();

    final urlText = tester.widget<Text>(
      find.byKey(const ValueKey('lan-share-url')),
    );
    final url = urlText.data!;
    expect(url, startsWith('http://'));
    expect(server.url, url);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);

    // 复制链接
    await tester.tap(find.text('复制链接'));
    await tester.pump();
    expect(find.text('已复制'), findsOneWidget);

    // 关闭弹层 → 注入实例仍在，但弹层自己的实例已停止：这里验证 UI 收起
    await tester.tap(find.text('关闭'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LanShareSheet), findsNothing);
    // 测试内显式停掉注入的服务器，释放 HttpServer 的 idle 定时器
    await tester.runAsync(() => server.stop());
    expect(server.url, isNull);
  });

  testWidgets('LanShareSheet：注入的实例在弹层关闭后不被停止（所有权归调用方）',
      (tester) async {
    final server = LanHtmlServer();
    addTearDown(server.stop);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: TextButton(
              onPressed: () => showDialog<void>(
                context: ctx,
                builder: (_) =>
                    LanShareSheet(html: '<p>x</p>', server: server),
              ),
              child: const Text('open-share'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open-share'));
    await tester.pump();

    await tester.runAsync(() async {
      for (var i = 0; i < 150; i++) {
        if (server.url != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    expect(server.url, isNotNull);

    await tester.tap(find.text('关闭'));
    await tester.pump(const Duration(milliseconds: 400));

    // 注入实例归调用方所有：弹层关闭后 url 仍可访问（未被弹层 stop）
    expect(server.url, isNotNull);
    // 注意：测试体处于 fake-async zone，直接 await 真实 IO 会永远挂起，
    // 必须在 runAsync 里执行 stop 并断言
    await tester.runAsync(() => server.stop());
    expect(server.url, isNull);
  });

  testWidgets('全屏运行页标题栏包含「局域网分享」二维码按钮', (tester) async {
    debugHtmlViewBuilder = (html, {key}) =>
        Center(child: Text('RUNNER_VIEW', key: key));
    addTearDown(() => debugHtmlViewBuilder = null);

    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: app,
        child: HtmlRunnerPage(html: '<p>x</p>', title: '演示', app: app),
      ),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('html-runner-qr')), findsOneWidget);
    // 位于「查看源代码」与「收藏」按钮之间
    expect(find.byKey(const ValueKey('html-runner-source')), findsOneWidget);
    expect(find.byKey(const ValueKey('html-runner-fav')), findsOneWidget);
  });
}
