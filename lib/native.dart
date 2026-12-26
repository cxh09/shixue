import 'package:flutter/services.dart';

import 'models.dart';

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

  /// 选择本地文档并读取字节（Android：系统文件选择器；取消返回 null）
  static Future<PickedDoc?> pickDocument() async {
    try {
      final m = await _ch.invokeMethod('pickDocument');
      if (m is Map) {
        final name = (m['name'] ?? '').toString().trim();
        final b = m['bytes'];
        Uint8List? bytes;
        if (b is Uint8List) {
          bytes = b;
        } else if (b is List<int>) {
          bytes = Uint8List.fromList(b);
        }
        if (bytes != null && bytes.isNotEmpty) {
          return PickedDoc(name.isEmpty ? 'document' : name, bytes);
        }
      }
      return null;
    } on PlatformException catch (e) {
      throw Exception(e.message ?? '选择文档失败');
    }
  }

  /// 系统分享 PNG 图片（Android 端通过 FileProvider 发送）
  static Future<bool> shareImage(
    Uint8List bytes, {
    String name = 'share.png',
    String text = '',
  }) async {
    try {
      final ok = await _ch.invokeMethod<bool>('shareImage', {
        'bytes': bytes,
        'name': name,
        'text': text,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// Android 端离屏 WebView 渲染 HTML 卡片并输出 PNG 字节；失败或超时时返回 null
  static Future<Uint8List?> renderHtmlImage(
    String html, {
    int widthCss = 358,
  }) async {
    try {
      return await _ch.invokeMethod<Uint8List>('renderHtmlImage', {
        'html': html,
        'widthCss': widthCss,
      });
    } catch (_) {
      return null;
    }
  }

  /// 保存 PNG 图片到系统相册
  static Future<bool> saveImage(
    Uint8List bytes, {
    String name = 'share.png',
  }) async {
    try {
      final ok = await _ch.invokeMethod<bool>('saveImage', {
        'bytes': bytes,
        'name': name,
      });
      return ok == true;
    } catch (_) {
      return false;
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
      return await _ch.invokeMethod<String>('exportFile', {
        'name': name,
        'content': content,
      });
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
