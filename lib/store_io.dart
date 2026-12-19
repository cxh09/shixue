import 'dart:io';

import 'native.dart';

Future<File> _dataFile() async {
  var dir = await Native.filesDir();
  if (dir.isEmpty) dir = Directory.systemTemp.path;
  return File('$dir/shixue_data.json');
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

Future<String?> importFile() => Native.importFile();
