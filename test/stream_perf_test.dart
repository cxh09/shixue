import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/md.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/tabs/ask.dart';
import 'package:shixue_ai/theme.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('streamStableSplit：只在顶层空行切分，代码块/公式块内不切', () {
    // 普通段落
    expect(streamStableSplit('第一段\n\n第二段'), 5);
    expect(streamStableSplit('只有一段\n没有空行'), -1);
    // 结尾是空行时回退到上一个边界，保证尾部仍有可见内容
    expect(streamStableSplit('第一段\n\n第二段\n\n'), 5);

    // 围栏代码块内部的空行不能作为边界，只能在闭合围栏之后切
    const fenced = '开头段落\n\n```dart\nvoid main() {\n\n  print(1);\n}\n```\n\n结尾段落';
    final cutFence = streamStableSplit(fenced);
    expect(cutFence, greaterThan(0));
    expect(fenced.substring(0, cutFence).trimRight().endsWith('```'), isTrue);
    expect(fenced.substring(cutFence), '结尾段落');

    // $$ 公式块内部的空行同样不切
    const math = '设函数\n\n\$\$\na = b\n\nc = d\n\$\$\n\n综上';
    final cutMath = streamStableSplit(math);
    expect(cutMath, greaterThan(0));
    expect(math.substring(0, cutMath).trimRight().endsWith(r'$$'), isTrue);
    expect(math.substring(cutMath), '综上');

    // 代码块未闭合（仍在输出中）时，块前面的边界仍可安全冻结
    const openFence = '说明文字\n\n```python\nprint(1)\n\nprint(2)';
    final cutOpen = streamStableSplit(openFence);
    expect(cutOpen, '说明文字\n\n'.length);
  });

  test('streamStableSplit：列表项/标题/围栏后可直接成块，尾段保持有界', () {
    // 有序列表：切在最后一个同级列表项前，尾段从该项重新开始（编号靠起始数字保持）
    const ol = '1. 第一步\n2. 第二步\n3. 第三步';
    expect(streamStableSplit(ol), ol.indexOf('3. 第三步'));
    expect(ol.substring(streamStableSplit(ol)), '3. 第三步');

    // 无序列表
    const ul = '- 甲\n- 乙\n- 丙';
    expect(streamStableSplit(ul), ul.indexOf('- 丙'));

    // 嵌套列表按顶层同级项切分，不切开嵌套项
    const nested = '1. 一\n   - 子项\n2. 二\n3. 三';
    expect(streamStableSplit(nested), nested.indexOf('3. 三'));

    // 段落直接接列表（有序从 1 开始可打断段落）
    const para = '说明：\n1. 第一步\n2. 第二步';
    expect(streamStableSplit(para), para.indexOf('2. 第二步'));

    // 标题可以直接打断段落
    const head = '前文一句\n## 小节\n正文内容';
    expect(streamStableSplit(head), head.indexOf('##'));

    // 围栏闭合后紧跟的段落也可成块
    const fence = '```js\nconst a = 1;\n```\n后续说明';
    expect(streamStableSplit(fence), fence.indexOf('后续说明'));

    // 代码块内的列表标记不切
    const inFence = '```text\n1. 不是列表\n2. 也不是\n```';
    expect(streamStableSplit(inFence), -1);
  });

  testWidgets('MdText 复用样式表，父级重建不触发 Markdown 重新解析', (tester) async {
    final app = AppState();
    final rebuilt = ValueNotifier<int>(0);
    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: rebuilt,
            builder: (context, v, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const MdText('不变的历史消息 **加粗**'),
                Text('count $v'),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    final sheet1 =
        tester.widget<MarkdownBody>(find.byType(MarkdownBody)).styleSheet;
    rebuilt.value++;
    await tester.pump();
    final sheet2 =
        tester.widget<MarkdownBody>(find.byType(MarkdownBody)).styleSheet;
    expect(identical(sheet1, sheet2), isTrue);
  });

  testWidgets('StreamMdText 流式输出时冻结已完成段落，只更新末尾尾巴', (tester) async {
    final app = AppState();
    final data = ValueNotifier<String>('第一段说明\n\n第二段正在输');
    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(
          body: ValueListenableBuilder<String>(
            valueListenable: data,
            builder: (context, v, _) =>
                StreamMdText(v, size: 14.5, color: C.body, height: 1.78, typing: true),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(find.byType(MarkdownBody), findsNWidgets(2));
    final prefix1 = tester.widget<MdText>(find.byType(MdText).first);
    expect(prefix1.typing, isFalse);
    final tail1 = tester.widget<MdText>(find.byType(MdText).last);
    expect(tail1.typing, isTrue);
    // 光标出现在末尾尾巴里
    var plain = tester
        .allWidgets
        .whereType<RichText>()
        .map((w) => w.text.toPlainText())
        .join();
    expect(plain.contains('第一段说明'), isTrue);
    expect(plain.contains('第二段正在输'), isTrue);
    expect(plain.contains('▌'), isTrue);

    // 追加到当前段落：前缀保持同一个 MdText 实例（整棵子树不重建）
    data.value = '第一段说明\n\n第二段正在输入更多内容';
    await tester.pump();
    final prefix2 = tester.widget<MdText>(find.byType(MdText).first);
    expect(identical(prefix1, prefix2), isTrue);

    // 输入到下一个段落边界：只把新增完成的段落冻结成新块追加，
    // 已冻结的第一块仍复用同一实例（不重新解析越来越长的全部前缀）
    data.value = '第一段说明\n\n第二段完成了。\n\n第三段开始';
    await tester.pump();
    expect(find.byType(MarkdownBody), findsNWidgets(3));
    final mdts = tester.widgetList<MdText>(find.byType(MdText)).toList();
    expect(identical(mdts.first, prefix1), isTrue);
    expect(mdts.first.data.contains('第一段说明'), isTrue);
    expect(mdts[1].data.contains('第二段完成了'), isTrue);
    expect(mdts[1].typing, isFalse);
    final tail3 = mdts.last;
    expect(tail3.data.contains('第三段开始'), isTrue);
    expect(tail3.typing, isTrue);

    // 已冻结块与尾段之间保留块间距，总高度与单块渲染一致（不出现坍缩）
    expect(find.byType(SizedBox), findsWidgets);
  });

  testWidgets('StreamMdText 列表切分后编号连续，高度与整段渲染一致', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    const text = '1. 第一项内容\n2. 第二项内容\n3. 第三项内容\n4. 第四';
    final w = 360.0;
    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: w,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MdText(
                    text,
                    key: const ValueKey('single'),
                    size: 14.5,
                    color: C.body,
                    height: 1.78,
                  ),
                  StreamMdText(
                    text,
                    key: const ValueKey('stream'),
                    size: 14.5,
                    color: C.body,
                    height: 1.78,
                    typing: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    final hSingle =
        tester.getSize(find.byKey(const ValueKey('single'))).height;
    final hStream =
        tester.getSize(find.byKey(const ValueKey('stream'))).height;
    // 流式切分后（多个列表项子树）总高度与单块渲染基本一致（光标多 1 行内字符）
    expect((hStream - hSingle).abs(), lessThan(30));
    final texts = tester
        .widgetList<Text>(find.textContaining(RegExp(r'^[1-4]\.')))
        .map((t) => t.data)
        .join(',');
    // 1、2、3、4 编号都出现（切分不改编号）
    for (final n in ['1.', '2.', '3.', '4.']) {
      expect(texts.contains(n), isTrue, reason: texts);
    }
  });

  test('高频流式增量被合并通知，最终文本不丢失', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers
          .set('content-type', 'text/event-stream; charset=utf-8');
      req.response.bufferOutput = false;
      for (var i = 0; i < 240; i++) {
        req.response.write(
            'data: {"choices":[{"delta":{"content":"字"}}]}\n\n');
      }
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });
    await AppStore.clearData();
    final app = AppState();
    await app.init();
    app.settings
      ..llmBaseUrl = 'http://127.0.0.1:${server.port}/v1'
      ..llmKey = 'sk-test'
      ..llmModel = 'deepseek-chat';
    var notifies = 0;
    app.addListener(() => notifies++);
    await app.sendAsk('请连续输出');
    final last = app.ask.messages.last;
    expect(last.text, '字' * 240);
    // 240 条增量不会触发 240 次全局刷新，但收尾必定刷新到最终内容
    expect(notifies, lessThan(120));
    expect(notifies, greaterThan(0));
    app.dispose();
  });

  testWidgets('答疑流式输出：手动上滑查看历史后不再被拽回底部', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages
      ..clear()
      ..add(ChatMsg(role: 'user', text: '历史提问'));
    final ai = ChatMsg(
      role: 'ai',
      typing: true,
      text: List.generate(40, (i) => '第 $i 段：' + '这是历史回复的内容。' * 6)
          .join('\n\n'),
    );
    app.ask.messages.add(ai);
    app.switchTab('ask');
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    final listView = find.descendant(
      of: find.byType(AskTab),
      matching: find.byType(ListView),
    );
    expect(listView, findsOneWidget);
    final controller = tester.widget<ListView>(listView).controller!;
    expect(controller.position.maxScrollExtent, greaterThan(200));
    // 初始与发送新消息后：跟随最新内容停在底部
    expect(controller.position.pixels,
        closeTo(controller.position.maxScrollExtent, 1));

    // 上滑阅读前面的内容
    await tester.drag(listView, const Offset(0, 500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final away = controller.position.pixels;
    expect(away, lessThan(controller.position.maxScrollExtent - 64));

    // 模型继续输出：列表不应把用户拽回底部
    ai.text = '${ai.text}\n\n新输出的一段内容';
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.position.pixels, closeTo(away, 0.5));

    // 用户自己滑回底部后恢复自动跟随
    await tester.drag(listView, const Offset(0, -3000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.position.maxScrollExtent - controller.position.pixels,
        lessThanOrEqualTo(64));
    ai.text = '${ai.text}\n\n再来一段新的内容';
    app.touch();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // 等待上一轮惯性滚动回弹与新增内容的布局收敛
    await tester.pump(const Duration(milliseconds: 600));
    expect(controller.position.pixels,
        closeTo(controller.position.maxScrollExtent, 1));
  });
}
