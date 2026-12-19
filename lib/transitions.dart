import 'package:flutter/material.dart';

/// 新版 Flutter（3.29+）内置的 Android 14 / Material 3 页面转场 "Fade Forwards"。
///
/// 当前工程固定在 Flutter 3.24，因此按 Flutter 3.29 官方
/// `FadeForwardsPageTransitionsBuilder` 的实现（BSD 许可）移植到当前 SDK：
///  - 新页面从右侧 1/4 处淡入并滑入；
///  - 旧页面同时淡出并向左滑出；
///  - 返回时反向播放。
///
/// 通过 [PageTransitionsTheme] 注册后对 [MaterialPageRoute] 生效；
/// 底部 4 个 Tab 的切换由 `RootTabs` 自己控制，不受这里影响。
class FadeForwardsPageTransitionsBuilder extends PageTransitionsBuilder {
  const FadeForwardsPageTransitionsBuilder({this.backgroundColor});

  /// 过渡时两页之间露出的底色，默认使用页面背景色（浅色/深色主题各自适配）。
  final Color? backgroundColor;

  /// 与新版 Flutter 一致的转场时长。
  static const Duration kTransitionDuration = Duration(milliseconds: 450);

  // 与新版 Flutter 内置实现相同的曲线与位移/透明度。
  static const Curve _transitionCurve = Curves.easeInOutCubicEmphasized;

  // 新页面从右向左滑入（偏移 25% → 0）。
  static final Animatable<Offset> _forwardTranslationTween = Tween<Offset>(
    begin: const Offset(0.25, 0.0),
    end: Offset.zero,
  ).chain(CurveTween(curve: _transitionCurve));

  // 当前页面返回时向右滑出（偏移 0 → 25%）。
  static final Animatable<Offset> _backwardTranslationTween = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(0.25, 0.0),
  ).chain(CurveTween(curve: _transitionCurve));

  // 被新页面覆盖时旧页面向左滑出（偏移 0 → -25%）。
  static final Animatable<Offset> _secondaryBackwardTranslationTween = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.25, 0.0),
  ).chain(CurveTween(curve: _transitionCurve));

  // 上层页面退出、旧页面重新露出时从左侧滑回（偏移 -25% → 0）。
  static final Animatable<Offset> _secondaryForwardTranslationTween = Tween<Offset>(
    begin: const Offset(-0.25, 0.0),
    end: Offset.zero,
  ).chain(CurveTween(curve: _transitionCurve));

  static final Animatable<double> _fadeInTransition = Tween<double>(
    begin: 0.0,
    end: 1.0,
  ).chain(CurveTween(curve: const Interval(0.0, 0.75)));

  static final Animatable<double> _fadeOutTransition = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).chain(CurveTween(curve: const Interval(0.0, 0.25)));

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final Color bg = backgroundColor ?? Theme.of(context).scaffoldBackgroundColor;

    // 被上层新路由覆盖 / 露出时（secondaryAnimation）的旧页面过渡。
    final Widget covered = DualTransitionBuilder(
      animation: ReverseAnimation(secondaryAnimation),
      forwardBuilder: (BuildContext context, Animation<double> anim, Widget? child) {
        return ColoredBox(
          color: anim.isAnimating ? bg : Colors.transparent,
          child: FadeTransition(
            opacity: _fadeInTransition.animate(anim),
            child: SlideTransition(
              position: _secondaryForwardTranslationTween.animate(anim),
              child: child,
            ),
          ),
        );
      },
      reverseBuilder: (BuildContext context, Animation<double> anim, Widget? child) {
        return ColoredBox(
          color: anim.isAnimating ? bg : Colors.transparent,
          child: FadeTransition(
            opacity: _fadeOutTransition.animate(anim),
            child: SlideTransition(
              position: _secondaryBackwardTranslationTween.animate(anim),
              child: child,
            ),
          ),
        );
      },
      child: child,
    );

    // 本路由进入 / 退出时（animation）的过渡。
    return DualTransitionBuilder(
      animation: animation,
      forwardBuilder: (BuildContext context, Animation<double> anim, Widget? child) {
        return FadeTransition(
          opacity: _fadeInTransition.animate(anim),
          child: SlideTransition(
            position: _forwardTranslationTween.animate(anim),
            child: child,
          ),
        );
      },
      reverseBuilder: (BuildContext context, Animation<double> anim, Widget? child) {
        return FadeTransition(
          opacity: _fadeOutTransition.animate(anim),
          child: SlideTransition(
            position: _backwardTranslationTween.animate(anim),
            child: child,
          ),
        );
      },
      child: covered,
    );
  }
}

/// 使用 [FadeForwardsPageTransitionsBuilder] 的 [Page]：把路由过渡时长设为
/// 新版 Flutter 内置的 450ms（旧版 SDK 的 `MaterialPage` 固定 300ms）。
/// 用法与 `MaterialPage` 一致，页面内容实时取自当前传入的 [child]。
class FadeForwardsPage<T> extends Page<T> {
  const FadeForwardsPage({
    required this.child,
    this.maintainState = true,
    this.fullscreenDialog = false,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
  });

  final Widget child;
  final bool maintainState;
  final bool fullscreenDialog;

  @override
  Route<T> createRoute(BuildContext context) => _FadeForwardsPageRoute<T>(this);
}

class _FadeForwardsPageRoute<T> extends PageRoute<T> with MaterialRouteTransitionMixin<T> {
  _FadeForwardsPageRoute(FadeForwardsPage<T> page) : super(settings: page);

  // Navigator 更新页面（同一个 key 的新 page）时会替换 settings，
  // 必须实时读取 settings，才能拿到最新的 child（与官方 MaterialPage 一致）。
  FadeForwardsPage<T> get _page => settings as FadeForwardsPage<T>;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  bool get maintainState => _page.maintainState;

  @override
  bool get fullscreenDialog => _page.fullscreenDialog;

  @override
  Duration get transitionDuration => FadeForwardsPageTransitionsBuilder.kTransitionDuration;

  @override
  Duration get reverseTransitionDuration => FadeForwardsPageTransitionsBuilder.kTransitionDuration;

  @override
  String get debugLabel => '${super.debugLabel}(${_page.name})';
}
