import 'package:flutter/services.dart';

import 'safe_log.dart';
import 'models.dart';

/* 原生能力桥：选图、分享、文件导入导出、设备信息（语音识别见 speech.dart） */
class Native {
  static const MethodChannel _ch = MethodChannel('shixue/native');

  static Future<String> filesDir() async {
    try {
      final d = await _ch.invokeMethod<String>('filesDir');
      if (d != null && d.isNotEmpty) return d;
    } catch (e) { logIgnored(e); }
    return '';
  }

  /// 确保相机运行时权限已授予（拍照前置条件，见 MainActivity.ensureCameraPermission）。
  /// 用户拒绝或通道不可用时返回 false。
  static Future<bool> ensureCameraPermission() async {
    try {
      final ok = await _ch.invokeMethod<bool>('ensureCameraPermission');
      return ok == true;
    } catch (_) {
      return false;
    }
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

  /// 同步 Windows 标题栏深浅色到应用内主题（其他平台静默忽略）
  static Future<void> setWindowTheme(bool dark) async {
    try {
      await _ch.invokeMethod<bool>('setWindowTheme', {'dark': dark});
    } catch (e) { logIgnored(e); }
  }

  /// 通过系统文件选择器导出二进制文件（备份 zip）；返回保存位置描述，取消时返回 null
  static Future<String?> exportFile(String name, Uint8List bytes) async {
    try {
      return await _ch.invokeMethod<String>('exportFile', {
        'name': name,
        'bytes': bytes,
      });
    } catch (_) {
      return null;
    }
  }

  /// 通过系统文件选择器选择备份文件（zip / json）；返回原始字节，取消时返回 null
  static Future<Uint8List?> importFile() async {
    try {
      return await _ch.invokeMethod<Uint8List>('importFile');
    } catch (_) {
      return null;
    }
  }

  /// AI 请求进行期间开启 Android 前台保活服务，结束后关闭。
  /// [title] 为对话标题，[phase] 为 'text'（生成中）或 'card'（生成卡片中），
  /// 显示在保活通知里；桌面/测试环境无原生实现时静默忽略。
  static Future<void> setGenerating(
    bool active, {
    String title = '',
    String phase = 'text',
  }) async {
    try {
      await _ch.invokeMethod<bool>('setGenerating', {
        'active': active,
        'title': title,
        'phase': phase,
      });
    } catch (e) { logIgnored(e); }
  }

  /// 生成完毕后发一条结果通知：标题为对话标题，内容为回答摘要。
  /// Android 13+ 未授予通知权限或无原生实现时静默忽略。
  static Future<void> notifyResult(String title, String text) async {
    try {
      await _ch.invokeMethod<bool>('notifyResult', {
        'title': title,
        'text': text,
      });
    } catch (e) { logIgnored(e); }
  }

  static Future<Map<String, dynamic>> deviceInfo() async {
    try {
      final m = await _ch.invokeMethod('deviceInfo');
      if (m is Map) return Map<String, dynamic>.from(m);
    } catch (e) { logIgnored(e); }
    return <String, dynamic>{};
  }

  /// 手机同步弹层期间保持屏幕常亮（避免电脑端等待扫码时息屏）；
  /// 无原生实现（桌面 / Web / 测试）时静默忽略。
  static Future<void> keepScreenOn(bool keep) async {
    try {
      await _ch.invokeMethod<bool>('keepScreen', {'keep': keep});
    } catch (e) { logIgnored(e); }
  }

  /* ---------------- 备份蓝牙互传（Android 原生实现） ---------------- */

  /// 申请蓝牙权限（Android 12+ 的 BLUETOOTH_CONNECT）；低版本或无原生实现返回 false。
  static Future<bool> btEnsurePermission() async {
    try {
      final ok = await _ch.invokeMethod<bool>('btEnsurePermission');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 查询蓝牙状态与已配对设备：{supported, permission, enabled, name, devices:[{name,address}]}
  static Future<Map<String, dynamic>> btInfo() async {
    try {
      final m = await _ch.invokeMethod('btInfo');
      if (m is Map) return Map<String, dynamic>.from(m);
    } catch (_) {}
    return {
      'supported': false,
      'permission': false,
      'enabled': false,
      'name': '',
      'devices': <Map<String, dynamic>>[],
    };
  }

  static Future<bool> btOpenSettings() async {
    try {
      final ok = await _ch.invokeMethod<bool>('btOpenSettings');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 开始发送备份，立即返回；进度通过 [btPoll] 获取
  static Future<void> btSend(String address, String content) async {
    await _ch.invokeMethod('btSend', {
      'address': address,
      'content': content,
    });
  }

  /// 开始监听接收备份，立即返回；进度通过 [btPoll] 获取
  static Future<void> btReceiveStart() async {
    await _ch.invokeMethod('btReceiveStart');
  }

  /// 轮询传输状态：{phase, sent, total, message, peer, hasReceived}
  static Future<Map<String, dynamic>> btPoll() async {
    try {
      final m = await _ch.invokeMethod('btPoll');
      if (m is Map) return Map<String, dynamic>.from(m);
    } catch (_) {}
    return {
      'phase': 'idle',
      'sent': 0,
      'total': 0,
      'message': '',
      'peer': '',
      'hasReceived': false,
    };
  }

  /// 取走接收完成的备份文本（取一次后清空）
  static Future<String?> btTakeReceived() async {
    try {
      return await _ch.invokeMethod<String>('btTakeReceived');
    } catch (_) {
      return null;
    }
  }

  static Future<void> btCancel() async {
    try {
      await _ch.invokeMethod('btCancel');
    } catch (_) {}
  }

  /// 系统文件选择器返回时若 Activity 被重建，原生侧保存了待恢复的 URI。
  /// 返回 'export:uri' / 'import:uri' / 'doc:uri'，没有则返回 null。
  static Future<String?> restoreFilePicker() async {
    try {
      return await _ch.invokeMethod<String>('restoreFilePicker');
    } catch (_) {
      return null;
    }
  }

  /// 用系统扫码能力从本地图片中识别二维码/条码，返回第一个结果原文；
  /// 未识别到或平台无原生实现时返回 null。
  static Future<String?> decodeQrFromImage(List<int> bytes) async {
    try {
      final r = await _ch.invokeMethod<String>('decodeQrFromImage', {
        'bytes': bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      });
      if (r != null && r.isNotEmpty) return r;
    } catch (e) { logIgnored(e); }
    return null;
  }
}
