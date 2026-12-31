import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

const _tinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

void main() {
  testWidgets('ProfileAvatar：有图片时由 ClipOval 圆形裁剪且不铺主题色底',
      (WidgetTester tester) async {
    final app = AppState();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: Center(
            child: ProfileAvatar(
              avatar: 'data:image/png;base64,$_tinyPngBase64',
              initial: '测',
              size: 68,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final img = find.byType(Image);
    expect(img, findsOneWidget);
    // 图片被 ClipOval 裁剪为圆形
    expect(
      find.ancestor(of: img, matching: find.byType(ClipOval)),
      findsOneWidget,
    );
    // 不再用主题色填充圆形底（避免图片边缘/透明处露出背景色块）
    final accent = app.accent.hex;
    final accentBoxes = tester
        .widgetList<ColoredBox>(find.byType(ColoredBox))
        .where((b) => b.color == accent)
        .toList();
    expect(accentBoxes, isEmpty);
  });

  testWidgets('ProfileAvatar：无图片时显示主题色圆底与首字',
      (WidgetTester tester) async {
    final app = AppState();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          app: app,
          child: const Center(
            child: ProfileAvatar(avatar: '', initial: '测', size: 68),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(Image), findsNothing);
    expect(find.text('测'), findsOneWidget);
    final accentBoxes = tester
        .widgetList<ColoredBox>(find.byType(ColoredBox))
        .where((b) => b.color == app.accent.hex)
        .toList();
    expect(accentBoxes, hasLength(1));
  });
}
