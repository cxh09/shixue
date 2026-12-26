import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  testWidgets('隐藏 Tab 不随全局状态通知重建，激活后才恢复订阅', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    var active = false;
    var builds = 0;
    late StateSetter setOuter;

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: StatefulBuilder(
            builder: (context, setState) {
              setOuter = setState;
              return ActiveScope(
                active: active,
                child: Builder(
                  builder: (ctx) {
                    builds++;
                    final a = AppScope.of(ctx);
                    return Text('accent:${a.accent.key}');
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(builds, 1);

    // 隐藏状态下全局通知不应触发重建
    app.touch();
    await tester.pump();
    expect(builds, 1);

    // 激活后开始订阅
    setOuter(() => active = true);
    await tester.pump();
    expect(builds, 2);
    app.touch();
    await tester.pump();
    expect(builds, 3);
  });

  testWidgets('流式输出：历史消息里的网页卡片不随新内容重建', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    addTearDown(app.dispose);
    app.ask.messages = [
      ChatMsg(role: 'user', text: '第一问'),
      ChatMsg(
        role: 'ai',
        text: '先看卡片：\n\n继续说。',
        cards: [
          HtmlCard(title: '历史卡片', html: '<div>old card</div>', offset: 4),
        ],
      ),
      ChatMsg(role: 'user', text: '第二问'),
      ChatMsg(role: 'ai', text: '新回答'),
    ];

    var cardViews = 0;
    final old = debugAdaptiveHtmlViewBuilder;
    debugAdaptiveHtmlViewBuilder =
        (html, {Key? key, ValueChanged<double>? onHeight}) {
          cardViews++;
          return ColoredBox(key: key, color: Colors.white);
        };
    addTearDown(() => debugAdaptiveHtmlViewBuilder = old);

    await tester.pumpWidget(ShixueApp(app));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(cardViews, 1);

    // 模拟流式输出：只更新最后一条消息，历史消息与卡片应复用缓存
    app.ask.messages.last.text = '新回答，继续输出更多内容';
    app.touch();
    await tester.pump();
    expect(find.textContaining('继续输出更多内容'), findsOneWidget);
    expect(cardViews, 1);

    for (var i = 0; i < 3; i++) {
      app.ask.messages.last.text += '，第$i段';
      app.touch();
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.textContaining('第2段'), findsOneWidget);
    expect(cardViews, 1);
  });
}
