import 'dart:io';
import 'dart:typed_data';

import 'models.dart';
import 'native.dart';

Future<File> _dataFile() async {
  var dir = await Native.filesDir();
  if (dir.isEmpty) dir = Directory.systemTemp.path;
  // flutter test 运行时不同测试文件在并行 Isolate/进程中同时读写存储，
  // 按进程号隔离文件名，避免测试之间互相 clearData/覆盖造成偶发失败；
  // 同一进程内多个 AppState 共享同一文件，重启恢复类测试不受影响。
  final name = Platform.environment.containsKey('FLUTTER_TEST')
      ? 'shixue_data_$pid.json'
      : 'shixue_data.json';
  return File('$dir/$name');
}

File _tmpFile(File f) => File('${f.path}.tmp');

Future<String?> readData() async {
  final f = await _dataFile();
  if (await f.exists()) return await f.readAsString();
  // 上次写入在 rename 前中断：尝试读取完整的临时文件
  final tmp = _tmpFile(f);
  if (await tmp.exists()) return await tmp.readAsString();
  return null;
}

String? readDataSync() => null;

/// 原子写入：先写临时文件并 flush，再 rename 覆盖正式文件；
/// 任何失败都会抛出，交给状态层提示用户，而不是静默丢弃。
Future<void> writeData(String text) async {
  final f = await _dataFile();
  final tmp = _tmpFile(f);
  await tmp.writeAsString(text, flush: true);
  try {
    await tmp.rename(f.path);
  } catch (_) {
    // 某些文件系统不支持覆盖重命名：退回直接写并清理临时文件
    try {
      await f.writeAsString(text, flush: true);
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }
}

Future<void> clearData() async {
  final f = await _dataFile();
  for (final file in [f, _tmpFile(f)]) {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

Future<String?> pickImage(String source) => Native.pickImage(source);

Future<String?> exportFile(String name, String content) =>
    Native.exportFile(name, content);

Future<PickedDoc?> pickDocument() => Native.pickDocument();

Future<String?> importFile() => Native.importFile();

Future<bool> downloadImageBytes(String name, Uint8List bytes) async => false;
