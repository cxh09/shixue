import 'package:flutter/widgets.dart';

import 'state.dart';

Future<void> showBackupQrExportDialog(BuildContext context, AppState app) async {
  app.tip('当前环境不支持二维码传输，请使用文件导出', 'warning');
}

Future<void> showBackupQrImportDialog(BuildContext context, AppState app) async {
  app.tip('当前环境不支持扫码导入，请使用文件导入', 'warning');
}
