import 'dart:convert';
import 'safe_log.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:flutter/services.dart' show PlatformException;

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

Future<String?> exportFile(String name, String content) =>
    Native.exportFile(name, content);

Future<PickedDoc?> pickDocument() => Native.pickDocument();

Future<String?> importFile() => Native.importFile();

Future<bool> downloadImageBytes(String name, Uint8List bytes) async => false;
