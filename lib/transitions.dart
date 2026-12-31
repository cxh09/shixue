import 'package:flutter/material.dart';

/// 视差侧滑转场（点击打开新页面 / 边缘滑动返回 / 返回键返回 共用同一套逻辑）：
///  - 当前页按进度整屏水平位移（push 从右侧整屏滑入，pop 向右整屏滑出）；
///  - 底层旧页以 0.3× 视差同步位移（被覆盖时偏左 0.3 屏宽，露出时回到 0），
///    同时压暗蒙层在 32% 与 0 之间渐变（打开变暗、返回变亮）；
///  - 左缘阴影随滑出进度从浅到深，与 420ms / 400ms 时长对三条路径一致；
///  - 左边缘右滑时当前页 1:1 跟手，松手按进度（>50%）或甩动速度（>1 屏宽/秒）
///    决定返回或回弹，回弹/返回过程丝滑无跳变。
///
/// 手势期间主动画与 secondaryAnimation 保持线性（不叠曲线），确保 1:1 跟手；
/// 非手势的 push / 返回键 / 系统返回则套用同一条贝塞尔曲线（见 [kTransitionCurve]），
/// 位移、视差与压暗公式与侧滑返回完全一致。
class ParallaxBackPageTransitionsBuilder extends PageTransitionsBuilder {
  const ParallaxBackPageTransitionsBuilder({
    this.swipeBackBlocked,
    this.edgeWidth = kDefaultEdgeWidth,
  });

  /// 额外禁止侧滑返回的条件（如底部弹层、抽屉、语音浮层打开时）。
  final bool Function()? swipeBackBlocked;

  /// 左边缘热区宽度（逻辑像素）。
  final double edgeWidth;

  static const double kDefaultEdgeWidth = 36;
  static const double kParallaxFactor = 0.3;
  static const double kMaxDimOpacity = 0.32;

  /// 全屏弹层用与侧滑返回一致的压暗蒙层颜色（随打开/返回渐变 0 ↔ 0.32）。
  static Color get barrierColor => Color.fromRGBO(0, 0, 0, kMaxDimOpacity);
  static const double kMinFlingVelocityRatio = 1.0;

  /// 转场曲线（Material 3 emphasized 贝塞尔）：起步先短促蓄力，中段速度爆发，
  /// 尾部用长减速柔和落位——比匀速衰减的 easeOutCubic 更有速度层次。
  /// 反向（返回 / 关闭）取镜像 1 - curve(1-v)，即先缓起再加速离场。
  static const Cubic kTransitionCurve = Cubic(0.2, 0.0, 0.0, 1.0);

  /// 左缘渐变阴影透明度：随页面滑出进度从浅到深——滑动力度越大、页面被拖出越多，
  /// 阴影越深（起步约 0.04，整屏滑出前最深约 0.22）。
  static double edgeShadowOpacity(double frac) =>
      (0.04 + 0.18 * frac.clamp(0.0, 1.0)).clamp(0.0, 0.22).toDouble();
  // 打开 / 关闭转场时长：420 / 400ms——比常规 Material 转场稍慢半拍，
  // 视差位移与压暗有更多时间呈现层次（用户反馈 320/300 偏快）。
  static const Duration kTransitionDuration = Duration(milliseconds: 420);

  /// 原版 easeOutCubic 曲线：全屏弹层沿用原先的弹出动画，不跟随新转场曲线。
  static const Curve kLegacyCurve = Curves.easeOutCubic;

  /// 统一的转场进度缓动：正向 0→1 直接套 [curve]（默认 [kTransitionCurve]）；反向 1→0
  /// 用退场进度 (1-v) 套曲线再取反，使打开与返回、以及与手势松手收尾同为
  /// 「先快后慢 / 先缓后快」的镜像关系，落位同样柔和。
  static double eased(
    Animation<double> anim, {
    bool linear = false,
    Curve curve = kTransitionCurve,
  }) {
    final v = anim.value.clamp(0.0, 1.0).toDouble();
    if (linear) return v;
    return anim.status == AnimationStatus.reverse
        ? (1.0 - curve.transform(1.0 - v)).clamp(0.0, 1.0).toDouble()
        : curve.transform(v).clamp(0.0, 1.0).toDouble();
  }
  static const Duration kReverseTransitionDuration = Duration(
    milliseconds: 400,
  );

