import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/md.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/theme.dart';
import 'package:shixue_ai/widgets.dart';

const String _md = r'''# 一级标题
普通段落，包含 **加粗**、*斜体*、~~删除线~~、`行内代码 f'(x)=3x` 与 [链接](https://example.com)。

> 引用块：导数正，原函数增。

- 无序列表项一
- 无序列表项二

1. 有序第一步
2. 有序第二步

| 题号 | 知识点 | 得分 |
| --- | --- | --- |
| 1 | 导数 | 6/12 |

```dart
void main() {
  print('hello markdown');
}
```

---

### 公式
已知函数 f(x) = x³ − 3x² + 1，求单调区间。''';

void main() {
  testWidgets('MdText renders rich markdown in dark and light', (tester) async {
    tester.binding.window.physicalSizeTestValue = const Size(390 * 3, 844 * 3);
    tester.binding.window.devicePixelRatioTestValue = 3.0;
    addTearDown(() {
      tester.binding.window.clearPhysicalSizeTestValue();
      tester.binding.window.clearDevicePixelRatioTestValue();
      C.setDark(true);
    });
    final app = AppState();
    for (final dark in [true, false]) {
      C.setDark(dark);
      await tester.pumpWidget(MaterialApp(
        home: AppScope(
          app: app,
          child: Scaffold(
            backgroundColor: C.bg,
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MdText(_md, size: 14.5, color: C.body, height: 1.78),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(MarkdownBody), findsOneWidget);
      final plain = tester
          .allWidgets
          .whereType<RichText>()
          .map((w) => w.text.toPlainText())
          .join('\n');
      expect(plain.contains('一级标题'), true);
      expect(plain.contains('void main()'), true);
      expect(plain.contains('题号'), true);
      expect(plain.contains('引用块'), true);
    }
  });

  testWidgets('MdText typing cursor does not throw', (tester) async {
    tester.binding.window.physicalSizeTestValue = const Size(360 * 3, 640 * 3);
    tester.binding.window.devicePixelRatioTestValue = 3.0;
    addTearDown(() {
      tester.binding.window.clearPhysicalSizeTestValue();
      tester.binding.window.clearDevicePixelRatioTestValue();
    });
    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: AppState(),
        child: const Scaffold(
          body: Padding(padding: EdgeInsets.all(16), child: MdText('正在输出：**加粗** f\'(x)=3x', typing: true)),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    final plain = tester.allWidgets.whereType<RichText>().map((w) => w.text.toPlainText()).join();
    expect(plain.contains('▌'), true);
  });

  test('preprocessMathMarkdown：提取公式、保护代码与普通美元符号', () {
    const src = r'''效果：$x^{2}$、$a_{n}$

$$\frac{a}{b} + \sqrt{b^{2}-4ac}$$

写法：`$y$`，价格 $5 和 $6，转义 \$z\$，\(u^{2}\)、\[v^{2}\]''';
    final out = preprocessMathMarkdown(src);
    // 行内、块级与 \(..\)、\[..\] 公式都已转为占位 token
    expect(out.contains(r'$x^{2}$'), false);
    expect(out.contains(r'\frac{a}{b}'), false);
    expect(out.contains(r'\(u^{2}\)'), false);
    expect(out.contains(r'\[v^{2}\]'), false);
    expect(kMathTokenStart.allMatches(out).length, 5);
    // 代码内的 $y$ 原样保留
    expect(out.contains(r'`$y$`'), true);
    // 普通金额与转义美元符号不被当作公式
    expect(out.contains(r'价格 $5 和 $6'), true);
    expect(out.contains(r'\$z\$'), true);
  });

  testWidgets('MdText 渲染行内与块级 LaTeX 公式', (tester) async {
    tester.binding.window.physicalSizeTestValue = const Size(390 * 3, 844 * 3);
    tester.binding.window.devicePixelRatioTestValue = 3.0;
    addTearDown(() {
      tester.binding.window.clearPhysicalSizeTestValue();
      tester.binding.window.clearDevicePixelRatioTestValue();
    });
    await tester.pumpWidget(MaterialApp(
      home: AppScope(
        app: AppState(),
        child: const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: MdText(
              '效果：\$x^{2}\$、\$a_{n}\$、\$x_{1}^{2}\$\n\n'
              r'$$\frac{a}{b} + \sqrt{b^{2}-4ac}$$'
              '\n\n'
              r'写法：`$y^{2}$` 与 $$\begin{cases} x^{2}, & x \ge 0 \\ -x, & x < 0 \end{cases}$$',
              size: 14.5,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    // 3 个行内公式 + 2 个块级公式
    expect(find.byType(Math), findsNWidgets(5));
    final plain = tester
        .allWidgets
        .whereType<RichText>()
        .map((w) => w.text.toPlainText())
        .join('\n');
    // 行内公式不再以 $...$ 原文出现，代码里的写法保留原文
    expect(plain.contains(r'$x^{2}$'), isFalse);
    expect(plain.contains(r'$\frac{a}{b}'), isFalse);
    expect(plain.contains(r'$y^{2}$'), isTrue);
    expect(plain.contains('效果：'), isTrue);
  });
}
