// 独立运行核心自测（不依赖 flutter test / pub get）：
//   dart tool/learn_core_selftest.dart
import '../test/learn_core_checks.dart';

Future<void> main() async {
  await runLearnCoreChecks();
}
