import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/overlays.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/theme.dart';

void main() {
  test('主题色固定为青绿：旧数据里的其他强调色也按绿色生效', () {
    final app = AppState();
    app.settings.accent = 'blue';
    expect(app.accent.key, 'green');
    expect(app.accent.hex, const Color(0xFF04D99A));
    // 可用强调色列表只剩青绿一套
    expect(kAccents.length, 1);
    expect(kAccents.first.key, 'green');

    // 浅色主题下依然是青绿色系
    app.settings.theme = 'light';
    C.setDark(app.isDark);
    expect(app.accent.key, 'green');
    expect(app.accent.hex, const Color(0xFF05A97E));
    C.setDark(true);
  });

  testWidgets('外观选项页包含显示模式、字体大小与内置字体，不再显示强调色选择',
      (WidgetTester tester) async {
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    app.openSheet('appearance');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(SheetPage), findsOneWidget);
    expect(find.text('外观选项'), findsOneWidget);
    expect(find.text('显示模式'), findsOneWidget);
    expect(find.text('字体大小'), findsOneWidget);
    expect(find.text('软件内置字体'), findsOneWidget);
    expect(find.text('深色'), findsOneWidget);
    expect(find.text('浅色'), findsOneWidget);
    // 强调色选择区块与其选项均已移除
    expect(find.text('强调色'), findsNothing);
    for (final label in ['蓝', '紫', '橙', '玫红']) {
      expect(find.text(label), findsNothing);
    }

    // 切换浅色后主题色仍是青绿
    app.setTheme('light');
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.accent.key, 'green');
    expect(app.accent.hex, const Color(0xFF05A97E));
    expect(find.text('强调色'), findsNothing);

    app.dispose();
  });
}
