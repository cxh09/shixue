import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'overlays.dart';
import 'responsive.dart';
import 'state.dart';
import 'tabs/apps.dart';
import 'tabs/ask.dart';
import 'tabs/correct.dart';
import 'tabs/daily.dart';
import 'tabs/mine.dart';
import 'theme.dart';
import 'drawer_swipe.dart';
import 'dev.dart';
import 'transitions.dart';
import 'voice_overlay.dart';
import 'widgets.dart';

/// 应用外壳：底部四个 Tab 作为根路由，批改子页面（输入 / 报告 / 讲题）
/// 与设置类页面是 Navigator 里真实的路由，统一使用视差侧滑返回转场
/// （左边缘右滑当前页 1:1 跟手、底层旧页 0.3× 视差从暗变亮，见 transitions.dart）。
/// 底部 4 个 Tab 之间的切换动画仍由 RootTabs 自己控制，保持原样。
class Shell extends StatefulWidget {
  const Shell({Key? key}) : super(key: key);

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

  /// 侧边栏唯一进度源（0 关闭 ~ 1 打开）：
  /// 同时驱动 DrawerOverlay 面板位移、蒙层与主页面视差，拖动时全部跟手、同帧同步。
  late final AnimationController _drawerAnim;
  bool _drawerTarget = false;
  bool _dragging = false;

  /// 对话文本区域起手：等待首次位移确定方向（左滑 / 右滑都拉出侧边栏）
  bool _pendingTextDrag = false;

  /// 当前手势的「前进方向」：+1 表示向右滑拉出（常规）；-1 表示对话区向左滑拉出
  double _dragDir = 1;

  AppState? _app;
  String _routeSig = '';

