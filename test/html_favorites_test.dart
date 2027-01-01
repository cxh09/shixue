import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_runner.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/tabs/apps.dart';
import 'package:shixue_ai/widgets.dart';

Widget _host(AppState app, Widget child) => MaterialApp(
  home: AppScope(
    app: app,
    child: Scaffold(body: child),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await AppStore.clearData();
  });

  test('HtmlFavorite 序列化往返', () {
    final f = HtmlFavorite(
      id: '1',
      title: '导数演示',
      html: '<div>hi</div>',
      createdAt: '2026-12-23T13:00:00.000',
    );
    final back = HtmlFavorite.fromJson(f.toJson());
    expect(back.id, '1');
    expect(back.title, '导数演示');
    expect(back.html, '<div>hi</div>');
    expect(back.createdAt, '2026-12-23T13:00:00.000');
    // 缺省字段容错
    final empty = HtmlFavorite.fromJson({});
    expect(empty.id, '');
    expect(empty.html, '');
  });

  test('演示收藏：切换收藏并持久化恢复', () async {
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    final html = normalizeHtmlDocument('<div id="demo">hi</div>');
    expect(app.isHtmlFav(html), isFalse);

    expect(app.toggleHtmlFav('导数判单调性动态演示', html), isTrue);
    expect(app.htmlFavs, hasLength(1));
    expect(app.isHtmlFav(html), isTrue);
    expect(app.htmlFavs.first.title, '导数判单调性动态演示');

    // 再次点击取消收藏
    expect(app.toggleHtmlFav('导数判单调性动态演示', html), isFalse);
    expect(app.htmlFavs, isEmpty);
    expect(app.isHtmlFav(html), isFalse);

    // 标题为空时使用默认名称
    app.toggleHtmlFav('', html);
    expect(app.htmlFavs.first.title, 'HTML 交互演示');

    // 等异步保存落盘后，新实例能恢复收藏（轮询等待落盘，避免机器繁忙时固定延时不够）
    String? raw;
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final r = await AppStore.readData();
      if (r != null && r.contains('HTML 交互演示')) {
        raw = r;
        break;
      }
    }
    expect(raw, isNotNull);
    final decoded = jsonDecode(raw!) as Map<String, dynamic>;
    final saved = (decoded['htmlFavs'] as List).first as Map;
    expect(saved['html'], html);
    expect(saved['title'], 'HTML 交互演示');

    final again = AppState();
    await again.init();
    expect(again.htmlFavs, hasLength(1));
    expect(again.htmlFavs.first.title, 'HTML 交互演示');
    expect(again.isHtmlFav(html), isTrue);
    expect(again.htmlFavs.first.createdAt, isNotEmpty);

    // 移除收藏
    again.removeHtmlFav(again.htmlFavs.first.id);
    expect(again.htmlFavs, isEmpty);

    app.dispose();
    again.dispose();
  });

  testWidgets('运行页显示演示标题，星标可收藏 / 取消收藏', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    debugHtmlViewBuilder = (html, {key}) =>
        Center(child: Text('RUNNER_VIEW', key: key));
    addTearDown(() => debugHtmlViewBuilder = null);

    const code = '<div id="demo">hi</div><script>window.x=1;</script>';
    await tester.pumpWidget(
      _host(app, const HtmlCodeBlock(code, title: '导数判单调性动态演示')),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('html-run')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 顶部不再固定写「运行 HTML」，而是展示演示标题
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('html-runner-title'))).data,
      '导数判单调性动态演示',
    );
    expect(find.text('RUNNER_VIEW'), findsOneWidget);

    // 收藏
    final fav = find.byKey(const ValueKey('html-runner-fav'));
    expect(fav, findsOneWidget);
    await tester.tap(fav);
    await tester.pump();
    expect(app.htmlFavs, hasLength(1));
    expect(app.htmlFavs.first.title, '导数判单调性动态演示');
    expect(app.htmlFavs.first.html, normalizeHtmlDocument(code));

    // 取消收藏
    await tester.tap(fav);
    await tester.pump();
    expect(app.htmlFavs, isEmpty);

    await tester.tap(find.byKey(const ValueKey('html-runner-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // 等收藏/取消收藏的 toast 定时器结束，避免 Pending timers
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('应用页：单题/全卷入口与收藏演示，可再次运行与移除', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final html = normalizeHtmlDocument('<div id="again">again</div>');
    app.toggleHtmlFav('受力分析演示', html);
    // 等“已收藏”toast 定时器结束
    await tester.pump(const Duration(seconds: 3));

    final seen = <String>[];
    debugHtmlViewBuilder = (h, {key}) {
      seen.add(h);
      return Center(child: Text('RUNNER_VIEW', key: key));
    };
    addTearDown(() => debugHtmlViewBuilder = null);

    await tester.pumpWidget(_host(app, const AppsTab()));
    await tester.pump();

    expect(find.text('应用'), findsOneWidget);
    expect(find.text('单题批改'), findsOneWidget);
    expect(find.text('整卷批改'), findsOneWidget);
    expect(find.text('受力分析演示'), findsOneWidget);

    // 批改入口：单题 → 单题输入页；返回后再进全卷
    await tester.tap(find.byKey(const ValueKey('app-single')));
    await tester.pump();
    expect(app.tab, 'correct');
    expect(app.correctMode, 'single');
    expect(app.correctView, 'input');
    app.backToIdle();
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('app-exam')));
    await tester.pump();
    expect(app.correctMode, 'exam');
    expect(app.correctView, 'input');
    app.backToIdle();
    await tester.pump();

    // 点击收藏的演示可再次全屏运行
    final id = app.htmlFavs.first.id;
    await tester.tap(find.byKey(ValueKey('app-fav-run-$id')));
    await tester.pump();
    // 点击收藏后立刻创建运行页；动画期间只显示 loading，不加载网页
    expect(find.byKey(const ValueKey('html-runner')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(const ValueKey('html-frame-0')), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('html-runner')), findsOneWidget);
    expect(find.byKey(const ValueKey('html-frame-0')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('html-runner-title'))).data,
      '受力分析演示',
    );
    expect(seen.single, contains('<div id="again">again</div>'));

    await tester.tap(find.byKey(const ValueKey('html-runner-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 移除收藏需二次确认，取消不删除
    await tester.tap(find.byKey(ValueKey('app-fav-del-$id')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
    await tester.pump(const Duration(milliseconds: 220));
    expect(app.htmlFavs, hasLength(1));

    // 确认后移除并显示空状态
    await tester.tap(find.byKey(ValueKey('app-fav-del-$id')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pump(const Duration(milliseconds: 220));
    expect(app.htmlFavs, isEmpty);
    await tester.pump();
    expect(find.textContaining('还没有收藏的演示'), findsOneWidget);
    // 等移除收藏的 toast 定时器结束
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('运行页固定深色底，状态栏图标强制浅色', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    debugHtmlViewBuilder = (html, {key}) => SizedBox(key: key);
    addTearDown(() => debugHtmlViewBuilder = null);

    app.toggleHtmlFav('科学计算器', normalizeHtmlDocument('<div>calc</div>'));
    // 等“已收藏”toast 定时器结束
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(_host(app, const AppsTab()));
    await tester.pump();

    final id = app.htmlFavs.first.id;
    await tester.tap(find.byKey(ValueKey('app-fav-run-$id')));
    await tester.pump();
    // 点击收藏后立刻创建运行页；动画期间只显示 loading，不加载网页
    expect(find.byKey(const ValueKey('html-runner')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(const ValueKey('html-frame-0')), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('html-frame-0')), findsOneWidget);

    final region = find.ancestor(
      of: find.byKey(const ValueKey('html-runner')),
      matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
    );
    expect(region, findsOneWidget);
    final style = tester
        .widget<AnnotatedRegion<SystemUiOverlayStyle>>(region)
        .value;
    expect(style.statusBarColor, Colors.transparent);
    expect(style.statusBarIconBrightness, Brightness.light);
    expect(style.statusBarBrightness, Brightness.dark);
    expect(style.systemNavigationBarColor, Colors.transparent);
    expect(style.systemNavigationBarIconBrightness, Brightness.light);

    await tester.tap(find.byKey(const ValueKey('html-runner-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  });
}
