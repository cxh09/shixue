import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as fs;
import 'package:image_picker/image_picker.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'models.dart';
import 'native.dart';
import 'safe_log.dart';

/// 测试进程内本次 isolate 的随机后缀：避免上次运行遗留的同 pid 文件被读到，
/// 也避免同一进程内并行测试文件共用一份存储。
final String _testRunTag = Platform.environment.containsKey('FLUTTER_TEST')
    ? List<int>.generate(4, (_) => Random.secure().nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
    : '';

Future<File> _dataFile() async {
  var dir = await Native.filesDir();
  if (dir.isEmpty) dir = Directory.systemTemp.path;
  // flutter test 运行时不同测试文件在并行 Isolate/进程中同时读写存储，
  // 用「进程号 + isolate 随机后缀」隔离文件名，避免测试之间互相 clearData/覆盖；
  // 同一 isolate 内多个 AppState 共享同一文件，重启恢复类测试不受影响。
  final name = Platform.environment.containsKey('FLUTTER_TEST')
      ? 'shixue_data_${pid}_$_testRunTag.json'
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
      } catch (e) { logIgnored(e); }
    }
  }
}

Future<void> clearData() async {
  final f = await _dataFile();
  for (final file in [f, _tmpFile(f)]) {
    try {
      if (await file.exists()) await file.delete();
    } catch (e) { logIgnored(e); }
  }
  // Key 存档随主数据一并清除（清空数据即全部重置）
  await clearKeyStore();
}

/// API Key 独立存档文件：与主数据同名加 .key 后缀，
/// 自动继承测试进程的 pid + 随机后缀隔离。
Future<File> _keyFile() async => File('${(await _dataFile()).path}.key');

Future<String?> readKeyStore() async {
  final f = await _keyFile();
  if (await f.exists()) return await f.readAsString();
  return null;
}

Future<void> writeKeyStore(String key) async {
  final f = await _keyFile();
  await f.writeAsString(key, flush: true);
}

Future<void> clearKeyStore() async {
  final f = await _keyFile();
  try {
    if (await f.exists()) await f.delete();
  } catch (e) { logIgnored(e); }
}

int _docPreviewSeq = 0;

/// 将对话文档落盘到应用私有目录，保存消息后仍可随时点开预览。
/// 文件名只保留安全字符，并带时间戳与序号避免同名覆盖。
Future<String?> saveDocPreview(String name, Uint8List bytes) async {
  if (bytes.isEmpty) return null;
  try {
    var dir = await Native.filesDir();
    if (dir.isEmpty) dir = Directory.systemTemp.path;
    final folder = Directory('$dir/doc_previews');
    if (!await folder.exists()) await folder.create(recursive: true);
    final safe = name
        .trim()
        .replaceAll(RegExp(r'[^0-9a-zA-Z._\-\u4e00-\u9fff]'), '_');
    final base = safe.isEmpty ? 'document' : safe;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final file = File('${folder.path}/${stamp}_${++_docPreviewSeq}_$base');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  } catch (e) {
    logIgnored(e);
    return null;
  }
}

Future<bool> docPreviewExists(String path) async {
  if (path.isEmpty) return false;
  try {
    return await File(path).exists();
  } catch (_) {
    return false;
  }
}

/// 拍照 / 相册选图：交给 image_picker 处理各 ROM 兼容（Android 13+ 系统照片
/// 选择器、ACTION_IMAGE_CAPTURE、EXIF 方向纠正与缩放压缩），
/// 替代自研 FileProvider 拍照链路（部分机型报「读取图片失败」）。
/// 输出与旧链路一致：压缩到最长边 1280 的 JPEG data URL。
/// 用户取消返回 null；真正的失败（如无相机/未授权）抛异常由上层 toast 提示。
Future<String?> pickImage(String source) async {
  final isCamera = source == 'camera';
  if (isCamera) {
    // 应用声明了 CAMERA 权限（扫码用），拍照前必须确保已授予，
    // 否则系统相机直接拒绝启动
    final granted = await Native.ensureCameraPermission();
    if (!granted) {
      throw PlatformException(code: 'camera', message: '未获得相机权限');
    }
  }
  final src = isCamera ? ImageSource.camera : ImageSource.gallery;
  try {
    final f = await ImagePicker().pickImage(
      source: src,
      maxWidth: 1280,
      imageQuality: 82,
    );
    if (f == null) return null;
    return await _encodeImageFile(f);
  } on PlatformException catch (e) {
    // 连续快速点击时插件可能报 already_active：视为取消，不提示
    if (e.code == 'already_active') return null;
    rethrow;
  }
}

/// 相册选图并识别其中的二维码（备份扫码导入用）：
/// 不能复用 pickImage——它会把图片压到 1280 宽并重新编码，屏幕上拍/截的小二维码
/// 经压缩后常常识别失败；这里读原图字节直接交给原生识别。
Future<String?> pickQrImage() async {
  try {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (f == null) return null;
    final bytes = await f.readAsBytes();
    if (bytes.isEmpty) return null;
    return await Native.decodeQrFromImage(bytes);
  } on PlatformException catch (e) {
    if (e.code == 'already_active') return null;
    rethrow;
  }
}