  @override
  void initState() {
    super.initState();
    // 不设固定时长：点击开合走 _animateDrawer 的补间，手指拖动时直接改 value 跟手
    _drawerAnim = AnimationController(vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.read(context);
    if (!identical(app, _app)) {
      _app?.removeListener(_onApp);
      _app = app;
      app.addListener(_onApp);
    }
    _syncDrawer(app);
    _routeSig = _routeSigOf(app);
  }

  @override
  void dispose() {
    _app?.removeListener(_onApp);
    _app = null;
    _drawerAnim.dispose();
    super.dispose();
  }

  /// 只有路由/主题等结构性状态变化时才重建外壳与 Navigator；
  /// 流式输出等高频通知不再触发整棵树（及四个 Tab）反复重建。
  void _onApp() {
    if (!mounted) return;
    final app = _app;
    if (app == null) return;
    _syncDrawer(app);
    final sig = _routeSigOf(app);
    if (sig != _routeSig) {
      _routeSig = sig;
      setState(() {});
    }
  }

  void _syncDrawer(AppState app) {
    if (app.drawerOpen != _drawerTarget) {
      _drawerTarget = app.drawerOpen;
      if (!_dragging) _animateDrawer(_drawerTarget);
    }
  }

  String _routeSigOf(AppState app) {
    final nav = app.navStack
        .map((s) => '${s.tab}/${s.mode}/${s.view}')
        .join(',');
    final reports = '${app.single.report != null}/${app.exam.report != null}';
    return '${app.tab}|$nav|${app.correctView}|${app.correctMode}|$reports|'
        '${app.sheet}|${app.sheetBack.join(',')}|'
        '${app.single.loading}/${app.exam.loading}|'
        '${app.devMode}/${app.devFps}|${app.accent.hex.value}|${C.dark}';
  }

  /// 补间到目标状态：按时长与对应曲线走完剩余进度（从中间态接力也不跳变）
  void _animateDrawer(bool open) {
    final cur = _drawerAnim.value;
    final target = open ? 1.0 : 0.0;
    final remaining = (target - cur).abs();
    if (remaining < 0.001) {
      _drawerAnim.stop();
      _drawerAnim.value = target;
      return;
    }
    final total = (open ? kDrawerOpenDur : kDrawerCloseDur).inMilliseconds;
    final ms = (total * remaining).round().clamp(110, total);
    _drawerAnim.animateTo(
      target,
      duration: Duration(milliseconds: ms),
      curve: open ? kDrawerOpenCurve : kDrawerCloseCurve,
    );
  }

  /* ---------------- 侧边栏手势：从左侧往右「划出来」/ 往左推回去 ---------------- */
  void _onDrawerDragStart(DragStartDetails d) => _startDrawerDrag(d);

  /// 对话文本区域（答疑、AI 讲题的消息列表）：任意位置、左滑或右滑都能拉出侧边栏
  void _onTextDragStart(DragStartDetails d) =>
      _startDrawerDrag(d, fromText: true);

  void _startDrawerDrag(DragStartDetails d, {bool fromText = false}) {
    final app = AppScope.read(context);
    final w = MediaQuery.of(context).size.width;
    final open = app.drawerOpen || _drawerAnim.value > 0;
    // 二级页面（批改子页面、设置类页面）不允许侧滑拉出侧边栏
    if (!open && _buildPages(app).length > 1) return;
    // 底部选择面板等 Modal 路由打开时同样不允许：ModalBarrier 不拦截横向拖拽，
    // 否则抽屉会被拉起并盖在面板上层
    if (!open && (_navKey.currentState?.canPop() ?? false)) return;
    if (open) {
      _beginDrawerDrag(app);
      return;
    }
    if (fromText) {
      // 对话区不限制起手位置：仅「从左到右」滑动拉出抽屉，反向滑动忽略
      _pendingTextDrag = true;
      _dragDir = 0;
      return;
    }
    // 其他区域：关闭状态仍从左半区（30% 宽）起手右滑拉出抽屉；避开 Android 手势导航的极边缘返回区
    if (d.globalPosition.dx > w * 0.30) return;
    _beginDrawerDrag(app);
  }

  void _beginDrawerDrag(AppState app, {double dir = 1}) {
    _pendingTextDrag = false;
    _dragDir = dir;
    _dragging = true;
    _drawerAnim.stop();
    FocusManager.instance.primaryFocus?.unfocus();
    if (!app.drawerOpen) {
      _drawerTarget = true;
      app.drawerOpen = true;
      app.touch();
    }
  }

  void _onDrawerDragUpdate(DragUpdateDetails d) {
    if (_pendingTextDrag) {
      final dx = d.primaryDelta ?? 0;
      if (dx.abs() <= 0.01) return;
      // 对话区仅「从左到右」（dx>0）滑动才拉出侧边栏；向左滑忽略，交还给内层手势
      if (dx <= 0) {
        _pendingTextDrag = false;
        _dragDir = 1;
        return;
      }
      _beginDrawerDrag(AppScope.read(context), dir: 1);
    }
    if (!_dragging) return;
    final panelW = drawerPanelWidth(MediaQuery.of(context).size.width);
    final delta = (d.primaryDelta ?? 0) * _dragDir / panelW;
    _drawerAnim.value = (_drawerAnim.value + delta).clamp(0.0, 1.0);
  }

  void _onDrawerDragEnd(DragEndDetails d) {
    if (_pendingTextDrag) {
      _pendingTextDrag = false;
      final rawVel = d.primaryVelocity ?? 0;
      // 极快的单次滑动可能还没来得及回调 update：仅「从左到右」快速滑动直接拉出
      if (rawVel > 480) {
        final app = AppScope.read(context);
        _beginDrawerDrag(app, dir: 1);
        _dragging = false;
        _drawerTarget = true;
        _animateDrawer(true);
      }
      _dragDir = 1;
      return;
    }
    if (!_dragging) return;
    _dragging = false;
    final app = AppScope.read(context);
    final v = _drawerAnim.value;
    // 沿启动方向为正：对话区向左滑时，手指向左的速度为正
    final vel = (d.primaryVelocity ?? 0) * _dragDir;
    final bool open;
    if (vel > 480) {
      open = true;
    } else if (vel < -480) {
      open = false;
    } else {
      open = v >= 0.35;
    }
    _dragDir = 1;
    _drawerTarget = open;
    if (app.drawerOpen != open) {
      app.drawerOpen = open;
      app.touch();
    }
    _animateDrawer(open);
  }

  void _onDrawerDragCancel() {
    if (_pendingTextDrag) {
      _pendingTextDrag = false;
      _dragDir = 1;
      return;
    }
    if (!_dragging) return;
    _dragging = false;
    _dragDir = 1;
    final open = _drawerAnim.value >= 0.35;
    _drawerTarget = open;
    final app = AppScope.read(context);
    if (app.drawerOpen != open) {
      app.drawerOpen = open;
      app.touch();
    }
    _animateDrawer(open);
  }

  /// 由应用状态推导出的路由表：
  ///  - 第 0 条恒为根页面（四个 Tab）
  ///  - 之后依次是批改任务栈里的历史页面
  ///  - 最后一条是当前正在看的子页面
  List<Page<void>> _buildPages(AppState app) {
    final pages = <Page<void>>[];
    final baseTab = app.navStack.isNotEmpty ? app.navStack.first.tab : app.tab;
    pages.add(
      ParallaxBackPage<void>(
        key: const ValueKey('root'),
        child: RootTabs(app, baseTab),
      ),
    );

    for (var i = 1; i < app.navStack.length; i++) {
      final s = app.navStack[i];
      if (s.tab != 'correct' || s.view == 'idle') continue;
      pages.add(_subPage(app, pages.length, s.mode, s.view));
    }

    if (app.tab == 'correct' && app.correctView != 'idle') {
      final hasData =
          app.correctView != 'report' ||
          (app.correctMode == 'single'
              ? app.single.report != null
              : app.exam.report != null);
      if (hasData) {
        pages.add(
          _subPage(app, pages.length, app.correctMode, app.correctView),
        );
      }
    }

    // 设置类页面：每个都有自己的路由页（含返回栈，如 对话选项 → 模型接入）
    final chain = <String>[
      ...app.sheetBack,
      if (app.sheet.isNotEmpty) app.sheet,
    ];
    for (var i = 0; i < chain.length; i++) {
      pages.add(
        ParallaxBackPage<void>(
          key: ValueKey('sheet-$i-${chain[i]}'),
          swipeBackBlocked: _swipeBackBlocked(app),
          child: SheetPage(app, chain[i]),
        ),
      );
    }
    return pages;
  }

  bool Function() _swipeBackBlocked(AppState app) {
    return () => openSheetCount > 0 || app.drawerOpen || app.voice.active;
  }

  Page<void> _subPage(AppState app, int index, String mode, String view) {
    return ParallaxBackPage<void>(
      key: ValueKey('sub-$index-$view'),
      swipeBackBlocked: _swipeBackBlocked(app),
      child: Material(
        color: C.bg,
        child: SafeArea(
          child: CorrectSubPage(
            app,
            mode: mode,
            view: view,
            report: mode == 'single' ? app.single.report : null,
            examReport: mode == 'exam' ? app.exam.report : null,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = _app ?? AppScope.read(context);
    final pages = _buildPages(app);
    // 二级页面：批改子页面、设置类页面等叠加在根页面之上的路由
    final secondary = pages.length > 1;
    return WillPopScope(
      onWillPop: () async {
        // 内置键盘展开时，系统返回键优先收起键盘
        if (app.ime.visible) {
          app.ime.hide();
          return false;
        }
        // 底部选择面板打开时，系统返回键优先关闭最上层面板，
        // 而不是穿透到面板后面的页面（面板路由在内层 Navigator，收不到系统返回键）
        if (openSheetCount > 0) {
          if (closeTopOpenModal()) return false;
          _navKey.currentState?.maybePop();
          return false;
        }
        return !app.handleBack();
      },
      child: Scaffold(
        backgroundColor: C.bg,
        body: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: secondary ? null : _onDrawerDragStart,
                onHorizontalDragUpdate: secondary ? null : _onDrawerDragUpdate,
                onHorizontalDragEnd: secondary ? null : _onDrawerDragEnd,
                onHorizontalDragCancel: secondary ? null : _onDrawerDragCancel,
                child: Stack(
                  children: [
                    AnimatedBuilder(
                      animation: _drawerAnim,
                      builder: (context, child) {
                        final w = MediaQuery.of(context).size.width;
                        final v = _drawerAnim.value.clamp(0.0, 1.0);
                        // 所有屏幕统一：主页面与抽屉面板同速右移，抽屉像从屏幕左侧整体抽出，
                        // 面板右缘始终贴着页面左缘（手机与平板横屏一致，不再做浮层覆盖）。
                        final dx =
                            drawerPanelWidth(w) * kDrawerPageShiftRatio * v;
                        return Transform.translate(
                          offset: Offset(dx, 0),
                          child: child,
                        );
                      },
                      child: DrawerDragScope(
                        enabled: !secondary,
                        onStart: _onTextDragStart,
                        onUpdate: _onDrawerDragUpdate,
                        onEnd: _onDrawerDragEnd,
                        onCancel: _onDrawerDragCancel,
                        child: Navigator(
                          key: _navKey,
                          pages: pages,
                          onPopPage: (route, result) {
                            if (!route.didPop(result)) return false;
                            app.goBack();
                            return true;
                          },
                        ),
                      ),
                    ),
                    DrawerOverlay(app, _drawerAnim),
                    if (app.single.loading || app.exam.loading)
                      LoadingOverlay(app),
                    VoiceOverlay(app),
                    ToastOverlay(app),
                  ],
                ),
              ),
            ),
            // 性能浮窗放在侧滑手势层之外，拖动浮窗时不会误触发侧边栏
            if (app.devMode && app.devFps) const DevFpsOverlay(),
          ],
        ),
      ),
    );
  }
}

/// 根页面：四个 Tab 的内容 + 底部标签栏
class RootTabs extends StatefulWidget {
  final AppState app;
  final String tab;
  const RootTabs(this.app, this.tab, {Key? key}) : super(key: key);

