import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android 明文流量收敛：仅本地回环放行，不再全局 usesCleartextTraffic', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:networkSecurityConfig="@xml/network_security_config"'));
    expect(manifest, isNot(contains('usesCleartextTraffic')));

    final config = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();
    expect(config, contains('<base-config cleartextTrafficPermitted="false">'));
    expect(config, contains('<domain-config cleartextTrafficPermitted="true">'));
    expect(config, contains('>localhost</domain>'));
    expect(config, contains('>127.0.0.1</domain>'));
    expect(config, contains('>10.0.2.2</domain>'));
  });

  test('Release 构建开启混淆与资源裁剪，并提供 keep 规则', () {
    final gradle = File('android/app/build.gradle').readAsStringSync();
    expect(gradle, contains('minifyEnabled = true'));
    expect(gradle, contains('shrinkResources = true'));
    expect(gradle, contains("proguard-rules.pro"));
    expect(File('android/app/proguard-rules.pro').existsSync(), true);
  });

  test('README 不再是 Flutter 默认模板', () {
    final readme = File('README.md').readAsStringSync();
    expect(readme, contains('拾学 AI'));
    expect(readme, contains('tool/bump_version.dart'));
    expect(readme, isNot(contains('A new Flutter project')));
  });
}
