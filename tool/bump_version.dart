// 版本号自动递增脚本：每次改动后运行一次，避免手改两处不同步。
//
// 规则：三段式版本号最后一段 +1（如 1.6.21 → 1.6.22），构建号 +1（65 → 66）。
// 同步更新：
//   - pubspec.yaml 的 `version: x.y.z+build`
//   - lib/models.dart 的 `const String kAppVersion = 'x.y.z';`
//
// 用法：dart run tool/bump_version.dart   （或 dart tool/bump_version.dart）
import 'dart:io';

void main() {
  final pubFile = File('pubspec.yaml');
  final modelFile = File('lib/models.dart');
  if (!pubFile.existsSync() || !modelFile.existsSync()) {
    stderr.writeln('请在项目根目录运行本脚本');
    exitCode = 1;
    return;
  }

  final pub = pubFile.readAsStringSync();
  final verRe = RegExp(
    r'^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$',
    multiLine: true,
  );
  final m = verRe.firstMatch(pub);
  if (m == null) {
    stderr.writeln('pubspec.yaml 中未找到 version: x.y.z+build 格式');
    exitCode = 1;
    return;
  }
  final major = int.parse(m.group(1)!);
  final minor = int.parse(m.group(2)!);
  final patch = int.parse(m.group(3)!) + 1;
  final build = int.parse(m.group(4)!) + 1;
  final patchText = patch.toString().padLeft(2, '0');
  final nextName = '$major.$minor.$patchText';
  final nextFull = '$nextName+$build';

  final newPub = pub.replaceFirst(verRe, 'version: $nextFull');
  pubFile.writeAsStringSync(newPub);

  final model = modelFile.readAsStringSync();
  final appVerRe = RegExp(r"const String kAppVersion = '[^']*';");
  if (!appVerRe.hasMatch(model)) {
    stderr.writeln('lib/models.dart 中未找到 kAppVersion 定义');
    exitCode = 1;
    return;
  }
  final newModel = model.replaceFirst(
    appVerRe,
    "const String kAppVersion = '$nextName';",
  );
  modelFile.writeAsStringSync(newModel);

  final prev = '${m.group(1)}.${m.group(2)}.${m.group(3)}+${m.group(4)}';
  stdout.writeln('版本号已更新：$prev → $nextFull');
}
