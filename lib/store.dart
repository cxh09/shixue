import 'dart:async';
import 'dart:typed_data';

import 'models.dart';

import 'store_stub.dart'
    if (dart.library.io) 'store_io.dart'
    if (dart.library.html) 'store_web.dart'
    as impl;

/// 跨平台存储与文件能力门面：
/// - Android（dart:io）：走原生通道写入应用私有目录 / SAF / 相机相册
/// - Web（dart:html）：localStorage + 浏览器文件选择与下载
class AppStore {
  static Future<String?> readData() => impl.readData();

  /// 同步读取（仅 Web 支持：启动时先读出主题，避免浅色用户首帧闪深色）
  static String? readDataSync() => impl.readDataSync();

  /// 写入失败会抛出异常（由状态层提示用户，不再静默丢数据）
  static Future<void> writeData(String text) => impl.writeData(text);

  static Future<void> clearData() => impl.clearData();

  /// 仅测试注入：替代真实的相机 / 相册选择
  static Future<String?> Function(String source)? debugPickImage;

  /// 仅测试注入：替代真实的多图相册选择
  static Future<List<String>> Function()? debugPickMultiImages;

  /// 仅测试注入：替代真实的文档选择（返回文件名与原始字节）
  static Future<PickedDoc?> Function()? debugPickDocument;

  /// 选择本地文档（PDF / Word / PPT / 文本 / 表格 / 电子书等）；取消时返回 null
  static Future<PickedDoc?> pickDocument() =>
      debugPickDocument != null ? debugPickDocument!() : impl.pickDocument();

  /// 测试注入：替代相册二维码识别
  static Future<String?> Function()? debugPickQrImage;

  /// 从相册选图识别二维码：返回二维码原文；未识别或取消返回 null
  static Future<String?> pickQrImage() => debugPickQrImage != null
      ? debugPickQrImage!()
      : impl.pickQrImage();

  /// source: 'camera' | 'gallery'；返回 JPEG data URL，取消时返回 null
  static Future<String?> pickImage(String source) =>
      debugPickImage != null ? debugPickImage!(source) : impl.pickImage(source);

  /// 相册一次多选图片（返回 JPEG data URL 列表）；取消返回空列表
  static Future<List<String>> pickMultiImages() => debugPickMultiImages != null
      ? debugPickMultiImages!()
      : impl.pickMultiImages();

  /// 把选中的文档字节缓存到应用私有目录，供对话气泡应用内预览使用。
  /// 返回本地绝对路径；不支持时返回 null。
  static Future<String?> saveDocPreview(String name, Uint8List bytes) =>
      impl.saveDocPreview(name, bytes);

  /// 本地预览文件是否仍存在（缓存被系统清理后Preview入口会给出提示）
  static Future<bool> docPreviewExists(String path) =>
      impl.docPreviewExists(path);

  /// 仅测试注入：非空时替代平台实现，便于在单测里验证备份内容与导入流程
  static Future<String?> Function(String name, Uint8List bytes)?
  debugExportFile;
  static Future<Uint8List?> Function()? debugImportFile;

  /// 导出二进制文件（备份 zip）；返回保存位置描述，取消时返回 null
  static Future<String?> exportFile(String name, Uint8List bytes) =>
      debugExportFile != null
      ? debugExportFile!(name, bytes)
      : impl.exportFile(name, bytes);

  /// 测试注入：替代浏览器端图片下载，便于验证生成图片后的保存流程
  static Future<bool> Function(String name, Uint8List bytes)? debugDownloadImage;

  /// 将 PNG 图片交给平台下载/保存（主要用于 Web 端浏览器下载；原生端返回 false）
  static Future<bool> downloadImageBytes(String name, Uint8List bytes) =>
      debugDownloadImage != null
      ? debugDownloadImage!(name, bytes)
      : impl.downloadImageBytes(name, bytes);

  /// 选择备份文件（zip / 旧版 json）并读取原始字节；取消时返回 null
  static Future<Uint8List?> importFile() =>
      debugImportFile != null ? debugImportFile!() : impl.importFile();

  /// 把自动备份写进应用私有目录（不弹系统界面）；返回文件路径
  static Future<String?> writeAutoBackup(String name, String content) =>
      impl.writeAutoBackup(name, content);

  /// 列出应用私有目录里最近自动备份的路径（按时间新→旧）
  static Future<List<String>> listAutoBackups() => impl.listAutoBackups();

  /// 读取指定自动备份文件内容
  static Future<String?> readAutoBackup(String path) =>
      impl.readAutoBackup(path);

  /// 删除指定自动备份文件
  static Future<void> deleteAutoBackup(String path) =>
      impl.deleteAutoBackup(path);

  /// API Key 独立存档：与主数据分开落盘。主数据损坏走自动备份恢复时
  /// （备份文件不含 Key），由状态层从这里回填，避免用户重新填写。
  static Future<String?> readKeyStore() => impl.readKeyStore();

  static Future<void> writeKeyStore(String key) => impl.writeKeyStore(key);

  static Future<void> clearKeyStore() => impl.clearKeyStore();
}
