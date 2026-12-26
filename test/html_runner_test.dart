import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_runner.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/md.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

Widget _host(AppState app, Widget child) => MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    );

void main() {
  test('normalizeHtmlDocument：片段自动包装为完整文档，文档补齐 charset 与 viewport', () {
    final fragment = normalizeHtmlDocument('<div>你好</div>');
    expect(fragment, startsWith('<!DOCTYPE html>'));
    expect(fragment, contains('<meta charset="utf-8">'));
    expect(fragment, contains('name="viewport"'));
    expect(fragment, contains('<body>\n<div>你好</div>\n</body>'));

    // 只有 doctype 的片段不产生嵌套文档
    final doctypeOnly = normalizeHtmlDocument('<!DOCTYPE html>\n<div>hi</div>');
    expect(doctypeOnly, startsWith('<!DOCTYPE html>'));
    expect(RegExp(r'<!doctype', caseSensitive: false).allMatches(doctypeOnly).length,
        1);
    expect(doctypeOnly, contains('<body>\n<div>hi</div>\n</body>'));

    // 完整文档：缺失的 meta 注入到 head 内，且不重复注入
    final full = normalizeHtmlDocument(
        '<!DOCTYPE html><html><head><title>t</title></head>'
        '<body><script>var a=1;</script></body></html>');
    expect(full, contains('<meta charset="utf-8">'));
    expect(full, contains('name="viewport"'));
    expect(RegExp(r'<meta[^>]+charset', caseSensitive: false).allMatches(full).length,
        1);
    expect(RegExp('viewport', caseSensitive: false).allMatches(full).length, 1);
    expect(full, contains('<title>t</title>'));

    // 已有 charset / viewport 的文档保持原样
    const complete = '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width"></head>'
        '<body>x</body></html>';
    expect(normalizeHtmlDocument(complete), complete);

    expect(normalizeHtmlDocument('   '), '');
  });

  testWidgets('HTML 代码块渲染为可运行卡片，点击运行在应用内打开并支持重新运行与关闭',
      (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final seen = <String>[];
    debugHtmlViewBuilder = (html, {key}) {
      seen.add(html);
      return Center(child: Text('RUNNER_VIEW', key: key));
    };
    addTearDown(() => debugHtmlViewBuilder = null);

    const source = '''先看交互演示：

```html
<div id="demo">你好</div>
<script>
  document.getElementById('demo').onclick = () => console.log('ok');
</script>
```

演示结束。''';

    await tester.pumpWidget(_host(app, const MdText(source)));
    await tester.pump();

    expect(find.byType(HtmlCodeBlock), findsOneWidget);
    expect(find.text('HTML 交互演示'), findsOneWidget);
    expect(find.byKey(const ValueKey('html-run')), findsOneWidget);
    // 卡片不暴露源码，只保留标题与运行入口
    expect(find.textContaining('<div id="demo">'), findsNothing);
    expect(find.textContaining('展开全部代码'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('html-run')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('html-runner')), findsOneWidget);
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('html-runner-title')))
            .data,
        'HTML 交互演示');
    expect(find.text('运行 HTML'), findsNothing);
    expect(find.text('RUNNER_VIEW'), findsOneWidget);
    expect(seen, hasLength(1));
    // 传给运行器的 HTML 已规范化：包含 doctype、charset、viewport 与原始脚本
    expect(seen.first, startsWith('<!DOCTYPE html>'));
    expect(seen.first, contains('name="viewport"'));
    expect(seen.first, contains("document.getElementById('demo')"));

    // 重新运行：重建运行视图，重新加载 HTML
    final firstKey = tester.widget<Text>(find.text('RUNNER_VIEW')).key;
    await tester.tap(find.byKey(const ValueKey('html-runner-reload')));
    await tester.pump();
    final secondKey = tester.widget<Text>(find.text('RUNNER_VIEW')).key;
    expect(secondKey, isNot(firstKey));
    expect(seen, hasLength(2));

    // 关闭运行页
    await tester.tap(find.byKey(const ValueKey('html-runner-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('html-runner')), findsNothing);
  });

  testWidgets('普通代码块保持原有样式；流式生成中的 HTML 不显示运行按钮', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);

    await tester.pumpWidget(_host(
      app,
      const MdText('普通代码：\n\n```dart\nvoid main() {}\n```'),
    ));
    await tester.pump();
    expect(find.byType(HtmlCodeBlock), findsNothing);
    expect(find.byKey(const ValueKey('html-run')), findsNothing);
    expect(find.textContaining('void main()'), findsOneWidget);

    await tester.pumpWidget(_host(
      app,
      const MdText('生成中：\n\n```html\n<div>partial</div>\n```', typing: true),
    ));
    await tester.pump();
    expect(find.byType(HtmlCodeBlock), findsOneWidget);
    expect(find.byKey(const ValueKey('html-run')), findsNothing);
    expect(find.text('生成中…'), findsOneWidget);
    // 结束流式输出后出现运行按钮
    await tester.pumpWidget(_host(
      app,
      const MdText('生成中：\n\n```html\n<div>partial</div>\n```'),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('html-run')), findsOneWidget);
  });

  testWidgets('长 HTML 卡片同样隐藏源码，点击整张卡片即可运行', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final seen = <String>[];
    debugHtmlViewBuilder = (html, {key}) {
      seen.add(html);
      return Center(child: Text('RUNNER_VIEW', key: key));
    };
    addTearDown(() => debugHtmlViewBuilder = null);
    final lines = List.generate(30, (i) => '<p>line$i</p>').join('\n');
    await tester.pumpWidget(_host(app, MdText('```html\n$lines\n```')));
    await tester.pump();

    expect(find.byType(HtmlCodeBlock), findsOneWidget);
    expect(find.textContaining('line0'), findsNothing);
    expect(find.textContaining('line29'), findsNothing);
    expect(find.textContaining('展开全部代码'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('html-run-block')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('html-runner')), findsOneWidget);
    expect(seen.single, contains('<p>line29</p>'));
  });
}
