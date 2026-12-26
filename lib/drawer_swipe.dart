import 'package:flutter/material.dart';

/// 向对话文本区域暴露侧边栏拖动回调（由 Shell 提供，内层手势直接驱动同一个抽屉进度）
class DrawerDragScope extends InheritedWidget {
  final void Function(DragStartDetails) onStart;
  final void Function(DragUpdateDetails) onUpdate;
  final void Function(DragEndDetails) onEnd;
  final VoidCallback onCancel;

  /// 是否允许侧滑拉出侧边栏：二级页面（子页面、设置页）关闭
  final bool enabled;

  const DrawerDragScope({
    Key? key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
    this.enabled = true,
    required Widget child,
  }) : super(key: key, child: child);

  static DrawerDragScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DrawerDragScope>();

  @override
  bool updateShouldNotify(DrawerDragScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// 对话文本区域包裹层：区域内任意位置「从左到右」滑动（右滑）才能拉出侧边栏，
/// 向左滑不再拉出，交还给内层手势。
/// 区域内自带的横向滚动（如代码块）仍优先处理自己的滑动。
class DrawerSwipeArea extends StatelessWidget {
  final Widget child;
  const DrawerSwipeArea({Key? key, required this.child}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final scope = DrawerDragScope.maybeOf(context);
    final enabled = scope != null && scope.enabled;
    // 始终保留同一层 GestureDetector 结构：进入二级页面/子页面时只置空回调，
    // 不能改变包裹层级，否则子树会被重建，列表滚动位置会丢失回到顶部。
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: enabled ? scope.onStart : null,
      onHorizontalDragUpdate: enabled ? scope.onUpdate : null,
      onHorizontalDragEnd: enabled ? scope.onEnd : null,
      onHorizontalDragCancel: enabled ? scope.onCancel : null,
      child: child,
    );
  }
}