  @override
  State<RootTabs> createState() => _RootTabsState();
}

class _RootTabsState extends State<RootTabs>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // 顺序与下方 tabWidgets 一一对应：答疑 / 每日 / 应用 / 我的
  // 「应用」仍复用 correct 作为 key，批改输入/报告/讲题是其子页面
  static const _tabs = ['ask', 'home', 'correct', 'mine'];

  late final AnimationController _ctrl;

  /// 底部 Tab 栏收起动画（内置 IME 或答疑加号面板展开时平滑收回，
  /// 200ms / easeOutCubic，与对应高度展开曲线严格同相，位置之和单调不过冲）。
  /// 系统软键盘不走这条计时器，改由实时键盘 inset 比例直接驱动。
  /// 底栏收起段进度（每段恒由 0 forward 到 1，与 AnimatedSize 内部机制一致）。
  late final AnimationController _barCtrl;
  double _barStartFactor = 1;
  double _barTargetFactor = 1;

  int _current = 0;
  int _previous = 0;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: 1,
    );
    _barCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      value: 1,
    );
    widget.app.ime.addListener(_onKeyboardChanged);
    widget.app.askPanelOpen.addListener(_onAskPanelChanged);
    WidgetsBinding.instance.addObserver(this);
    _current = _indexOf(widget.tab);
    _previous = _current;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 首次构建 / 路由重建时同步一次底部栏状态
    _syncBar(_hideBottomBar);
  }

  @override
  void didChangeMetrics() {
    // 系统键盘弹出/收起会改变 viewInsets，但 Scaffold 会从 body 的 MediaQuery 中
    // 扣掉这部分高度，必须监听原生 metrics 变化才能感知真实的键盘状态
    if (mounted) {
      _syncBar(_hideBottomBar);
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.app.ime.removeListener(_onKeyboardChanged);
    widget.app.askPanelOpen.removeListener(_onAskPanelChanged);
    WidgetsBinding.instance.removeObserver(this);
    _barCtrl.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onKeyboardChanged() {
    if (mounted) _syncBar(_hideBottomBar);
  }

  /// 答疑页点击加号展开图片面板时，同样收起底部 4 个 Tab，
  /// 让面板直接贴到屏幕底部；点「×」/选图/收起后平滑恢复。
  void _onAskPanelChanged() {
    if (mounted) _syncBar(_hideBottomBar);
  }

  bool get _hideBottomBar =>
      widget.app.ime.visible ||
      (widget.tab == 'ask' && widget.app.askPanelOpen.value);

  double _timerFactor() {
    final t = Curves.easeOutCubic.transform(_barCtrl.value);
    return (_barStartFactor + (_barTargetFactor - _barStartFactor) * t)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  void _syncBar(bool hide) {
    final target = hide ? 0.0 : 1.0;
    if (target == _barTargetFactor) return;
    // 先取当前视觉位置作为新起点，再从 0 正向跑 easeOutCubic 到目标比例，
    // 与 AnimatedSize 的 SizeTween(begin: 当前高, end: 目标高) + f(t) 完全同相，
    // 展开/收起输入框位置恒为两端的线性插值，严格单调不过冲。
    _barStartFactor = _timerFactor();
    _barTargetFactor = target;
    final ms = (200 * (target - _barStartFactor).abs())
        .round()
        .clamp(60, 200)
        .toInt();
    _barCtrl.duration = Duration(milliseconds: ms);
    _barCtrl.forward(from: 0);
  }

  int _indexOf(String t) {
    final i = _tabs.indexOf(t);
    return i < 0 ? 0 : i;
  }

  @override
  void didUpdateWidget(covariant RootTabs old) {
    super.didUpdateWidget(old);
    final next = _indexOf(widget.tab);
    if (next != _current) {
      _previous = _current;
      _current = next;
      _ctrl.forward(from: 0);
    }
    _syncBar(_hideBottomBar);
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final tabWidgets = <Widget>[
      AskTab(app),
      DailyTab(app),
      const AppsTab(),
      MineTab(app),
    ];
    final content = AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value;
        final animating = t < 1;
        // 标准淡入淡出（fade through）：旧页先淡出，新页再淡入并轻微放大到位
        final outOpacity =
            1 - Curves.easeOut.transform((t / 0.35).clamp(0.0, 1.0));
        final inT = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
        final inOpacity = Curves.easeOutCubic.transform(inT);
        final inScale = 0.97 + 0.03 * Curves.easeOutCubic.transform(inT);
        return Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < 4; i++)
              _layer(
                i,
                animating,
                outOpacity,
                inOpacity,
                inScale,
                tabWidgets[i],
              ),
          ],
        );
      },
    );
    final wide = AppLayout.of(context).isWide;
    if (wide) {
      return Material(
        color: C.bg,
        child: SafeArea(
          child: Row(
            children: [
              _NavRail(app, widget.tab),
              Container(width: 1, color: C.line),
              Expanded(child: content),
            ],
          ),
        ),
      );
    }
    return Material(
      color: C.bg,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Expanded(child: content),
            // 输入时收起底部 Tab 栏，键盘收回后恢复（全程严格单调，不越过边界再回弹）：
            // - 系统键盘：底栏可见高度 = max(0, 底栏高 - 键盘高)，topCenter 锚定底栏原位顶边。
            //   键盘先把底栏原位盖掉（输入框保持不动），键盘顶到达底栏上沿后输入框 1:1 贴键盘顶上升；
            //   输入框离屏底距离恒为 max(H_bar, k)，纯状态驱动、无独立计时器滞后。
            // - 内置 IME / 加号面板：底栏剩余比例 1 - easeOutCubic(v) 与展开高度比例
            //   f(v)（AnimatedSize 与 ImeHost 同为 200ms easeOutCubic）严格互补，线性交接。
            AnimatedBuilder(
              animation: _barCtrl,
              builder: (context, _) {
                final bottomPad = MediaQuery.of(context).padding.bottom;
                final barFullH = 64.0 + bottomPad;
                final view = View.maybeOf(context);
                final sysK = view != null
                    ? view.viewInsets.bottom / view.devicePixelRatio
                    : 0.0;
                final timerFactor = _timerFactor();
                final sysFactor = sysK > 0
                    ? (1.0 - sysK / barFullH).clamp(0.0, 1.0).toDouble()
                    : 1.0;
                final factor = math
                    .min(timerFactor, sysFactor)
                    .clamp(0.0, 1.0)
                    .toDouble();
                return ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: factor,
                    child: Opacity(
                      opacity: factor > 0 ? 1.0 : 0.0,
                      child: _TabBar(app, widget.tab),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _layer(
    int i,
    bool animating,
    double outOpacity,
    double inOpacity,
    double inScale,
    Widget child,
  ) {
    double opacity;
    double scale = 1;
    bool interactive;
    if (!animating) {
      opacity = i == _current ? 1.0 : 0.0;
      scale = 1;
      interactive = i == _current;
    } else if (i == _previous) {
      opacity = outOpacity;
      interactive = false;
    } else if (i == _current) {
      opacity = inOpacity;
      scale = inScale;
      interactive = true;
    } else {
      opacity = 0.0;
      interactive = false;
    }
    final active = interactive || (animating && i == _previous);
    return Opacity(
      opacity: opacity.clamp(0.0, 1.0).toDouble(),
      child: Transform.scale(
        scale: scale,
        child: IgnorePointer(
          ignoring: !interactive,
          child: ExcludeSemantics(
            excluding: !interactive,
            child: TickerMode(
              enabled: active,
              child: ActiveScope(active: active, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// 平板横屏左侧导航栏：图标 + 文案纵排，替代底部 Tab 栏
class _NavRail extends StatelessWidget {
  final AppState app;
  final String active;
  const _NavRail(this.app, this.active, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = app.accent;
    return Container(
      key: const ValueKey('root-nav-rail'),
      width: 88,
      color: C.bg,
      child: Column(
        children: [
          const SizedBox(height: 12),
          _item(LucideIcons.messageCircle, '答疑', 'ask', accent),
          _item(LucideIcons.alarmClock, '每日', 'home', accent),
          _item(LucideIcons.layoutGrid, '应用', 'correct', accent),
          _item(LucideIcons.user, '我的', 'mine', accent),
        ],
      ),
    );
  }

  Widget _item(IconData icon, String label, String key, Accent accent) {
    final on = active == key;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Semantics(
        button: true,
        selected: on,
        label: label,
        child: GestureDetector(
          key: ValueKey('rail-$key'),
          behavior: HitTestBehavior.opaque,
          onTap: () => app.switchTab(key),
          child: Container(
            width: 64,
            height: 60,
            decoration: BoxDecoration(
              color: on ? accent.a(0.12) : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 24, color: on ? C.strong : C.text3),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: ts(
                    11,
                    w: on ? FontWeight.w700 : FontWeight.w500,
                    color: on ? C.strong : C.text3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  final AppState app;
  final String active;
  const _TabBar(this.app, this.active, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = app.accent;
    final bottom = MediaQuery.of(context).padding.bottom;
    return Container(
      key: const ValueKey('root-bottom-bar'),
      height: 64 + bottom,
      padding: EdgeInsets.only(bottom: bottom),
      decoration: BoxDecoration(
        color: C.bg.withOpacity(0.97),
        border: Border(top: BorderSide(color: C.line)),
      ),
      child: Row(
        children: [
          _tab(LucideIcons.messageCircle, '答疑', 'ask', accent),
          _tab(LucideIcons.alarmClock, '每日', 'home', accent),
          _tab(LucideIcons.layoutGrid, '应用', 'correct', accent),
          _tab(LucideIcons.user, '我的', 'mine', accent),
        ],
      ),
    );
  }

  Widget _tab(IconData icon, String label, String key, Accent accent) {
    final on = active == key;
    final color = on ? C.strong : C.text3;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => app.switchTab(key),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 24, color: color),
            const SizedBox(height: 4),
            Text(label, style: ts(10.5, color: color)),
          ],
        ),
      ),
    );
  }
}
