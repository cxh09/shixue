import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 平板判定与宽屏布局断点（单位：逻辑像素）
const double kTabletMinShortestSide = 600;
const double kWideMinWidth = 840;

/// 各类页面的阅读/内容宽度上限
const double kChatMaxWidth = 900;
const double kPageMaxWidth = 1080;
const double kSheetMaxWidth = 720;
const double kFormMaxWidth = 560;

class AppLayout {
  final Size size;
  const AppLayout(this.size);

  static AppLayout of(BuildContext context) =>
      AppLayout(MediaQuery.sizeOf(context));

  /// 最短边 ≥ 600dp 视为平板（手机横屏不会误判）
  bool get isTablet => size.shortestSide >= kTabletMinShortestSide;

  /// 仅平板且窗口足够宽时启用侧边导航、双栏等增强布局
  bool get isWide => isTablet && size.width >= kWideMinWidth;
}

/// 仅在平板设备上把内容收束到 [maxWidth] 并水平居中；手机端原样返回。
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
    if (!enabled || !layout.isTablet) return child;
    return LayoutBuilder(builder: (context, constraints) {
      final width = math.min(constraints.maxWidth, maxWidth);
      if (width >= constraints.maxWidth) return child;
      return Center(child: SizedBox(width: width, child: child));
    });
  }
}
