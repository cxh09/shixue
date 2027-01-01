import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'theme.dart';

/// 宽屏布局断点（单位：逻辑像素）
const double kWideMinWidth = 840;

/// 各类页面的阅读/内容宽度上限
const double kChatMaxWidth = 900;
const double kPageMaxWidth = 1080;
const double kSheetMaxWidth = 720;
const double kFormMaxWidth = 560;

/// 布局只由当前窗口方向决定，不再检测设备类型：
/// 横屏 = 平板端 UI，竖屏 = 手机端 UI。
class AppLayout {
  final Size size;
  const AppLayout(this.size);

  static AppLayout of(BuildContext context) =>
      AppLayout(MediaQuery.sizeOf(context));

  /// 当前为横屏（宽 > 高）
  bool get isLandscape => size.width > size.height;

  /// 横屏即启用平板端 UI（左侧导航栏、双栏等增强布局）。
  /// 不再要求宽度 >= 840：词典笔等小屏设备横屏后宽度常低于 840，
  /// 若沿用旧阈值会停留在横屏手机端底栏界面。
  bool get isWide => isLandscape;
}

/// 系统状态栏高度（逻辑像素）：主 Tab 内容不再被 SafeArea 裁在状态栏下方，
/// 而是铺满全屏（可滚动到状态栏背后），各页凭此把首屏内容让到顶栏下方。
double statusBarInset(BuildContext context) =>
    MediaQuery.paddingOf(context).top;

/// 恢复应用的默认方向策略：
/// 开启「强制竖屏」时锁定竖屏，开启「强制横屏」时锁定横屏（词典笔默认），
/// 否则解除锁定跟随传感器自由旋转。
/// 小程序（云游二高）临时锁横屏/全屏退出后必须调用本函数恢复。
Future<void> resetPreferredOrientations() {
  if (C.forcePortrait) {
    return SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
  }
  if (C.forceLandscape) {
    return SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }
  return SystemChrome.setPreferredOrientations(const []);
}

/// 仅在横屏（平板端 UI）下把内容收束到 [maxWidth] 并水平居中；竖屏端原样返回。
class MaxWidthFrame extends StatelessWidget {
  final double maxWidth;
  final Widget child;
  final bool enabled;

  const MaxWidthFrame({
    Key? key,
    required this.maxWidth,
    required this.child,
    this.enabled = true,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final layout = AppLayout.of(context);
    if (!enabled || !layout.isLandscape) return child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(constraints.maxWidth, maxWidth);
        if (width >= constraints.maxWidth) return child;
        return Center(
          child: SizedBox(width: width, child: child),
        );
      },
    );
  }
}
