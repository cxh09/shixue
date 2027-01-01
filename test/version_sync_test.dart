import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/models.dart';

void main() {
  test('版本号同步：pubspec.yaml 与 models.dart kAppVersion 保持一致', () {
    final pub = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$', multiLine: true)
        .firstMatch(pub);
    expect(m, isNotNull, reason: 'pubspec.yaml 需要 version: x.y.z+build');
    expect(
      kAppVersion,
      m!.group(1),
      reason: '改版本请运行 dart run tool/bump_version.dart，不要只改一处',
    );
    expect(int.parse(m.group(2)!), greaterThan(0));
  });

  test('旧备份里的保留上限字段被忽略，设置不再包含上限项', () {
    final s = Settings();
    final json = s.toJson();
    expect(json.containsKey('sessionLimit'), isFalse);
    expect(json.containsKey('favLimit'), isFalse);
    expect(json.containsKey('historyLimit'), isFalse);

    final legacy = Settings.fromJson({
      'sessionLimit': 10,
      'favLimit': 20,
      'historyLimit': 30,
    });
    expect(legacy.toJson().containsKey('sessionLimit'), isFalse);
    expect(legacy.toJson().containsKey('favLimit'), isFalse);
    expect(legacy.toJson().containsKey('historyLimit'), isFalse);
  });
}
