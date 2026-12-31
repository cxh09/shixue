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

  test('保留上限档位：Settings 序列化往返稳定，非法值回落到合法档位', () {
    final s = Settings();
    expect(s.historyLimit, 20);
    expect(s.sessionLimit, 30);
    expect(s.favLimit, 50);

    s.historyLimit = 100;
    s.sessionLimit = 50;
    s.favLimit = 20;
    final back = Settings.fromJson(s.toJson());
    expect(back.historyLimit, 100);
    expect(back.sessionLimit, 50);
    expect(back.favLimit, 20);

    // 非法 / 缺省值钳到最近档位或默认值
    expect(
      Settings.fromJson({'historyLimit': 33}).historyLimit,
      anyOf(20, 50),
    );
    expect(
      Settings.fromJson({'historyLimit': 9999}).historyLimit,
      100,
    );
    expect(Settings.fromJson({'sessionLimit': -1}).sessionLimit, 10);
    expect(Settings.fromJson({'favLimit': 'oops'}).favLimit, 50);
  });
}
