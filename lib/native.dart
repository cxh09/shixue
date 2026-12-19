import 'package:flutter/services.dart';

/* 原生能力桥：选图、分享、文件导入导出、设备信息（语音识别见 speech.dart） */
class Native {
  static const MethodChannel _ch = MethodChannel('shixue/native');

  static Future<String> filesDir() async {
    try {
      final d = await _ch.invokeMethod<String>('filesDir');
      if (d != null && d.isNotEmpty) return d;
    } catch (_) {}
    return '';
  }

  /// source: 'camera' | 'gallery'
  /// 返回压缩后的 JPEG data URL（data:image/jpeg;base64,...），取消时返回 null
  static Future<String?> pickImage(String source) async {
    try {
      return await _ch.invokeMethod<String>('pickImage', {'source': source});
    } on PlatformException catch (e) {
      throw Exception(e.message ?? '选择图片失败');
    }
  }

  static Future<bool> share(String text) async {
    try {
      final ok = await _ch.invokeMethod<bool>('share', {'text': text});
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 通过系统文件选择器导出文本文件；返回保存位置描述，取消时返回 null
  static Future<String?> exportFile(String name, String content) async {
    try {
      return await _ch.invokeMethod<String>('exportFile', {'name': name, 'content': content});
    } catch (_) {
      return null;
    }
  }

  static Future<String?> importFile() async {
    try {
      return await _ch.invokeMethod<String>('importFile');
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>> deviceInfo() async {
    try {
      final m = await _ch.invokeMethod('deviceInfo');
      if (m is Map) return Map<String, dynamic>.from(m);
    } catch (_) {}
    return <String, dynamic>{};
  }
}
