import 'package:flutter/widgets.dart';

import 'state.dart';

Future<void> showBackupBluetoothDialog(BuildContext context, AppState app) async {
  app.tip('当前环境不支持蓝牙互传，请使用二维码或文件备份', 'warning');
}
