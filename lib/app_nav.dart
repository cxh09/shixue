import 'package:flutter/widgets.dart';

/// 根 Navigator 的全局 Key：供无 BuildContext 的业务逻辑（如桌面端手机扫码同步）
/// 弹出二维码弹层使用。
final GlobalKey<NavigatorState> rootNavKey = GlobalKey<NavigatorState>();
