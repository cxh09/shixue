import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/moyu_intro.dart';
import 'package:shixue_ai/moyu_page.dart';
import 'package:shixue_ai/scan.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('退出小程序：立刻停掉 WebView 音频并卸载页面（BGM 不残留）', (
    tester,
  ) async {
    var disposeCount = 0;
    debugMoyuDisposeForTest = () => disposeCount++;
    debugUrlViewBuilder = (url) => const SizedBox(key: ValueKey('fake-moyu'));
    addTearDown(() {
      debugMoyuDisposeForTest = null;
      debugUrlViewBuilder = null;
    });

    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      MaterialApp(home: AppScope(app: app, child: MoyuPage(app))),
    );
    await tester.pump();
    expect(disposeCount, 0, reason: '小程序打开时不应清理 WebView');

    // 退出小程序（sheet 关闭）：必须在 WebView 被拆除前就停音
    app.sheet = '';
    app.touch();
    await tester.pump();
    expect(disposeCount, greaterThanOrEqualTo(1));
  });

  testWidgets('停留 3 秒后后台预加载小程序，进入时结束预热', (tester) async {
    var prewarmCount = 0;
    debugMoyuPrewarmForTest = () => prewarmCount++;
    debugMoyuPrewarmViewBuilder =
        (onDone) => const SizedBox(key: ValueKey('prewarm-view'));
    addTearDown(() {
      debugMoyuPrewarmForTest = null;
      debugMoyuPrewarmViewBuilder = null;
    });

    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      MaterialApp(home: AppScope(app: app, child: MoyuIntroPage(app))),
    );
    await tester.pump();
    expect(prewarmCount, 0, reason: '刚进入入口页还不预热');
    expect(find.byKey(const ValueKey('prewarm-view')), findsNothing);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(prewarmCount, 1, reason: '停留 3 秒后应在后台预加载');
    expect(find.byKey(const ValueKey('prewarm-view')), findsOneWidget);

    // 进入小程序前结束预热，避免与正式 WebView 抢大模型资源
    await tester.tap(find.byKey(const ValueKey('moyu-intro-enter')));
    await tester.pump();
    expect(app.sheet, 'moyu');
    expect(find.byKey(const ValueKey('prewarm-view')), findsNothing);
  });

  test('扫码取景框四个角朝向各不相同', () {
    const size = Size(32, 32);
    final tl = scanCornerSegments(top: true, left: true, size: size);
    final tr = scanCornerSegments(top: true, left: false, size: size);
    final bl = scanCornerSegments(top: false, left: true, size: size);
    final br = scanCornerSegments(top: false, left: false, size: size);

    // 四角互不相同
    expect(tl, isNot(tr));
    expect(tl, isNot(bl));
    expect(tl, isNot(br));
    expect(tr, isNot(bl));
    expect(tr, isNot(br));
    expect(bl, isNot(br));

    // 左上：角点在左上，横向向右、纵向向下延伸
    expect(tl[0], const Offset(2, 2));
    expect(tl[1].dx, greaterThan(tl[0].dx));
    expect(tl[2].dy, greaterThan(tl[0].dy));

    // 右上：角点在右上，横向向左、纵向向下延伸
    expect(tr[0], const Offset(30, 2));
    expect(tr[1].dx, lessThan(tr[0].dx));
    expect(tr[2].dy, greaterThan(tr[0].dy));

    // 左下：角点在左下，横向向右、纵向向上延伸
    expect(bl[0], const Offset(2, 30));
    expect(bl[1].dx, greaterThan(bl[0].dx));
    expect(bl[2].dy, lessThan(bl[0].dy));

    // 右下：角点在右下，横向向左、纵向向上延伸
    expect(br[0], const Offset(30, 30));
    expect(br[1].dx, lessThan(br[0].dx));
    expect(br[2].dy, lessThan(br[0].dy));
  });
}
