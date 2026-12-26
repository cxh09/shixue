import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/moyu_intro.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('云游二高详情页支持浅色与深色模式配色切换', (tester) async {
    final app = AppState();
    await tester.runAsync(() async {
      await AppStore.clearData();
      await app.init();
    });
    addTearDown(app.dispose);

    Future<void> pumpTheme(String mode) async {
      app.setTheme(mode);
      await tester.pumpWidget(MaterialApp(home: AppScope(app: app, child: MoyuIntroPage(app))));
      await tester.pump();
    }

    await pumpTheme('light');
    final lightMat = tester.widget<Material>(find.byKey(const ValueKey('moyu-intro-page')));
    expect(lightMat.color!.computeLuminance(), greaterThan(0.8));
    final lightTitle = tester.widget<Text>(find.text('云游二高'));
    expect(lightTitle.style!.color!.computeLuminance(), lessThan(0.1));
    final lightBtn = tester.widget<Material>(find.ancestor(of: find.text('进入小程序'), matching: find.byType(Material)).first);
    expect(lightBtn.color, const Color(0xFF07C160));

    await pumpTheme('dark');
    final darkMat = tester.widget<Material>(find.byKey(const ValueKey('moyu-intro-page')));
    expect(darkMat.color!.computeLuminance(), lessThan(0.1));
    final darkTitle = tester.widget<Text>(find.text('云游二高'));
    expect(darkTitle.style!.color!.computeLuminance(), greaterThan(0.9));

    // 消化 setTheme 的 toast 计时器与详情页 3 秒预热计时器，避免残留 pending timer
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
  });
}
