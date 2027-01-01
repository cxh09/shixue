// Flutter 测试入口：把 learn_core 的纯 Dart 自测接进 `flutter test`。
import 'package:flutter_test/flutter_test.dart';

import 'learn_core_checks.dart';

void main() {
  test('learn_core：算法核心 + 适配层自测', () async {
    await runLearnCoreChecks();
  });
}