  @override
  Duration get transitionDuration => kTransitionDuration;

  /// 返回 null：让底层旧页在自己的 [buildTransitions] 里直接拿到真实
  /// secondaryAnimation，避免被框架代理动画替换后二次叠加视差位移。
  @override
  DelegatedTransitionBuilder? get delegatedTransition => null;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _ParallaxBackView(
      route: route,
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      swipeController: route is _ParallaxBackPageRoute
          ? (route as _ParallaxBackPageRoute).swipeController
          : null,
      edgeWidth: edgeWidth,
      swipeBackBlocked: swipeBackBlocked,
      child: child,
    );
  }
}

/// 使用视差侧滑返回转场的 [Page]，用法与 `MaterialPage` 一致。
class ParallaxBackPage<T> extends Page<T> {
  const ParallaxBackPage({
    required this.child,
    this.maintainState = true,
    this.fullscreenDialog = false,
    this.swipeBackBlocked,
    this.edgeWidth = ParallaxBackPageTransitionsBuilder.kDefaultEdgeWidth,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
  });

  final Widget child;
  final bool maintainState;
  final bool fullscreenDialog;
  final bool Function()? swipeBackBlocked;
  final double edgeWidth;

  @override
  Route<T> createRoute(BuildContext context) => _ParallaxBackPageRoute<T>(this);
}

class _ParallaxBackPageRoute<T> extends PageRoute<T>
    with MaterialRouteTransitionMixin<T> {
  _ParallaxBackPageRoute(ParallaxBackPage<T> page) : super(settings: page);

  // Navigator 更新页面（同一个 key 的新 page）时会替换 settings，
  // 必须实时读取 settings，才能拿到最新的 child（与官方 MaterialPage 一致）。
  ParallaxBackPage<T> get _page => settings as ParallaxBackPage<T>;

  /// 公开当前路由的 AnimationController，供侧滑手势直接驱动 value 与补间，
  /// 避免外部访问 @protected 的 controller。
  AnimationController? get swipeController => controller;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  bool get maintainState => _page.maintainState;

  @override
  bool get fullscreenDialog => _page.fullscreenDialog;

  @override
  Duration get transitionDuration =>
      ParallaxBackPageTransitionsBuilder.kTransitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      ParallaxBackPageTransitionsBuilder.kReverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => null;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return ParallaxBackPageTransitionsBuilder(
      swipeBackBlocked: _page.swipeBackBlocked,
      edgeWidth: _page.edgeWidth,
    ).buildTransitions<T>(this, context, animation, secondaryAnimation, child);
  }

  @override
  String get debugLabel => '${super.debugLabel}(${_page.name})';
}

/// 单页转场视图：同一个组件同时处理本页作为主页面（animation）与作为底层旧页
/// （secondaryAnimation）的位移与明暗，二者互不干扰（互斥归零）。
class _ParallaxBackView extends StatelessWidget {
  const _ParallaxBackView({
    required this.route,
    required this.animation,
    required this.secondaryAnimation,
    required this.swipeController,
    required this.edgeWidth,
    required this.swipeBackBlocked,
    required this.child,
  });

