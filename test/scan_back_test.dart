import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/html_view.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';

Future<void> _sendSystemBack(WidgetTester tester) async {
  final packet = const JSONMethodCodec().encodeMethodCall(
    const MethodCall('popRoute'),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    packet,
    (_) {},
  );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('扫码页：有结果时返回键先收起结果，再按才退出扫码页', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    debugUrlViewBuilder = (url) => Text('WEB:$url');
    addTearDown(() => debugUrlViewBuilder = null);
    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 300));

    app.openScan();
    await _settle(tester);
    expect(app.sheet, 'scan');

    // 有结果：返回键收起结果但不退出扫码页
    app.onScanDetect('https://example.com/x');
    await _settle(tester);
    expect(app.scanRaw, 'https://example.com/x');
    await _sendSystemBack(tester);
    await _settle(tester);
    expect(app.scanRaw, '');
    expect(app.sheet, 'scan', reason: '第一次返回只收起结果，不退出扫码页');

    // 无结果：再按返回退出扫码页
    await _sendSystemBack(tester);
    await _settle(tester);
    expect(app.sheet, '');
  });

  test('handleBack：扫码结果优先清空', () {
    final app = AppState();
    addTearDown(app.dispose);
    app.openScan();
    app.onScanDetect('ABC');
    expect(app.sheet, 'scan');
    expect(app.handleBack(), isTrue);
    expect(app.scanRaw, '');
    expect(app.sheet, 'scan');
    expect(app.handleBack(), isTrue);
    expect(app.sheet, '');
  });
}
