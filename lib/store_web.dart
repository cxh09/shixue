// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'safe_log.dart';
import 'dart:html' as html;
import 'dart:typed_data';

import 'models.dart';

const _storageKey = 'shixue_data_v1';
const _keyStorageKey = 'shixue_key_v1';

Future<String?> readKeyStore() async {
  try {
    return html.window.localStorage[_keyStorageKey];
  } catch (_) {
    return null;
  }
}

Future<void> writeKeyStore(String key) async {
  try {
    html.window.localStorage[_keyStorageKey] = key;
  } catch (e) { logIgnored(e); }
}

Future<void> clearKeyStore() async {
  try {
    html.window.localStorage.remove(_keyStorageKey);
  } catch (e) { logIgnored(e); }
}

Future<String?> readData() async {
  try {
    return html.window.localStorage[_storageKey];
  } catch (_) {
    return null;
  }
}

String? readDataSync() {
  try {
    return html.window.localStorage[_storageKey];
  } catch (_) {
    return null;
  }
}

/// 写入 localStorage；超出浏览器配额等异常会抛出，由状态层提示用户
Future<void> writeData(String text) async {
  try {
    html.window.localStorage[_storageKey] = text;
  } catch (_) {
    throw StateError('本地存储写入失败（浏览器空间不足或已禁用存储，可清理旧记录后重试）');
  }
}

Future<void> clearData() async {
  try {
    html.window.localStorage.remove(_storageKey);
    html.window.localStorage.remove(_keyStorageKey);
  } catch (e) { logIgnored(e); }
}

Future<List<html.File>> _chooseFiles(
  String accept, {
  bool capture = false,
  bool multiple = false,
}) {
  final completer = Completer<List<html.File>>();
  final input = html.FileUploadInputElement()
    ..accept = accept
    ..multiple = multiple
    ..style.display = 'none';
  if (capture) input.setAttribute('capture', 'environment');

  var done = false;
  StreamSubscription<html.Event>? focusSub;
  Timer? focusTimer;
  Timer? maxTimer;

  void cleanup() {
    focusTimer?.cancel();
    maxTimer?.cancel();
    focusSub?.cancel();
    try {
      input.remove();
    } catch (e) { logIgnored(e); }
  }

  void finish(List<html.File> files) {
    if (done) return;
    done = true;
    cleanup();
    if (!completer.isCompleted) completer.complete(files);
  }

  input.onChange.listen((_) {
    final files = input.files;
    finish(files != null ? List<html.File>.from(files) : const []);
  });
  // 浏览器文件选择框的 cancel 事件（Chrome 113+ / Safari 16+）
  try {
    html.EventStreamProvider<html.Event>('cancel').forTarget(input).listen((_) => finish(const []));
  } catch (e) { logIgnored(e); }
  // 兜底：用户点「取消」后窗口重新获得焦点，但不会触发 change 事件；
  // 稍等片刻确认没有选中文件就结束 Future 并清理隐藏 input。
  focusSub = html.window.onFocus.listen((_) {
    focusTimer?.cancel();
    focusTimer = Timer(const Duration(milliseconds: 600), () {
      if (done) return;
      final files = input.files;
      if (files == null || files.isEmpty) finish(const []);
    });
  });
  maxTimer = Timer(const Duration(minutes: 5), () => finish(const []));

  html.document.body?.append(input);
  input.click();
  return completer.future;
}

Future<String?> pickImage(String source) async {
  try {
    final files = await _chooseFiles('image/*', capture: source == 'camera');
    if (files.isEmpty) return null;
    return await _readImageAsDataUrl(files.first);
  } catch (_) {
    return null;
  }
}