  final PageRoute route;
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final AnimationController? swipeController;
  final double edgeWidth;
  final bool Function()? swipeBackBlocked;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return _BackSwipeDetector(
      route: route,
      controller: swipeController,
      edgeWidth: edgeWidth,
      swipeBackBlocked: swipeBackBlocked,
      child: AnimatedBuilder(
        animation: Listenable.merge([animation, secondaryAnimation]),
        child: child,
        builder: (context, child) {
          // 手势期间保持线性 1:1 跟手；点击打开 / 返回键 / 系统返回套用同一条贝塞尔
          // 曲线 [ParallaxBackPageTransitionsBuilder.kTransitionCurve]：正向 0→1 直接套曲线，
          // 反向 1→0 先从退场进度套曲线再取反（镜像）。
          // 三条路径共用相同的位移、视差与压暗公式，观感完全统一。
          final bool linear = route.popGestureInProgress;
          final double a =
              ParallaxBackPageTransitionsBuilder.eased(animation, linear: linear);
          final double s = ParallaxBackPageTransitionsBuilder.eased(
            secondaryAnimation,
            linear: linear,
          );
          // 当前页从右整屏滑入/滑出；底层旧页 0.3× 视差 + 0.32 压暗同步渐变。
          final double primaryFrac = (1.0 - a).clamp(0.0, 1.0).toDouble();
          final double secondaryFrac =
              -ParallaxBackPageTransitionsBuilder.kParallaxFactor * s;
          final double dim =
              ParallaxBackPageTransitionsBuilder.kMaxDimOpacity * s;

          return FractionalTranslation(
            translation: Offset(secondaryFrac, 0),
            transformHitTests: false,
            child: FractionalTranslation(
              translation: Offset(primaryFrac, 0),
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  child!,
                  if (dim > 0.001)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ColoredBox(color: Color.fromRGBO(0, 0, 0, dim)),
                      ),
                    ),
                  // 当前页滑出时左缘的轻量渐变阴影（无模糊重绘开销），增强层次：
                  // 随滑出进度从浅到深，滑得越远阴影越深。
                  if (primaryFrac > 0.001)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: 18,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                Color.fromRGBO(
                                  0,
                                  0,
                                  0,
                                  ParallaxBackPageTransitionsBuilder
                                      .edgeShadowOpacity(primaryFrac),
                                ),
                                const Color(0x00000000),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 左边缘右滑返回手势层：放在页面 `IgnorePointer` 外层（即 buildTransitions 的 child 之外），
/// 手势期间框架对页面内部置 `IgnorePointer(userGestureInProgress)` 时本层仍能继续跟手。
class _BackSwipeDetector extends StatefulWidget {
  const _BackSwipeDetector({
    required this.route,
    required this.controller,
    required this.edgeWidth,
    required this.swipeBackBlocked,
    required this.child,
  });

  final PageRoute route;
  final AnimationController? controller;
  final double edgeWidth;
  final bool Function()? swipeBackBlocked;
  final Widget child;

  @override
  State<_BackSwipeDetector> createState() => _BackSwipeDetectorState();
}

class _BackSwipeDetectorState extends State<_BackSwipeDetector> {
  NavigatorState? _navigator;
  bool _dragging = false;
  bool _gestureOpen = false;
  int _settleGen = 0;

  @override
  void dispose() {
    _settleGen++;
    _endUserGesture();
    super.dispose();
  }

  bool _canStart() {
    final route = widget.route;
    final controller = widget.controller;
    if (_dragging || _gestureOpen || controller == null) return false;
    if (!route.isCurrent || !route.popGestureEnabled) return false;
    if (route.navigator == null) return false;
    if (widget.swipeBackBlocked?.call() ?? false) return false;
    return true;
  }

  void _onDragStart(DragStartDetails d) {
    if (!_canStart()) return;
    final nav = widget.route.navigator!;
    final c = widget.controller!;
    _navigator = nav;
    _dragging = true;
    _gestureOpen = true;
    c.stop();
    c.value = 1.0;
    // didStartUserGesture 让 route.popGestureInProgress == true，转场切线性。
    nav.didStartUserGesture();
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (!_dragging || !_gestureOpen) return;
    final c = widget.controller;
    if (c == null) return;
    final box = context.findRenderObject() as RenderBox?;
    final w = (box != null && box.hasSize) ? box.size.width : 0.0;
    final screenW = w > 0 ? w : MediaQuery.of(context).size.width;
    final dx = d.primaryDelta ?? 0.0;
    final next = (c.value - dx / (screenW <= 0 ? 1 : screenW))
        .clamp(0.0, 1.0)
        .toDouble();
    if (next != c.value) c.value = next;
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _finish(velocity: d.primaryVelocity ?? 0.0, cancelled: false);
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _finish(velocity: 0.0, cancelled: true);
  }

  void _finish({required double velocity, required bool cancelled}) {
    _dragging = false;
    final nav = _navigator;
    final c = widget.controller;
    if (nav == null || c == null || !_gestureOpen) {
      _endUserGesture();
      return;
    }

    final route = widget.route;
    final box = context.findRenderObject() as RenderBox?;
    final w = (box != null && box.hasSize)
        ? box.size.width
        : MediaQuery.of(context).size.width;
    final screenW = w > 0 ? w : 1.0;
    final vRatio = velocity / screenW; // 单位：屏宽/秒，向右为正

    final bool stayOnPage;
    if (cancelled) {
      stayOnPage = true;
    } else if (!route.isCurrent) {
      // 手势期间路由已被外部弹出：若仍在栈中则回位，否则交给已有退场动画。
      stayOnPage = route.isActive;
    } else if (vRatio.abs() >=
        ParallaxBackPageTransitionsBuilder.kMinFlingVelocityRatio) {
      stayOnPage = vRatio <= 0; // 向右快甩返回，向左快甩取消
    } else {
      stayOnPage = c.value > 0.5; // 当前页剩余比例 >0.5（拖动不足半屏）则取消
    }

    final target = stayOnPage ? 1.0 : 0.0;
    final dist = (target - c.value).abs();

    if (!stayOnPage && route.isCurrent) {
      // 经 Navigator 正常 pop：Shell 的 onPopPage 会同步执行 app.goBack() 并移除页面。
      // didPop 内部已从当前 value 起算反向动画，这里再用带曲线的 animateTo 覆盖剩余段。
      nav.pop();
    }

    if (dist < 0.001 || c.value == target) {
      c.value = target;
      _endUserGesture();
      return;
    }

    final ms = (240 * dist).round().clamp(90, 240).toInt();
    final gen = ++_settleGen;
    // 手势松手收尾仍用 easeOutCubic：起点带初速度、与手指速度顺滑衔接不顿挫，
    // 不套转场曲线（emphasized 起点速度为 0，会在松手瞬间「停一下」）。
    c
        .animateTo(
          target,
          duration: Duration(milliseconds: ms),
          curve: Curves.easeOutCubic,
        )
        .whenCompleteOrCancel(() {
          if (gen != _settleGen) return;
          c.value = target;
          _endUserGesture();
        });
  }

  void _endUserGesture() {
    if (!_gestureOpen) return;
    _gestureOpen = false;
    _navigator?.didStopUserGesture();
    _navigator = null;
  }

  @override
  Widget build(BuildContext context) {
    // 保持同一层 Stack/GestureDetector 结构，避免手势可用状态切换时替换组件树影响子树。
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (widget.controller != null && !widget.route.isFirst)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: widget.edgeWidth,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              excludeFromSemantics: true,
              onHorizontalDragStart: _onDragStart,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              onHorizontalDragCancel: _onDragCancel,
            ),
          ),
      ],
    );
  }
}

