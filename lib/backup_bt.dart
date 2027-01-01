import 'package:flutter/widgets.dart';

import 'backup_bt_io.dart' if (dart.library.html) 'backup_bt_stub.dart'
    as impl;
import 'state.dart';

/// 蓝牙分享备份弹层（Android：已配对设备间使用经典蓝牙 RFCOMM 互传完整备份）
Future<void> showBackupBluetoothDialog(BuildContext context, AppState app) =>
    impl.showBackupBluetoothDialog(context, app);