Future<List<String>> pickMultiImages() async {
  try {
    final files = await _chooseFiles('image/*', multiple: true);
    final out = <String>[];
    for (final f in files) {
      final d = await _readImageAsDataUrl(f);
      if (d != null) out.add(d);
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Future<String?> _readImageAsDataUrl(html.File file) async {
  final reader = html.FileReader();
  final completer = Completer<String>();
  reader.onLoadEnd.listen((_) {
    final r = reader.result;
    completer.complete(r is String ? r : '');
  });
  reader.onError.listen((_) {
    if (!completer.isCompleted) completer.complete('');
  });
  reader.readAsDataUrl(file);
  final data = await completer.future;
  if (data.isEmpty) return null;

  // 压缩到长边 1280 以内，控制本地存储与请求体体积
  try {
    final img = html.ImageElement();
    final loaded = Completer<void>();
    img.onLoad.first.then((_) {
      if (!loaded.isCompleted) loaded.complete();
    });
    img.onError.first.then((_) {
      if (!loaded.isCompleted) loaded.complete();
    });
    img.src = data;
    await loaded.future.timeout(const Duration(seconds: 8));
    final w = img.naturalWidth;
    final h = img.naturalHeight;
    if (w <= 0 || h <= 0) return data;
    final side = w > h ? w : h;
    if (side <= 1280) return data;
    final scale = 1280 / side;
    final canvas = html.CanvasElement(
      width: (w * scale).round(),
      height: (h * scale).round(),
    );
    canvas.context2D.drawImageScaled(img, 0, 0, canvas.width!, canvas.height!);
    return canvas.toDataUrl('image/jpeg', 0.82);
  } catch (_) {
    return data;
  }
}

/// 选择文档并读出原始字节；取消返回 null
Future<PickedDoc?> pickDocument() async {
  try {
    final files = await _chooseFiles(
      '.pdf,.doc,.docx,.ppt,.pptx,.txt,.md,.csv,.json,.xlsx,.xls,.epub,.mobi,application/pdf,image/*',
    );
    if (files.isEmpty) return null;
    final file = files.first;
    final reader = html.FileReader();
    final completer = Completer<Uint8List?>();
    reader.onLoadEnd.listen((_) {
      final r = reader.result;
      Uint8List? out;
      if (r is ByteBuffer) {
        out = Uint8List.view(r);
      } else if (r is Uint8List) {
        out = r;
      }
      if (!completer.isCompleted) completer.complete(out);
    });
    reader.onError.listen((_) {
      if (!completer.isCompleted) completer.complete(null);
    });
    reader.readAsArrayBuffer(file);
    final bytes = await completer.future;
    if (bytes == null || bytes.isEmpty) return null;
    final name = file.name.trim();
    return PickedDoc(name.isEmpty ? 'document' : name, bytes);
  } catch (_) {
    return null;
  }
}

Future<String?> exportFile(String name, Uint8List bytes) async {
  try {
    final blob = html.Blob([bytes], 'application/zip');
    final url = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.AnchorElement(href: url)
      ..download = name
      ..style.display = 'none';
    html.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    Timer(const Duration(seconds: 1), () => html.Url.revokeObjectUrl(url));
    return '浏览器下载/$name';
  } catch (_) {
    return null;
  }
}

Future<Uint8List?> importFile() async {
  try {
    final files = await _chooseFiles('.zip,.json,application/zip,application/json');
    if (files.isEmpty) return null;
    final file = files.first;
    final reader = html.FileReader();
    final completer = Completer<Uint8List?>();
    reader.onLoadEnd.listen((_) {
      final r = reader.result;
      if (r is ByteBuffer) {
        completer.complete(r.asUint8List());
      } else {
        completer.complete(null);
      }
    });
    reader.onError.listen((_) {
      if (!completer.isCompleted) completer.complete(null);
    });
    reader.readAsArrayBuffer(file);
    return await completer.future;
  } catch (_) {
    return null;
  }
}

Future<bool> downloadImageBytes(String name, Uint8List bytes) async {
  try {
    final blob = html.Blob([bytes], 'image/png');
    final url = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.AnchorElement(href: url)
      ..download = name
      ..style.display = 'none';
    html.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    Timer(const Duration(seconds: 1), () => html.Url.revokeObjectUrl(url));
    return true;
  } catch (_) {
    return false;
  }
}

const _autoBackupKey = 'shixue_auto_backups';

Future<String?> writeAutoBackup(String name, String content) async {
  try {
    final list = (await listAutoBackups());
    final id = 'b${DateTime.now().millisecondsSinceEpoch}_$name';
    try {
      html.window.localStorage['$_autoBackupKey:$id'] = content;
      list.insert(0, id);
      // 只保留最近 3 份
      while (list.length > 3) {
        final old = list.removeLast();
        html.window.localStorage.remove('$_autoBackupKey:$old');
      }
      html.window.localStorage[_autoBackupKey] = list.join('\n');
      return id;
    } catch (_) {
      return null;
    }
  } catch (_) {
    return null;
  }
}

Future<List<String>> listAutoBackups() async {
  try {
    final raw = html.window.localStorage[_autoBackupKey] ?? '';
    return raw.split('\n').where((e) => e.trim().isNotEmpty).toList();
  } catch (_) {
    return const [];
  }
}

Future<String?> readAutoBackup(String path) async {
  try {
    return html.window.localStorage['$_autoBackupKey:$path'];
  } catch (_) {
    return null;
  }
}

Future<void> deleteAutoBackup(String path) async {
  try {
    html.window.localStorage.remove('$_autoBackupKey:$path');
    final list = await listAutoBackups();
    list.remove(path);
    html.window.localStorage[_autoBackupKey] = list.join('\n');
  } catch (_) {}
}

Future<String?> pickQrImage() async => null;
