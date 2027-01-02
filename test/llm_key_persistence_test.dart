import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

Future<AppState> _freshApp() async {
  final app = AppState();
  await app.init();
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await AppStore.clearData();
    await AppStore.clearKeyStore();
  });

  test('重启后 API Key 不再丢失：主存档带上 Key', () async {
    final app1 = await _freshApp();
    app1.settings
      ..llmKey = 'sk-restart-keep'
      ..llmBaseUrl = 'https://api.example.com/v1'
      ..llmModel = 'test-model';
    await app1.stSaveAll();

    final app2 = await _freshApp();
    expect(app2.settings.llmKey, 'sk-restart-keep');
  });

  test('主数据损坏走自动备份恢复后：Key 从独立存档回填', () async {
    final app1 = await _freshApp();
    app1.settings
      ..llmKey = 'sk-keystore'
      ..llmBaseUrl = 'https://api.example.com/v1'
      ..llmModel = 'test-model';
    await app1.stSaveAll();

    // 自动备份不含 Key（导出安全设计），验证一下
    final backup = app1.buildBackupJson();
    expect(backup, isNot(contains('sk-keystore')));

    // 模拟主数据损坏：写入非法 JSON（Key 存档独立保留不受影响）
    await AppStore.writeData('corrupted-not-json{');
    final app2 = await _freshApp();
    expect(app2.settings.llmKey, 'sk-keystore',
        reason: 'stLoad 后应从独立 Key 存档回填');

    // 恢复备份（整体替换，备份设置无 Key）后 Key 仍应保留
    final ok = await app2.importBackupText(backup, replace: true);
    expect(ok, isTrue);
    expect(app2.settings.llmKey, 'sk-keystore');
  });

  test('清除设置分片 / 清空全部数据会同时清掉 Key 存档', () async {
    final app = await _freshApp();
    app.settings.llmKey = 'sk-wipe';
    await app.stSaveAll();
    expect(await AppStore.readKeyStore(), 'sk-wipe');

    app.armOrClearPart('settings');
    await app.stClearStoragePart('settings');
    expect(await AppStore.readKeyStore(), isNull);
    expect(app.settings.llmKey, isEmpty);
  });
}
