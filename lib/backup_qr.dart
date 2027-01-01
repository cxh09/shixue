import 'package:flutter/widgets.dart';

import 'backup_qr_io.dart'
    if (dart.library.html) 'backup_qr_stub.dart'
    as impl;
import 'state.dart';

/// 二维码导出备份弹层（io 端：本机起临时 HTTP 服务 + 展示二维码）
Future<void> showBackupQrExportDialog(BuildContext context, AppState app) =>
    impl.showBackupQrExportDialog(context, app);

/// 二维码导入备份弹层（io 端：相机 / 相册识别二维码并拉取备份）
Future<void> showBackupQrImportDialog(BuildContext context, AppState app) =>
    impl.showBackupQrImportDialog(context, app);
