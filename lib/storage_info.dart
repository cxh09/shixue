/// 储存空间页使用的纯数据模型与格式化工具（不依赖 Flutter，便于单测）。
class StoragePart {
  /// 清除定位 id：history | ask | favs | mistakes | memory | profile | settings | other
  final String id;
  final String title;
  final String desc;
  final int bytes;

  const StoragePart({
    required this.id,
    required this.title,
    required this.desc,
    required this.bytes,
  });
}

/// 字节数格式化为易读文本：B / KB / MB / GB
String formatStorageBytes(int bytes) {
  if (bytes < 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(2)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}
