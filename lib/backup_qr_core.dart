/// 备份二维码传输的纯函数（不依赖 Flutter / dart:io，便于单测与 Web 复用）。
///
/// 传输方式：导出端在本机起临时 HTTPS 服务器（仅同一 Wi-Fi 可访问），
/// 每次现场生成自签证书，把该证书 SHA-256 指纹放进二维码 `#fp=` 片段；
/// 导入端扫码后只接受这一张证书并拉取备份 JSON。
const String kBackupQrPathPrefix = '/shixue-backup/';
const String kBackupFpPrefix = 'fp=';

/// 生成二维码地址：[token] 防同网段误取，[fingerprint] 为本次临时证书指纹。
String buildBackupQrUrl(
  String ip,
  int port,
  String token, {
  String fingerprint = '',
}) =>
    'https://$ip:$port$kBackupQrPathPrefix$token'
    '${fingerprint.isEmpty ? '' : '#$kBackupFpPrefix$fingerprint'}';

/// 从二维码地址 `#fp=<64 位 hex>` 提取本次证书指纹（无则返回 null）。
String? backupFingerprintFromUrl(String raw) {
  final frag = Uri.tryParse(raw.trim())?.fragment ?? '';
  if (!frag.startsWith(kBackupFpPrefix)) return null;
  final fp = frag.substring(kBackupFpPrefix.length).toLowerCase();
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(fp) ? fp : null;
}

/// 判断是否为拾学备份传输地址：只允许 https + /shixue-backup/<token> + 证书指纹片段。
bool isBackupQrContent(String raw) {
  final u = Uri.tryParse(raw.trim());
  if (u == null || u.scheme != 'https' || u.host.isEmpty) return false;
  if (!u.path.startsWith(kBackupQrPathPrefix) ||
      u.path.length <= kBackupQrPathPrefix.length) {
    return false;
  }
  return backupFingerprintFromUrl(raw) != null;
}

/// 归一化扫描到的备份二维码内容；不是备份码时返回 null。
String? normalizeBackupQrContent(String raw) {
  final t = raw.trim();
  return isBackupQrContent(t) ? t : null;
}

/// 备份文件名（导出文件用；二维码传输不带文件名，共用同一前缀）
String backupFileName(DateTime d) {
  String p(int n) => n.toString().padLeft(2, '0');
  return '拾学AI-备份-${d.year}${p(d.month)}${p(d.day)}.zip';
}
