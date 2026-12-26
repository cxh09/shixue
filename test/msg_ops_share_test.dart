import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('AI 回复底部操作栏的分享与长按分享一致：弹出文字/图片/复制面板', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    app.ask.messages = [
      ChatMsg(role: 'user', text: '摸鱼一刻'),
      ChatMsg(role: 'ai', text: '懂你意思😉', actionUrl: 'https://sz2g-nanshan-campus.netlify.app/'),
    ];
    app.tab = 'ask';
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 400));

    final shareIcon = find.byWidgetPredicate((w) => w is Icon && w.icon == LucideIcons.share);
    expect(shareIcon, findsOneWidget);
    await tester.ensureVisible(shareIcon);
    await tester.pump();
    await tester.tap(shareIcon);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const ValueKey('msg-share-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('share-opt-text')), findsOneWidget);
    expect(find.byKey(const ValueKey('share-opt-image')), findsOneWidget);
    expect(find.byKey(const ValueKey('share-opt-copy')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('msg-share-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(seconds: 4));
    app.dispose();
  });
}