Future<String?> _encodeImageFile(XFile f) async {
  final bytes = await f.readAsBytes();
  if (bytes.isEmpty) return null;
  final mime = (f.mimeType?.isNotEmpty == true)
      ? f.mimeType!
      : (f.path.toLowerCase().endsWith('.png')
          ? 'image/png'
          : 'image/jpeg');
  return 'data:$mime;base64,${base64Encode(bytes)}';
}

/// 相册一次多选图片（与 pickImage 相同的压缩参数），取消返回空列表。
Future<List<String>> pickMultiImages() async {
  try {
    final files = await ImagePicker()
        .pickMultiImage(maxWidth: 1280, imageQuality: 82);
    final out = <String>[];
    for (final f in files) {
      final d = await _encodeImageFile(f);
      if (d != null) out.add(d);
    }
    return out;
  } on PlatformException catch (e) {
    if (e.code == 'already_active') return const [];
    rethrow;
  }
}

/// 桌面端（Windows / macOS / Linux）没有 Android 原生通道，
/// 文件选择与导入导出改走官方 file_selector 插件（各平台原生文件对话框）。
bool get _isDesktop =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

Future<String?> exportFile(String name, String content) async {
  if (!_isDesktop || Platform.isWindows) {
    return Native.exportFile(name, content);
  }
  final loc = await fs.getSaveLocation(
    suggestedName: name,
    acceptedTypeGroups: const [
      fs.XTypeGroup(label: 'JSON 文件', extensions: ['json']),
    ],
  );
  if (loc == null) return null;
  var path = loc.path;
  if (!path.toLowerCase().endsWith('.json')) path = '$path.json';
  await File(path).writeAsString(content, flush: true);
  return path;
}

Future<PickedDoc?> pickDocument() async {
  if (!_isDesktop || Platform.isWindows) return Native.pickDocument();
  final f = await fs.openFile();
  if (f == null) return null;
  final bytes = await f.readAsBytes();
  if (bytes.isEmpty) return null;
  final name = f.name.trim().isEmpty ? 'document' : f.name.trim();
  return PickedDoc(name, bytes);
}

Future<String?> importFile() async {
  if (!_isDesktop || Platform.isWindows) return Native.importFile();
  final f = await fs.openFile(
    acceptedTypeGroups: const [
      fs.XTypeGroup(label: 'JSON 备份文件', extensions: ['json']),
    ],
  );
  if (f == null) return null;
  return await f.readAsString();
}

Future<bool> downloadImageBytes(String name, Uint8List bytes) async => false;

/// 自动备份目录（应用私有 filesDir/autobackups；测试下按 isolate 隔离，避免串用其它用例的备份）
Future<Directory> _autoBackupDir() async {
  var dir = await Native.filesDir();
  if (dir.isEmpty) dir = Directory.systemTemp.path;
  final sub = _testRunTag.isEmpty ? 'autobackups' : 'autobackups_$_testRunTag';
  final d = Directory('$dir/$sub');
  if (!await d.exists()) await d.create(recursive: true);
  return d;
}

/// 自动备份按「最新优先」排序：文件名自带秒级时间戳（冲突时追加微秒后缀），
/// 优先按文件名降序，避免 Windows 修改时间精度较粗时同秒备份顺序不稳定。
void _sortBackupsNewestFirst(List<FileSystemEntity> all) {
  all.sort((a, b) {
    final cmp = b.path
        .split(Platform.pathSeparator)
        .last
        .compareTo(a.path.split(Platform.pathSeparator).last);
    return cmp != 0
        ? cmp
        : b.statSync().modified.compareTo(a.statSync().modified);
  });
}

Future<String?> writeAutoBackup(String name, String content) async {
  try {
    final d = await _autoBackupDir();
    final safe = name.replaceAll(RegExp(r'[^0-9a-zA-Z._\-\u4e00-\u9fff]'), '_');
    var f = File('${d.path}/$safe');
    // 同目录同名备份不覆盖：追加微秒后缀，保留历史
    if (await f.exists()) {
      final dot = safe.lastIndexOf('.');
      final stem = dot > 0 ? safe.substring(0, dot) : safe;
      final ext = dot > 0 ? safe.substring(dot) : '';
      f = File('${d.path}/${stem}_${DateTime.now().microsecondsSinceEpoch}$ext');
    }
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    try {
      await tmp.rename(f.path);
    } catch (_) {
      await f.writeAsString(content, flush: true);
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (e) { logIgnored(e); }
    }
    // 只保留最近 8 份自动备份，避免长期占用空间
    try {
      final all = await d.list().where((e) => e is File && e.path.endsWith('.json')).toList();
      _sortBackupsNewestFirst(all);
      for (final e in all.skip(8)) {
        try { await e.delete(); } catch (_) {}
      }
    } catch (_) {}
    return f.path;
  } catch (e) {
    logIgnored(e);
    return null;
  }
}

Future<List<String>> listAutoBackups() async {
  try {
    final d = await _autoBackupDir();
    final all = await d.list().where((e) => e is File && e.path.endsWith('.json')).toList();
    _sortBackupsNewestFirst(all);
    return [for (final e in all) e.path];
  } catch (_) {
    return const [];
  }
}

Future<String?> readAutoBackup(String path) async {
  try {
    final f = File(path);
    if (!await f.exists()) return null;
    return await f.readAsString();
  } catch (_) {
    return null;
  }
}

Future<void> deleteAutoBackup(String path) async {
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (e) { logIgnored(e); }
}