/// 全屏弹层（showGeneralDialog）的左缘右滑返回手势封装。
/// 与路由页 ParallaxBackPage 保持一致：左缘热区内向右拖动时整个弹层 1:1 跟手右移，
/// 松手按拖动进度（>50%）或甩动速度（>1 屏宽/秒）决定关闭或回弹。
/// 传入 [openAnimation]（showGeneralDialog 的 a1）后，点击打开与返回键 / 关闭按钮
/// 退出也走同一套整屏侧滑位移，与边缘滑动返回的动画逻辑完全一致。
/// 用于图片查看器、函数图像查看器与 HTML 运行页等独立弹层。
class EdgeSwipeDismiss extends StatefulWidget {
  const EdgeSwipeDismiss({
    Key? key,
    required this.child,
    this.edgeWidth = kDefaultEdgeWidth,
    this.openAnimation,
    this.curve = ParallaxBackPageTransitionsBuilder.kTransitionCurve,
  }) : super(key: key);

  final Widget child;
  final double edgeWidth;
  final Animation<double>? openAnimation;

  /// 打开 / 关闭进度缓动曲线；默认跟随路由转场曲线，需要保持原动画的弹层可显式指定。
  final Curve curve;

  static const double kDefaultEdgeWidth = 36;

  @override
  State<EdgeSwipeDismiss> createState() => _EdgeSwipeDismissState();
}

