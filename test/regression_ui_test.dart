import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/html_runner.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/tabs/apps.dart';
import 'package:shixue_ai/theme.dart';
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

  testWidgets('应用页进入单题批改后系统返回，回到应用页', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    app.switchTab('correct');
    await tester.pumpWidget(_host(app, const AppsTab()));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('app-single')));
    await tester.pump();
    expect(app.correctView, 'input');
    expect(app.correctMode, 'single');

    expect(app.handleBack(), isTrue);
    await tester.pump();
    expect(app.tab, 'correct');
    expect(app.correctView, 'idle');
    expect(find.byType(AppsTab), findsOneWidget);
  });

  testWidgets('窄屏浅色主题：应用页长标题收藏不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState();
    addTearDown(app.dispose);
    app.settings.theme = 'light';
    C.setDark(false);
    addTearDown(() => C.setDark(true));
    app.toggleHtmlFav(
      '一个特别特别长的导数单调性动态演示标题用来测试溢出情况',
      '<div>demo</div>',
    );
    await tester.pumpWidget(_host(app, const AppsTab()));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('应用'), findsOneWidget);
    expect(find.text('整卷批改'), findsOneWidget);
    expect(find.textContaining('演示收藏'), findsWidgets);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('窄屏浅色主题：提问卡片四个长选项不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState();
    addTearDown(app.dispose);
    app.settings.theme = 'light';
    C.setDark(false);
    addTearDown(() => C.setDark(true));
    final msg = ChatMsg(
      role: 'ai',
      text: '',
      askQuestion: '你希望我先从哪一个步骤开始详细讲解这道函数的题目？',
      askOptions: const [
        '先讲求导与定义域',
        '先讲单调区间判断',
        '先讲极值与最值',
        '先讲图像变换规律',
      ],
    );
    app.ask.messages = [msg];
    await tester.pumpWidget(_host(
      app,
      SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: AiTextBlock(msg),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('ask-user-option-3')), findsOneWidget);
  });

  testWidgets('答疑页流式正文被截断：只保留正文与中断提示，不出现空卡片', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final msg = ChatMsg(
      role: 'ai',
      text: '先说明演示的目的，',
      note: '生成中断：回答超过长度上限被截断，请重试或拆分问题',
      typing: false,
    );
    app.ask.messages = [msg];
    await tester.pumpWidget(_host(
      app,
      SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: AiTextBlock(msg, note: msg.note),
      ),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('html-run-block')), findsNothing);
    expect(find.textContaining('生成中断'), findsOneWidget);
  });

  testWidgets('运行页：重新运行会重建 HTML 视图，标题保持', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final seen = <String>[];
    debugHtmlViewBuilder = (h, {key}) {
      seen.add('${key ?? ''}|$h');
      return Center(child: Text('VIEW', key: key));
    };
    addTearDown(() => debugHtmlViewBuilder = null);

    await tester.pumpWidget(_host(
      app,
      const HtmlCodeBlock('<div id="demo">x</div>', title: '演示标题'),
    ));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('html-run')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(seen, hasLength(1));

    await tester.tap(find.byKey(const ValueKey('html-runner-reload')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(seen, hasLength(2));
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('html-runner-title')))
          .data,
      '演示标题',
    );
    // 关闭后视图正常卸载
    await tester.tap(find.byKey(const ValueKey('html-runner-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('html-runner')), findsNothing);
  });

  testWidgets('答疑生成中显示停止按钮，点击即可停止', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    app.tab = 'ask';
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '你好'),
      ChatMsg(role: 'user', text: '问题'),
      ChatMsg(role: 'ai', text: '正在思考…', typing: true, pending: true),
    ];
    app.ask.asking = true;
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    final stop = find.byKey(const ValueKey('ask-stop'));
    expect(stop, findsOneWidget);
    expect(find.byKey(const ValueKey('ask-add-btn')), findsOneWidget);
    await tester.tap(stop);
    await tester.pump();
    expect(app.ask.asking, isFalse);
    // 只有占位没有正文：消息被移除，不留下「正在思考…」
    expect(app.ask.messages.last.role, 'user');
    expect(app.ask.messages.last.text, '问题');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('工具调用阶段：显示加载占位、隐藏已完成操作栏', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    app.tab = 'ask';
    final ai = ChatMsg(role: 'ai', text: '先看结论：', toolStatus: '正在生成卡片…');
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '你好'),
      ChatMsg(role: 'user', text: '问题'),
      ai,
    ];
    app.ask.asking = true;
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));
    List<String> labels() => find
        .byType(Semantics)
        .evaluate()
        .map((e) => (e.widget as Semantics).properties.label)
        .whereType<String>()
        .toList();

    // 工具调用中：正文末尾有加载提示，且不出现复制/点赞等已完成操作栏
    expect(find.byKey(const ValueKey('ai-tool-status')), findsOneWidget);
    expect(find.text('正在生成卡片…'), findsOneWidget);
    expect(labels(), isNot(contains('复制')));

    // 生成结束：占位清除，操作栏恢复
    ai.toolStatus = '';
    app.ask.asking = false;
    app.touch();
    await tester.pump();
    expect(find.byKey(const ValueKey('ai-tool-status')), findsNothing);
    expect(labels(), contains('复制'));
  });

  testWidgets('新对话直接新建会话，旧会话保留并可切回', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    app.tab = 'ask';
    app.ask.messages = [
      ChatMsg(role: 'ai', text: '你好'),
      ChatMsg(role: 'user', text: '第一问'),
    ];
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    final oldId = app.askSessionList.first.id;
    await tester.tap(find.bySemanticsLabel('新对话'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    // 不再弹确认框：直接开一个空白会话，旧会话保留在侧边栏
    expect(find.byKey(const ValueKey('confirm-ok')), findsNothing);
    expect(app.ask.messages.length, 1);
    expect(app.askSessionList.length, 1);
    expect(app.askSessionList.first.id, oldId);

    // 切回旧会话，两轮消息都在
    app.openAskSession(oldId);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(app.ask.messages.length, 2);
    expect(app.ask.messages.last.text, '第一问');
  });
}