class _EdgeSwipeDismissState extends State<EdgeSwipeDismiss>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    value: widget.openAnimation == null ? 1.0 : 0.0,
  );
  bool _dragging = false;
  bool _closingByGesture = false;
  double _gestureDismissStart = 1.0;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    final anim = widget.openAnimation;
    if (anim != null) {
      _c.value = _progress(anim);
      anim.addListener(_onOpenAnimation);
    }
  }

  @override
  void dispose() {
    _gen++;
    widget.openAnimation?.removeListener(_onOpenAnimation);
    _c.dispose();
    super.dispose();
  }

  double _progress(Animation<double> anim) =>
      ParallaxBackPageTransitionsBuilder.eased(anim, curve: widget.curve);

  void _onOpenAnimation() {
    final anim = widget.openAnimation;
    if (anim == null || _dragging) return;
    if (_closingByGesture) {
      // 手势松手已 pop：按 dialog 反向进度（1→0）把剩余位移平滑收尾到 0，
      // 与返回键 / 关闭按钮退出走同一条动画。
      final next =
          (_gestureDismissStart * (1.0 - _progress(anim))).clamp(0.0, 1.0);
      if (next != _c.value) _c.value = next;
      return;
    }
    final next = _progress(anim);
    if (next != _c.value) _c.value = next;
  }

  bool _canStart() => !_dragging && Navigator.of(context).canPop();

  void _onStart(DragStartDetails d) {
    if (!_canStart()) return;
    _dragging = true;
    _c.stop();
    _c.value = 1.0;
  }

  void _onUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    final w = MediaQuery.of(context).size.width;
    final dx = d.primaryDelta ?? 0.0;
    final next = (_c.value - dx / (w <= 0 ? 1 : w)).clamp(0.0, 1.0).toDouble();
    if (next != _c.value) _c.value = next;
  }

  void _finish({required double velocity, required bool cancelled}) {
    if (!_dragging) return;
    _dragging = false;
    final w = MediaQuery.of(context).size.width;
    final vRatio = velocity / (w <= 0 ? 1 : w); // 屏宽/秒，向右为正
    final bool dismiss;
    if (cancelled) {
      dismiss = false;
    } else if (vRatio.abs() >= ParallaxBackPageTransitionsBuilder.kMinFlingVelocityRatio) {
      dismiss = vRatio > 0;
    } else {
      dismiss = _c.value <= 0.5;
    }
    final target = dismiss ? 0.0 : 1.0;
    final dist = (target - _c.value).abs();
    final ms = (240 * dist).round().clamp(90, 240).toInt();
    if (dismiss && widget.openAnimation != null && mounted) {
      // 有 dialog 打开动画时直接 pop，剩余位移由 openAnimation 反向统一收尾，
      // 与返回键 / 关闭按钮退出走同一条动画，无二次等待、无跳变。
      _gestureDismissStart = _c.value;
      _closingByGesture = true;
      Navigator.of(context).pop();
      return;
    }
    final gen = ++_gen;
    // 与路由手势收尾一致：起点带手指初速度，用 easeOutCubic 衔接不顿挫。
    _c
        .animateTo(
          target,
          duration: Duration(milliseconds: ms),
          curve: Curves.easeOutCubic,
        )
        .whenCompleteOrCancel(() {
          if (gen != _gen) return;
          if (dismiss && mounted) {
            Navigator.of(context).pop();
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        AnimatedBuilder(
          animation: _c,
          child: widget.child,
          builder: (context, child) {
            // 滑出进度（0=完全滑出，1=在位）：左缘阴影随进度从浅到深，
            // 与路由页侧滑返回同一套公式，观感统一。
            final frac = (1.0 - _c.value).clamp(0.0, 1.0).toDouble();
            return FractionalTranslation(
              translation: Offset(frac, 0),
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  child!,
                  if (frac > 0.001)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: 18,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                Color.fromRGBO(
                                  0,
                                  0,
                                  0,
                                  ParallaxBackPageTransitionsBuilder
                                      .edgeShadowOpacity(frac),
                                ),
                                const Color(0x00000000),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: widget.edgeWidth,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            excludeFromSemantics: true,
            onHorizontalDragStart: _onStart,
            onHorizontalDragUpdate: _onUpdate,
            onHorizontalDragEnd: (d) =>
                _finish(velocity: d.primaryVelocity ?? 0.0, cancelled: false),
            onHorizontalDragCancel: () =>
                _finish(velocity: 0.0, cancelled: true),
          ),
        ),
      ],
    );
  }
}

/// 全屏弹层「弹出」转场：淡入 + 轻微放大（0.94 → 1），easeOutCubic 220ms。
/// 与早期版本 image_viewer.dart 的 _fadeScaleTransition 一致，不走整屏侧滑位移。
Widget popupFadeScaleTransition(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) {
  final t = CurvedAnimation(
    parent: animation,
    curve: ParallaxBackPageTransitionsBuilder.kLegacyCurve,
  );
  return FadeTransition(
    opacity: t,
    child: ScaleTransition(
      scale: Tween<double>(begin: 0.94, end: 1.0).animate(t),
      child: child,
    ),
  );
}
