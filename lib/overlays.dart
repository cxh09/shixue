import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:shimmer/shimmer.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import 'backup_bt.dart';
import 'backup_qr.dart';
import 'device_type_sheet.dart';
import 'engine.dart';
import 'feedback_page.dart';
import 'help_feedback.dart';
import 'models.dart';
import 'pricing.dart';
import 'manual.dart';
import 'moyu_intro.dart';
import 'moyu_page.dart';
import 'state.dart';
import 'dev.dart';
import 'responsive.dart';
import 'scan.dart';
import 'storage_info.dart';
import 'tabs/daily.dart';
import 'theme.dart';
import 'web_tool_page.dart';
import 'widgets.dart';

/* ============================================================
 * 左侧任务抽屉（全高面板：搜索 + 对话/任务记录列表 + 底部用户条）
 * 动画参考系统侧滑返回式平移：
 *  - 面板由手指「划出来」：左半区右滑时面板、主页面位移、蒙层全部跟手实时变化
 *  - 松手后按位置 / 速度吸附开合；点菜单按钮或点右侧遮罩时走补间动画
 *  - 主页面与面板 1:1 同速平移：面板右缘与页面左缘始终贴合、零间隙，
 *    页面整体被推向右并裁出屏幕右侧（不再有叠压/视差）
 *  - 页面盖一层随进度出现的淡蒙层（深色为白色提亮，浅色为黑色压暗）
 * ============================================================ */
const Duration kDrawerOpenDur = Duration(milliseconds: 480);
const Duration kDrawerCloseDur = Duration(milliseconds: 280);

/// 打开曲线：起步快、尾巴长，落位柔和（无过冲）
const Cubic kDrawerOpenCurve = Cubic(0.18, 0.88, 0.26, 1.0);

/// 关闭曲线：先快后慢收回（起步利落、落位柔和）
const Cubic kDrawerCloseCurve = Cubic(0.215, 0.61, 0.355, 1.0);

/// 抽屉面板宽度：屏宽的 84%，上限 340
double drawerPanelWidth(double screenW) => math.min(340.0, screenW * 0.84);

/// 主页面被推开的位移 / 面板宽度：1 = 与面板完全同速平移（面板右缘贴合页面左缘）
const double kDrawerPageShiftRatio = 1.0;

/// 0~1 线性进度（0 关闭 → 1 打开）→ 按方向缓动的进度
double easeDrawer(double t, {bool closing = false}) {
  final x = t.clamp(0.0, 1.0).toDouble();
  if (closing) return 1.0 - kDrawerCloseCurve.transform(1.0 - x);
  return kDrawerOpenCurve.transform(x);
}

class DrawerOverlay extends StatefulWidget {
  final AppState app;

  /// 抽屉进度（0 关闭 ~ 1 打开），由 Shell 统一持有：
  /// 同一控制器同时驱动面板位移与主页面平移（1:1 同速），拖动时天然同帧同步
  final Animation<double> anim;

  const DrawerOverlay(this.app, this.anim, {Key? key}) : super(key: key);

  @override
  State<DrawerOverlay> createState() => _DrawerOverlayState();
}

class _DrawerOverlayState extends State<DrawerOverlay> {
  final TextEditingController _searchCtrl = ImeTextController();
  String _query = '';
  String _sig = '';

  AppState get app => widget.app;

  /// 抽屉只在打开状态下关心内容变化；流式输出等高频通知不应让列表反复重建
  String _sigOf() {
    final b = StringBuffer()
      ..write(app.drawerOpen)
      ..write('|')
      ..write(app.tab)
      ..write('|')
      ..write(_query)
      ..write('|')
      ..write(app.accent.hex.value)
      ..write('|')
      ..write(C.dark)
      ..write('|')
      ..write(app.settings.imeEnabled)
      ..write('|')
      ..write(app.currentAskId)
      ..write('|')
      ..write(app.currentId);
    for (final s in app.askSessionList) {
      b
        ..write(s.id)
        ..write(':')
        // 置顶状态必须计入签名：当前会话置顶/取消置顶时排序不变，
        // 若签名里没有它，抽屉会判定「内容没变」而不重建，列表里的
        // 小图钉与排序就不会立刻更新。
        ..write(s.pinned ? 'p' : '-')
        ..write(':')
        ..write(s.title.hashCode)
        ..write(':')
        ..write(s.preview.hashCode)
        ..write(',');
    }
    b.write('|');
    for (final h in app.history) {
      b
        ..write(h.id)
        ..write(':')
        ..write(h.kind)
        ..write(':')
        ..write(h.title.hashCode)
        ..write(',');
    }
    return b.toString();
  }

  void _onApp() {
    if (!mounted) return;
    if (!app.drawerOpen && widget.anim.value <= 0) {
      // 抽屉关闭时不扫描会话/记录列表，等打开时再计算
      _sig = '';
      return;
    }
    final next = _sigOf();
    if (next == _sig) return;
    _sig = next;
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.anim.addListener(_onAnimTick);
    widget.app.addListener(_onApp);
  }

  @override
  void didUpdateWidget(covariant DrawerOverlay old) {
    super.didUpdateWidget(old);
    if (old.anim != widget.anim) {
      old.anim.removeListener(_onAnimTick);
      widget.anim.addListener(_onAnimTick);
    }
    if (!identical(old.app, widget.app)) {
      old.app.removeListener(_onApp);
      widget.app.addListener(_onApp);
      _sig = _sigOf();
    }
  }

  /// 完全收回后清空搜索词，下次打开是干净状态
  void _onAnimTick() {
    if (widget.anim.value <= 0.001 &&
        (_query.isNotEmpty || _searchCtrl.text.isNotEmpty)) {
      _searchCtrl.clear();
      if (mounted) setState(() => _query = '');
    }
  }

  @override
  void dispose() {
    widget.app.removeListener(_onApp);
    widget.anim.removeListener(_onAnimTick);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _close() {
    FocusManager.instance.primaryFocus?.unfocus();
    app.drawerOpen = false;
    app.touch();
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() => _query = '');
  }

  /// 长按会话弹出浮动操作菜单：置顶 / 取消置顶、重命名、删除会话
  Future<void> _showAskSessionActions(AskSession s, Offset globalPos) async {
    final action = await showFloatingMenu(context, globalPos, [
      FloatingMenuItem(
        id: 'pin',
        key: ValueKey('ask-session-pin-${s.id}'),
        label: s.pinned ? '取消置顶' : '置顶',
        icon: s.pinned ? LucideIcons.pinOff : LucideIcons.pin,
      ),
      FloatingMenuItem(
        id: 'rename',
        key: ValueKey('ask-session-rename-${s.id}'),
        label: '重命名',
        icon: LucideIcons.pencil,
      ),
      FloatingMenuItem(
        id: 'delete',
        key: ValueKey('ask-session-del-${s.id}'),
        label: '删除会话',
        icon: LucideIcons.trash2,
        danger: true,
      ),
    ], menuKey: const ValueKey('drawer-action-menu'));
    if (!mounted || action == null) return;
    if (action == 'pin') {
      app.toggleAskSessionPin(s.id);
      return;
    }
    if (action == 'rename') {
      await _showRenameAskDialog(s);
      return;
    }
    if (action != 'delete') return;
    final ok = await showAppConfirm(
      context,
      title: '删除会话？',
      message: '「${s.title}」中的对话将被删除，且无法恢复。',
      confirmLabel: '删除',
    );
    if (ok) app.deleteAskSession(s.id);
  }

  Future<void> _showRenameAskDialog(AskSession s) async {
    final res = await trackModalRoute(
      Navigator.of(context),
      showGeneralDialog<String>(
        context: context,
        barrierDismissible: true,
        barrierLabel: '重命名会话',
        barrierColor: const Color(0x80000000),
        transitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (ctx, a1, a2) =>
            _RenameSessionDialog(initial: s.title, accent: app.accent.hex),
      ),
    );
    if (!mounted || res == null) return;
    app.renameAskSession(s.id, res);
  }

  /// 长按批改记录弹出操作面板
  Future<void> _showHistoryActions(HistoryEntry h) async {
    final action = await _showActionSheet(
      title: historyLabel(h),
      actionKey: ValueKey('history-del-${h.id}'),
      actionIcon: LucideIcons.trash2,
      actionLabel: '删除记录',
    );
    if (!mounted || action != 'delete') return;
    final ok = await showAppConfirm(
      context,
      title: '删除记录？',
      message: '「${historyLabel(h)}」将从批改记录中移除，且无法恢复。',
      confirmLabel: '删除',
    );
    if (ok) app.deleteHistory(h.id);
  }

  Future<String?> _showActionSheet({
    required String title,
    required Key actionKey,
    required IconData actionIcon,
    required String actionLabel,
  }) {
    return trackModalRoute(
      Navigator.of(context),
      showModalBottomSheet<String>(
        context: context,
        backgroundColor: C.sheetBg,
        barrierColor: const Color(0x80000000),
        elevation: 0,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        clipBehavior: Clip.antiAlias,
        builder: (ctx) => _DrawerActionSheet(
          title: title,
          actionKey: actionKey,
          actionIcon: actionIcon,
          actionLabel: actionLabel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!app.drawerOpen && widget.anim.value <= 0)
      return const SizedBox.shrink();
    _sig = _sigOf();
    final size = MediaQuery.of(context).size;
    final panelW = drawerPanelWidth(size.width);
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final accent = app.accent;
    final q = _query.trim().toLowerCase();
    final searching = q.isNotEmpty;
    // 抽屉内容随所在 Tab 变化：答疑显示会话列表，批改显示批改记录
    final isAsk = app.tab == 'ask';
    final history = searching
        ? app.history
              .where(
                (h) =>
                    h.title.toLowerCase().contains(q) ||
                    historyLabel(h).toLowerCase().contains(q),
              )
              .toList()
        : app.history;
    // 同一列里分成「置顶」「最近」两段，不是切换筛选；
    // 搜索时不做分组，直接列出全部匹配会话。
    final sessions = searching
        ? app.askSessionList.where((s) => s.matches(q)).toList()
        : app.askSessionList;
    final pinnedSessions = sessions.where((s) => s.pinned).toList();
    final recentSessions = sessions.where((s) => !s.pinned).toList();
    const sectionTitle = '批改记录';
    final badgeCount = history.length;

    Widget askRow(AskSession s) => _NavRow(
      key: ValueKey('ask-session-${s.id}'),
      label: s.title,
      sub: s.preview,
      active: s.id == app.currentAskId && app.tab == 'ask',
      pinned: s.pinned,
      busy: app.isAskRunning(s.id),
      onTap: () {
        _searchCtrl.clear();
        setState(() => _query = '');
        app.openAskSession(s.id);
      },
      onLongPressAt: (pos) => _showAskSessionActions(s, pos),
    );

    final panel = Container(
      key: const ValueKey('drawer-panel'),
      width: panelW,
      decoration: BoxDecoration(color: C.drawerBg),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(14, topInset + 10, 14, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  /* 搜索栏 */
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 42,
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          decoration: BoxDecoration(
                            color: C.fill,
                            borderRadius: BorderRadius.circular(21),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                LucideIcons.search,
                                size: 20,
                                color: C.text3,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: TextField(
                                  controller: _searchCtrl,
                                  readOnly: app.settings.imeEnabled,
                                  keyboardType: app.settings.imeEnabled
                                      ? TextInputType.none
                                      : null,
                                  showCursor: app.settings.imeEnabled
                                      ? true
                                      : null,
                                  contextMenuBuilder: app.settings.imeEnabled
                                      ? (context, state) =>
                                            const SizedBox.shrink()
                                      : null,
                                  onChanged: (v) => setState(() => _query = v),
                                  onTapOutside: (_) => FocusManager
                                      .instance
                                      .primaryFocus
                                      ?.unfocus(),
                                  style: ts(14.5, color: C.text),
                                  cursorColor: accent.hex,
                                  cursorHeight: 18,
                                  textAlignVertical: TextAlignVertical.center,
                                  maxLines: 1,
                                  textInputAction: TextInputAction.search,
                                  decoration: InputDecoration(
                                    isCollapsed: true,
                                    border: InputBorder.none,
                                    hintText: isAsk ? '搜索会话' : '搜索任务或题目',
                                    hintStyle: ts(14.5, color: C.text3),
                                  ),
                                ),
                              ),
                              if (_query.isNotEmpty)
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _clearSearch,
                                  child: Icon(
                                    LucideIcons.circleX,
                                    size: 17,
                                    color: C.text3,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      // 答疑模式：搜索框右侧圆形「+」新对话按钮，替代原来的大胶囊按钮
                      if (isAsk) ...[
                        const SizedBox(width: 8),
                        _NewSessionButton(
                          onTap: () {
                            FocusManager.instance.primaryFocus?.unfocus();
                            _searchCtrl.clear();
                            setState(() => _query = '');
                            app.newAskSession();
                            app.drawerOpen = false;
                            app.touch();
                          },
                        ),
                      ],
                    ],
                  ),

                  if (!searching && isAsk) ...[
                    const SizedBox(height: 12),
                    // 置顶分区：与「最近」同列排布
                    _SecLabel(
                      '置顶',
                      key: const ValueKey('drawer-section-pinned'),
                      badge: pinnedSessions.isEmpty
                          ? null
                          : '${pinnedSessions.length}',
                    ),
                    if (pinnedSessions.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                        child: Text('长按会话可置顶', style: ts(11.5, color: C.faint)),
                      )
                    else
                      for (final s in pinnedSessions) askRow(s),
                    const SizedBox(height: 10),
                    // 最近分区：未置顶的会话按时间倒序排列
                    _SecLabel(
                      '最近',
                      key: const ValueKey('drawer-section-recent'),
                      badge: recentSessions.isEmpty
                          ? null
                          : '${recentSessions.length}',
                    ),
                    if (recentSessions.isEmpty && sessions.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: Column(
                            children: [
                              Icon(
                                LucideIcons.messageCircle,
                                size: 34,
                                color: C.faint,
                              ),
                              const SizedBox(height: 10),
                              Text('暂无会话', style: ts(13.5, color: C.text3)),
                              const SizedBox(height: 4),
                              Text(
                                '在答疑中提问后将显示在这里',
                                style: ts(11.5, color: C.faint),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      for (final s in recentSessions) askRow(s),
                  ] else ...[
                    if (!searching) ...[
                      SizedBox(height: isAsk ? 12 : 14),
                      _SecLabel(
                        sectionTitle,
                        badge: badgeCount == 0 ? null : '$badgeCount',
                      ),
                    ],
                    if (searching &&
                        (isAsk ? sessions.isEmpty : history.isEmpty))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: Column(
                            children: [
                              Icon(
                                LucideIcons.searchX,
                                size: 34,
                                color: C.faint,
                              ),
                              const SizedBox(height: 10),
                              Text('未找到相关记录', style: ts(13.5, color: C.text3)),
                            ],
                          ),
                        ),
                      ),
                    if (isAsk)
                      for (final s in sessions) askRow(s)
                    else
                      for (final h in history)
                        _NavRow(
                          key: ValueKey('history-item-${h.id}'),
                          label: historyLabel(h),
                          active:
                              app.currentId == h.id &&
                              app.correctView != 'idle' &&
                              app.tab == 'correct',
                          onTap: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                            app.openHistoryItem(h);
                          },
                          onLongPress: () => _showHistoryActions(h),
                        ),
                  ],
                ],
              ),
            ),
          ),
          /* 底部用户条（固定，不随列表滚动） */
          Container(
            padding: EdgeInsets.fromLTRB(14, 8, 6, 8 + bottomInset),
            decoration: BoxDecoration(
              color: C.drawerBg,
              border: Border(top: BorderSide(color: C.line)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => app.openSheet('profile'),
                    child: Row(
                      children: [
                        ProfileAvatar(
                          avatar: app.profile.avatar,
                          initial: app.profile.avatarChar,
                          size: 30,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            app.profile.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ts(
                              14.5,
                              w: FontWeight.w600,
                              color: C.strong,
                            ),
                          ),
                        ),
                        Icon(LucideIcons.chevronUp, size: 16, color: C.text3),
                        const SizedBox(width: 6),
                      ],
                    ),
                  ),
                ),
                _IconTap(
                  icon: app.isDark ? LucideIcons.sun : LucideIcons.moon,
                  tooltip: app.isDark ? '切换浅色' : '切换深色',
                  onTap: () => app.setTheme(app.isDark ? 'light' : 'dark'),
                ),
                _IconTap(
                  key: const ValueKey('drawer-scan'),
                  icon: LucideIcons.scanLine,
                  tooltip: '扫码',
                  onTap: app.openScan,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return Positioned.fill(
      child: AnimatedBuilder(
        animation: widget.anim,
        child: panel,
        builder: (context, child) {
          final v = widget.anim.value.clamp(0.0, 1.0);
          if (!app.drawerOpen && v <= 0) return const SizedBox.shrink();
          // 页面蒙层：深色底用淡白提亮（豆包同款“雾面”退后感），浅色底用淡黑压暗
          final wash = (app.isDark ? Colors.white : Colors.black).withOpacity(
            (app.isDark ? 0.12 : 0.10) * v,
          );
          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                  child: ColoredBox(color: wash),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: panelW,
                child: Transform.translate(
                  offset: Offset(-(1 - v) * panelW, 0),
                  child: Stack(
                    children: [
                      // 面板投影：模糊半径固定、透明度走合成层。
                      // 拖动时进度 v 每帧变化，若阴影颜色随 v 重建 Decoration，
                      // 每帧都要重绘 50px 高斯模糊（最贵的光栅操作之一）；
                      // 改为常量阴影 + RepaintBoundary 缓存后，拖动期间只更新
                      // OpacityLayer 的 alpha，模糊只渲染一次。
                      Positioned.fill(
                        child: Opacity(
                          opacity: v,
                          child: RepaintBoundary(
                            child: const DecoratedBox(
                              decoration: BoxDecoration(
                                boxShadow: [
                                  BoxShadow(
                                    color: Color.fromRGBO(0, 0, 0, 0.5),
                                    blurRadius: 50,
                                    offset: Offset(24, 0),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      child!,
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  final String label;
  final String? sub;
  final bool active;

  /// 置顶会话在标题前显示小图钉
  final bool pinned;

  /// 当前会话正在生成回复：右侧显示一个小转圈（参考任务列表进行中状态）
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// 需要按触点位置弹出浮动菜单时使用（与 onLongPress 二选一）
  final void Function(Offset globalPosition)? onLongPressAt;

  const _NavRow({
    Key? key,
    required this.label,
    required this.active,
    required this.onTap,
    this.sub,
    this.pinned = false,
    this.busy = false,
    this.onLongPress,
    this.onLongPressAt,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
    final hasSub = sub != null && sub!.isNotEmpty;
    final titleStyle = ts(
      15,
      w: active ? FontWeight.w700 : FontWeight.w600,
      color: active ? C.strong : C.body,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPressAt == null ? onLongPress : null,
      onLongPressStart: onLongPressAt == null
          ? null
          : (d) => onLongPressAt!(d.globalPosition),
      onSecondaryTap: onLongPress,
      onSecondaryTapDown: onLongPressAt == null
          ? null
          : (d) => onLongPressAt!(d.globalPosition),
      child: Container(
        height: hasSub ? 62 : 50,
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active ? C.fill2 : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (pinned) ...[
                        Icon(LucideIcons.pin, size: 13, color: C.text3),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: titleStyle,
                        ),
                      ),
                    ],
                  ),
                  if (hasSub) ...[
                    const SizedBox(height: 3),
                    Text(
                      sub!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(12.5, color: C.text3),
                    ),
                  ],
                ],
              ),
            ),
            if (busy) ...[
              const SizedBox(width: 8),
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  valueColor: AlwaysStoppedAnimation<Color>(accent.hex),
                  backgroundColor: C.hairline,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 搜索框右侧的圆形「+」新建会话按钮
class _NewSessionButton extends StatelessWidget {
  final VoidCallback onTap;
  const _NewSessionButton({Key? key, required this.onTap}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '新建会话',
      child: Semantics(
        button: true,
        label: '新建会话',
        child: GestureDetector(
          key: const ValueKey('drawer-new-session'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: C.card,
              shape: BoxShape.circle,
              border: Border.all(color: C.line),
            ),
            child: Center(
              child: Icon(LucideIcons.plus, size: 22, color: C.strong),
            ),
          ),
        ),
      ),
    );
  }
}

/// 重命名会话弹窗：自行持有输入控制器，避免在弹窗退场动画期间提前 dispose
class _RenameSessionDialog extends StatefulWidget {
  final String initial;
  final Color accent;
  const _RenameSessionDialog({
    Key? key,
    required this.initial,
    required this.accent,
  }) : super(key: key);

  @override
  State<_RenameSessionDialog> createState() => _RenameSessionDialogState();
}

class _RenameSessionDialogState extends State<_RenameSessionDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // 内置键盘在 ImeHost 里直接压缩路由可用高度（c.maxHeight 变小），
        // 系统键盘则通过 MediaQuery.viewInsets.bottom 体现；两者取较大值作为
        // 底部遮挡高度，得到键盘上方真正的可见高度。
        final screenH = mq.size.height;
        final hiddenByParent = (screenH - constraints.maxHeight)
            .clamp(0.0, screenH)
            .toDouble();
        final bottomCover = math.max(mq.viewInsets.bottom, hiddenByParent);
        // 不设置人为最小高度：横屏小高度弹键盘时可见区可能不足 260，
        // 否则会把弹窗中心压进键盘区域；高度不足时内部改为可滚动。
        final visibleH = math.max(0.0, screenH - bottomCover);
        // 真居中：按键盘上方可见区域正中心（键盘收起时即屏幕正中心）
        return Align(
          alignment: Alignment.topCenter,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            height: visibleH,
            width: double.infinity,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Material(
                key: const ValueKey('ask-rename-dialog-card'),
                color: C.card,
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '重命名会话',
                          style: ts(17, w: FontWeight.w700, color: C.strong),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: const ValueKey('ask-rename-input'),
                          controller: _ctrl,
                          autofocus: true,
                          maxLength: 30,
                          style: ts(15, color: C.text),
                          decoration: InputDecoration(
                            hintText: '输入会话名称',
                            hintStyle: ts(15, color: C.text3),
                            counterText: '',
                            filled: true,
                            fillColor: C.field,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: C.line),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: C.line),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: widget.accent),
                            ),
                          ),
                          onSubmitted: (v) => Navigator.of(context).pop(v),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              key: const ValueKey('ask-rename-cancel'),
                              onPressed: () => Navigator.of(context).pop(),
                              child: Text('取消', style: ts(14, color: C.text2)),
                            ),
                            const SizedBox(width: 4),
                            TextButton(
                              key: const ValueKey('ask-rename-ok'),
                              onPressed: () =>
                                  Navigator.of(context).pop(_ctrl.text),
                              child: Text(
                                '确定',
                                style: ts(
                                  14,
                                  w: FontWeight.w600,
                                  color: widget.accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 长按会话 / 批改记录后弹出的操作面板
class _DrawerActionSheet extends StatelessWidget {
  final String title;
  final Key actionKey;
  final IconData actionIcon;
  final String actionLabel;

  const _DrawerActionSheet({
    Key? key,
    required this.title,
    required this.actionKey,
    required this.actionIcon,
    required this.actionLabel,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: C.line2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ts(15.5, w: FontWeight.w700, color: C.strong),
              ),
            ),
            const SizedBox(height: 12),
            GestureDetector(
              key: actionKey,
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop('delete'),
              child: Container(
                height: 52,
                decoration: BoxDecoration(
                  color: C.fill,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(actionIcon, size: 18, color: C.red),
                    const SizedBox(width: 8),
                    Text(
                      actionLabel,
                      style: ts(15, w: FontWeight.w600, color: C.red),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            GestureDetector(
              key: const ValueKey('session-action-cancel'),
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
              child: Container(
                height: 48,
                alignment: Alignment.center,
                child: Text('取消', style: ts(14.5, color: C.text2)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SecLabel extends StatelessWidget {
  final String text;
  final String? badge;
  const _SecLabel(this.text, {Key? key, this.badge}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Row(
        children: [
          Text(
            text,
            style: ts(13, w: FontWeight.w600, color: C.text3),
          ),
          const SizedBox(width: 1),
          Icon(LucideIcons.chevronDown, size: 14, color: C.text3),
          const Spacer(),
          if (badge != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(
                color: C.fill2,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(badge!, style: ts(11, color: C.text3)),
            ),
        ],
      ),
    );
  }
}

class _IconTap extends StatelessWidget {
  final IconData icon;
  final String? tooltip;
  final VoidCallback onTap;
  const _IconTap({
    Key? key,
    required this.icon,
    required this.onTap,
    this.tooltip,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final btn = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Icon(icon, size: 23, color: C.text),
      ),
    );
    if (tooltip == null) return btn;
    return Tooltip(message: tooltip!, child: btn);
  }
}

String historyLabel(HistoryEntry h) {
  if (h.kind == 'exam') return '整卷 · ${shortStem(h.title, 12)}';
  return '单题 · ${shortStem(h.title, 12)}';
}

/* ============================================================
 * 设置类页面（独立路由页面，不再使用底部弹层）
 * ============================================================ */
const Map<String, String> kSheetTitles = {
  'ime': '输入法',
  'memory': '记忆',
  'settings': '模型接入',
  'products': '全部产物',
  'appearance': '外观选项',
  'data': '储存空间',
  'device': '设备检测',
  'profile': '个人资料',
  'help': '帮助与反馈',
  'about': '关于软件',
  'moyu': '摸鱼一刻',
  'moyuIntro': '云游二高',
  'dev': '开发者选项',
  'devLogs': '请求日志',
  'devLog': '请求详情',
  'devMsg': '消息调试',
  'msgCost': '本次消耗',
  'tokenPrice': 'Token 单价',
  'scan': '扫一扫',
  'feedback': '反馈与建议',
  'manual': '使用说明',
  'deviceType': '设备类型',
};

class SheetPage extends StatelessWidget {
  final AppState app;
  final String name;
  const SheetPage(this.app, this.name, {Key? key}) : super(key: key);

  Widget _body() {
    switch (name) {
      case 'ime':
        return _ImeSheet(app);
      case 'settings':
        return _SettingsSheet(app);
      case 'products':
        return _ProductsSheet(app);
      case 'appearance':
        return _AppearanceSheet(app);
      case 'data':
        return _DataSheet(app);
      case 'device':
        return _DeviceSheet(app);
      case 'profile':
        return _ProfileSheet(app);
      case 'help':
        return HelpFeedbackSheet(app);
      case 'feedback':
        return FeedbackSheet(app);
      case 'deviceType':
        return DeviceTypeSheet(app);
      case 'about':
        return AboutSheet(app);
      case 'dev':
        return DevSheet(app);
      case 'devLogs':
        return DevLogsSheet(app);
      case 'devLog':
        return DevLogDetailSheet(app);
      case 'devMsg':
        return DevMessageSheet(app);
      case 'msgCost':
        return _MsgCostSheet(app);
      case 'tokenPrice':
        return _TokenPriceSheet(app);
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    // 设置类子页面：订阅全局状态，保证页面内开关/选项修改后即时刷新
    final app = AppScope.of(context);
    if (name == 'scan') return ScanPage(app);
    if (name == 'moyuIntro') return MoyuIntroPage(app);
    if (name == 'moyu') return MoyuPage(app);
    if (name == 'manual') {
      return Material(
        color: C.bg,
        child: SafeArea(
          child: MaxWidthFrame(
            maxWidth: kSheetMaxWidth,
            child: Column(
              children: [
                MHead(
                  left: RoundBtn(
                    icon: LucideIcons.chevronLeft,
                    tooltip: '返回',
                    onTap: app.goBack,
                  ),
                  title: '使用说明',
                ),
                Expanded(child: ManualSheet(app)),
              ],
            ),
          ),
        ),
      );
    }
    if (name == 'memory') {
      return Material(
        color: C.bg,
        child: SafeArea(
          child: MaxWidthFrame(
            maxWidth: 760,
            child: Column(
              children: [
                MHead(
                  left: RoundBtn(
                    icon: LucideIcons.chevronLeft,
                    tooltip: '返回',
                    onTap: app.goBack,
                  ),
                  title: '记忆',
                ),
                Expanded(child: MemoryPane(app: app)),
              ],
            ),
          ),
        ),
      );
    }
    return Material(
      color: C.bg,
      child: SafeArea(
        child: MaxWidthFrame(
          maxWidth: kSheetMaxWidth,
          child: Column(
            children: [
              MHead(
                left: RoundBtn(
                  icon: LucideIcons.chevronLeft,
                  tooltip: '返回',
                  onTap: app.goBack,
                ),
                title: kSheetTitles[name] ?? '',
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: PageStorageKey<String>('sheet-scroll-$name'),
                  keyboardDismissBehavior:
                      isDesktopPlatform(Theme.of(context).platform)
                      ? ScrollViewKeyboardDismissBehavior.manual
                      : ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [_body(), const SizedBox(height: 4)],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「输入法」独立设置页：第一段「键盘来源」，第二段「输入方式」。
class _ImeSheet extends StatelessWidget {
  final AppState app;
  const _ImeSheet(this.app, {Key? key}) : super(key: key);

  Widget _option(
    BuildContext context, {
    required ValueKey<String> optionKey,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool selected,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    final accent = AppScope.read(context).accent;
    final fg = enabled ? (selected ? accent.hex : C.text) : C.faint;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: title,
      child: GestureDetector(
        key: optionKey,
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Icon(
                icon,
                size: 21,
                color: enabled ? (selected ? accent.hex : C.body) : C.faint,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: ts(15.5, w: FontWeight.w600, color: fg),
                    ),
                    const SizedBox(height: 2),
                    Text(subtitle, style: ts(11.5, color: C.text3)),
                  ],
                ),
              ),
              if (selected)
                Icon(LucideIcons.check, size: 19, color: accent.hex),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = AppScope.of(context);
    final builtin = a.settings.imeEnabled;
    final t9 = a.settings.imeLayout == 't9';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('键盘来源'),
        CardBox(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _option(
                context,
                optionKey: const ValueKey('ime-opt-system'),
                icon: LucideIcons.smartphone,
                title: '系统键盘',
                subtitle: '使用手机自带输入法',
                selected: !builtin,
                enabled: true,
                onTap: () => a.setImeEnabled(false),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              _option(
                context,
                optionKey: const ValueKey('ime-opt-builtin'),
                icon: LucideIcons.keyboard,
                title: '内置输入法',
                subtitle: '应用内自绘拼音键盘，支持全拼与九键',
                selected: builtin,
                enabled: true,
                onTap: () => a.setImeEnabled(true),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const SectionTitle('输入方式'),
        CardBox(
          key: const ValueKey('ime-mode-row'),
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _option(
                context,
                optionKey: const ValueKey('ime-mode-qwerty'),
                icon: LucideIcons.keyboard,
                title: '全拼',
                subtitle: '26 键标准 QWERTY 布局',
                selected: !t9,
                enabled: builtin,
                onTap: () => a.setImeLayout('qwerty'),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              _option(
                context,
                optionKey: const ValueKey('ime-mode-t9'),
                icon: LucideIcons.grid3x3,
                title: '九键',
                subtitle: '9 键 T9 数字布局',
                selected: t9,
                enabled: builtin,
                onTap: () => a.setImeLayout('t9'),
              ),
            ],
          ),
        ),
        if (!builtin)
          Padding(
            padding: const EdgeInsets.only(top: 10, left: 2),
            child: Text('切换到「内置输入法」后可选择输入方式', style: ts(11.5, color: C.text3)),
          ),
      ],
    );
  }
}

class _Field extends StatelessWidget {
  final String label;
  final Widget child;
  const _Field(this.label, this.child, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              label,
              style: ts(12.5, w: FontWeight.w600, color: C.soft),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

/* ---------- 模型接入 ---------- */

/// 模型接入三步步骤条：① 填入信息 → ② 测试接口 → ③ 选模型并保存。
/// 仅作流程引导，不强制顺序；已完成的步骤高亮打勾，当前步骤用强调色标出。
class _SetupSteps extends StatelessWidget {
  final bool filled; // ① 已填 Base URL 与 API Key
  final bool tested; // ② 测试连接成功
  final bool picked; // ③ 已选/填写模型
  final Accent accent;
  const _SetupSteps({
    Key? key,
    required this.filled,
    required this.tested,
    required this.picked,
    required this.accent,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final items = [
      ('1', '填入信息', filled),
      ('2', '测试接口', tested),
      ('3', '选模型保存', picked),
    ];
    // 当前所处步骤：第一个尚未完成的步骤
    final active = !filled
        ? 0
        : !tested
        ? 1
        : 2;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: C.fill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.lineSoft),
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            Expanded(
              child: _stepItem(
                items[i].$1,
                items[i].$2,
                done: items[i].$3,
                current: i == active && !items[i].$3,
                accent: accent,
              ),
            ),
            if (i < items.length - 1)
              Container(
                width: 18,
                height: 1,
                color: items[i].$3 ? accent.a(0.55) : C.line,
              ),
          ],
        ],
      ),
    );
  }

  Widget _stepItem(
    String num,
    String label, {
    required bool done,
    required bool current,
    required Accent accent,
  }) {
    final col = done || current ? accent.hex : C.text3;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: done ? accent.a(0.18) : (current ? accent.a(0.1) : C.fill2),
            border: Border.all(color: done || current ? accent.a(0.6) : C.line),
          ),
          child: done
              ? Icon(LucideIcons.check, size: 13, color: accent.hex)
              : Text(
                  num,
                  style: ts(11, w: FontWeight.w700, color: col),
                ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          textAlign: TextAlign.center,
          style: ts(10.5, w: FontWeight.w600, color: col),
        ),
      ],
    );
  }
}

class _SettingsSheet extends StatefulWidget {
  final AppState app;
  const _SettingsSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  final _llmBase = ImeTextController();
  final _llmKey = ImeTextController();
  final _llmModel = ImeTextController();
  final _llmVision = ImeTextController();
  bool _inited = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final draft = app.settingsDraft;
    if (!_inited) {
      _inited = true;
      _llmBase.text = draft.llmBaseUrl;
      _llmKey.text = draft.llmKey;
      _llmModel.text = draft.llmModel;
      _llmVision.text = draft.llmVisionModel;
      // 编辑期间只写入草稿，返回不生效；只有「保存设置」才写入正式配置
      _llmBase.addListener(() {
        if (app.settingsDraft.llmBaseUrl != _llmBase.text)
          app.settingsDraft.llmBaseUrl = _llmBase.text;
      });
      _llmKey.addListener(() {
        if (app.settingsDraft.llmKey != _llmKey.text)
          app.settingsDraft.llmKey = _llmKey.text;
      });
      _llmModel.addListener(() {
        if (app.settingsDraft.llmModel != _llmModel.text)
          app.settingsDraft.llmModel = _llmModel.text;
      });
      _llmVision.addListener(() {
        if (app.settingsDraft.llmVisionModel != _llmVision.text)
          app.settingsDraft.llmVisionModel = _llmVision.text;
      });
    } else {
      _sync(_llmBase, draft.llmBaseUrl);
      _sync(_llmKey, draft.llmKey);
      _sync(_llmModel, draft.llmModel);
      _sync(_llmVision, draft.llmVisionModel);
    }
  }

  void _sync(TextEditingController c, String v) {
    if (c.text != v) {
      c.value = TextEditingValue(
        text: v,
        selection: TextSelection.collapsed(offset: v.length),
      );
    }
  }

  @override
  void dispose() {
    _llmBase.dispose();
    _llmKey.dispose();
    _llmModel.dispose();
    _llmVision.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    final s = app.settingsDraft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SetupSteps(
          filled: s.llmBaseUrl.trim().isNotEmpty && s.llmKey.trim().isNotEmpty,
          tested: app.llmTest.ok == true,
          picked: s.llmModel.trim().isNotEmpty,
          accent: accent,
        ),
        _Field(
          'API Base URL（兼容 OpenAI）',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MInput(controller: _llmBase, hint: 'https://api.deepseek.com/v1'),
              Padding(
                padding: const EdgeInsets.only(top: 7, left: 2, right: 2),
                child: Text(
                  '仅支持 https；本机回环地址（如 127.0.0.1）可用 http',
                  style: ts(11, color: C.text3, h: 1.5),
                ),
              ),
            ],
          ),
        ),
        _Field('API Key', MInput(controller: _llmKey, hint: 'sk-…')),
        _Field(
          '文本模型',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MInput(
                controller: _llmModel,
                hint:
                    'deepseek-flash / deepseek-chat / gpt-4o-mini / qwen-plus',
              ),
              if (app.llmTest.models.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 9),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: app.llmTest.models.take(8).map((id) {
                      final on = s.llmModel == id;
                      return RippleTap(
                        onTap: () => app.pickModel(id),
                        borderRadius: BorderRadius.circular(6),
                        color: on ? accent.a(0.1) : C.lineSoft,
                        side: BorderSide(
                          color: on ? accent.a(0.5) : Colors.transparent,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        child: Text(
                          id,
                          style: ts(
                            10.5,
                            w: FontWeight.w600,
                            color: on ? accent.hex : C.soft,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
            ],
          ),
        ),
        _Field(
          '视觉模型（选填）',
          MInput(
            controller: _llmVision,
            hint: '留空时默认使用文本模型识别图片，例如 gpt-4o-mini',
          ),
        ),
        _Field(
          '深度思考',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ButtonStrip(
                key: const ValueKey('llm-thinking'),
                options: const [MapEntry('关闭', 'off'), MapEntry('开启', 'on')],
                value: s.llmThinking ? 'on' : 'off',
                ripple: true,
                onChanged: (v) {
                  final on = v == 'on';
                  if (on != s.llmThinking) {
                    s.llmThinking = on;
                    app.touch();
                  }
                },
              ),
              Padding(
                padding: const EdgeInsets.only(top: 7, left: 2, right: 2),
                child: Text(
                  '开启后支持思考模式的模型（如 DeepSeek 的 deepseek-flash / deepseek-reasoner）会先推理再作答，答疑与讲题页可实时查看思考过程；关闭后直接作答，响应更快',
                  style: ts(11, color: C.text3, h: 1.5),
                ),
              ),
            ],
          ),
        ),
        _Field(
          '联网搜索',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ButtonStrip(
                key: const ValueKey('llm-web-search'),
                options: const [MapEntry('关闭', 'off'), MapEntry('开启', 'on')],
                value: s.llmWebSearch ? 'on' : 'off',
                ripple: true,
                onChanged: (v) {
                  final on = v == 'on';
                  if (on != s.llmWebSearch) {
                    s.llmWebSearch = on;
                    app.touch();
                  }
                },
              ),
              Padding(
                padding: const EdgeInsets.only(top: 7, left: 2, right: 2),
                child: Text(
                  '开启后模型可自动联网搜索并读取链接（DeepSeek 联网工具，需 DeepSeek 官方 API 与 deepseek-flash 模型）',
                  style: ts(11, color: C.text3, h: 1.5),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RippleTap(
                onTap: app.testLlm,
                borderRadius: BorderRadius.circular(12),
                color: accent.a(0.1),
                side: BorderSide(color: accent.a(0.45)),
                child: Container(
                  height: 42,
                  alignment: Alignment.center,
                  child: Text(
                    app.llmTest.loading ? '正在测试…' : '测试连接并拉取模型',
                    style: ts(13.5, w: FontWeight.w600, color: accent.hex),
                  ),
                ),
              ),
              if (app.llmTest.message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 2, right: 2),
                  child: Text(
                    app.llmTest.message,
                    style: ts(
                      12,
                      h: 1.6,
                      color: app.llmTest.ok == true
                          ? accent.soft
                          : (app.llmTest.ok == false ? C.redSoft : C.text2),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        CtaBtn(
          '保存设置',
          key: const ValueKey('save-settings-btn'),
          onTap: app.saveSettings,
        ),
      ],
    );
  }
}

/* ---------- 全部产物 ---------- */
class _ProductsSheet extends StatelessWidget {
  final AppState app;
  const _ProductsSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _artifact(
          icon: LucideIcons.fileText,
          colors: const [Color(0xFF8062FF), Color(0xFF5A3FE0)],
          title: '单题批改',
          sub: '分数 · 错因 · 相似题',
          onTap: () {
            app.closeSheet();
            app.goCorrect('single');
          },
        ),
        _artifact(
          icon: LucideIcons.clipboardList,
          colors: const [Color(0xFF538FFF), Color(0xFF2C63DB)],
          title: '整卷批改',
          sub: '总分 · 小题 · 错因一览',
          onTap: () {
            app.closeSheet();
            app.goCorrect('exam');
          },
        ),
        _artifact(
          icon: LucideIcons.calendarCheck,
          colors: const [Color(0xFF14D7A1), Color(0xFF079E78)],
          title: '每日一题',
          sub: '依据记忆记录推荐的 3 道题',
          onTap: () {
            app.closeSheet();
            app.dailySub = 'rec';
            app.switchTab('home');
          },
        ),
        SectionTitle('最近批改', sub: '${app.history.length} 条'),
        if (app.history.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 22),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: C.fill,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              '暂无批改记录，完成批改后将自动保存',
              textAlign: TextAlign.center,
              style: ts(12.5, color: C.text3, h: 1.7),
            ),
          )
        else
          for (final h in app.history.take(12))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Slidable(
                  key: ValueKey(h.id),
                  endActionPane: ActionPane(
                    motion: const BehindMotion(),
                    extentRatio: 0.24,
                    children: [
                      SlidableAction(
                        onPressed: (_) => app.deleteHistory(h.id),
                        backgroundColor: C.red,
                        foregroundColor: Colors.white,
                        icon: LucideIcons.trash2,
                        label: '删除',
                      ),
                    ],
                  ),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
                    decoration: BoxDecoration(
                      color: C.fill,
                      border: Border.all(color: C.lineSoft),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: RippleTap(
                            onTap: () => app.openHistoryItem(h),
                            borderRadius: BorderRadius.circular(12),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(10),
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: h.kind == 'single'
                                          ? const [
                                              Color(0xFF8062FF),
                                              Color(0xFF5A3FE0),
                                            ]
                                          : const [
                                              Color(0xFF538FFF),
                                              Color(0xFF2C63DB),
                                            ],
                                    ),
                                  ),
                                  child: Icon(
                                    h.kind == 'single'
                                        ? LucideIcons.fileText
                                        : LucideIcons.clipboardList,
                                    size: 18,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        h.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ts(
                                          14,
                                          w: FontWeight.w600,
                                          color: C.text,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${app.fmtTime(h.time)} · ${h.kind == 'single' ? '单题' : '整卷'}${h.originKind == null ? '' : ' · 来源：${h.originKind == 'similar'
                                                  ? '相似题'
                                                  : h.originKind == 'weak'
                                                  ? '薄弱点'
                                                  : '每日一题'}'} · ${reportScoreText(h.report)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ts(11, color: C.text2),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  LucideIcons.chevronRight,
                                  size: 16,
                                  color: C.text3,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }

  Widget _artifact({
    required IconData icon,
    required List<Color> colors,
    required String title,
    required String sub,
    required VoidCallback onTap,
  }) {
    return RippleTap(
      onTap: onTap,
      margin: const EdgeInsets.only(bottom: 8),
      borderRadius: BorderRadius.circular(18),
      color: C.card,
      side: BorderSide(color: C.lineSoft),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
            ),
            child: Icon(icon, size: 22, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: ts(15.5, w: FontWeight.w600, color: C.text),
                ),
                const SizedBox(height: 3),
                Text(sub, style: ts(12, color: C.text2)),
              ],
            ),
          ),
          Icon(LucideIcons.arrowUpRight, size: 18, color: C.text3),
        ],
      ),
    );
  }
}

/* ---------- 外观选项（显示模式 / 字体大小 / 软件内置字体，主题色固定青绿） ---------- */
class _AppearanceSheet extends StatelessWidget {
  final AppState app;
  const _AppearanceSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final s = app.settings;
    final scale = normalizeFontScale(s.fontScale);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('显示模式', sub: '选择深色、浅色或跟随系统'),
        Row(
          children: [
            Expanded(
              child: _ThemeOpt(
                key: const ValueKey('appearance-theme-dark'),
                label: '深色',
                icon: LucideIcons.moon,
                colors: const [Color(0xFF17171A), Color(0xFF2A2A30)],
                on: s.theme == 'dark',
                onTap: () => app.setTheme('dark'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _ThemeOpt(
                key: const ValueKey('appearance-theme-light'),
                label: '浅色',
                icon: LucideIcons.sun,
                colors: const [Color(0xFFF7F7F9), Color(0xFFFFFFFF)],
                on: s.theme == 'light',
                onTap: () => app.setTheme('light'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _ThemeOpt(
                key: const ValueKey('appearance-theme-system'),
                label: '跟随系统',
                icon: LucideIcons.monitor,
                colors: const [Color(0xFF3A3A3F), Color(0xFF9AA0AA)],
                on: s.theme == 'system',
                onTap: () => app.setTheme('system'),
              ),
            ),
          ],
        ),
        const SectionTitle('外观效果', sub: '毛玻璃与纯透明遮罩二选一，选中即生效'),
        CardBox(
          padding: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '顶栏与底栏的玻璃效果',
                  style: ts(12.5, w: FontWeight.w600, color: C.soft),
                ),
                const SizedBox(height: 10),
                ButtonStrip(
                  key: const ValueKey('glass-effect-switch'),
                  options: const [
                    MapEntry('纯透明遮罩', 'mask'),
                    MapEntry('毛玻璃效果', 'glass'),
                  ],
                  value: s.perfMode ? 'mask' : 'glass',
                  ripple: true,
                  // perfMode = true：跳过 BackdropFilter，仅用纯渐变半透明遮罩；
                  // perfMode = false：保留高斯模糊的毛玻璃效果。
                  onChanged: (v) => app.setPerfMode(v == 'mask'),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 9, left: 2, right: 2),
                  child: Text(
                    s.perfMode
                        ? '当前为纯透明遮罩：不做高斯模糊，更省性能，适合低端设备。'
                        : '当前为毛玻璃效果：对底栏、输入框等浮层做高斯模糊，更通透但更耗性能。',
                    key: const ValueKey('glass-effect-desc'),
                    style: ts(11.5, color: C.text3, h: 1.5),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SectionTitle('字体大小', sub: '调整界面文字大小，选中即生效'),
        CardBox(
          padding: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '文字大小',
                      style: ts(12.5, w: FontWeight.w600, color: C.soft),
                    ),
                    const Spacer(),
                    Text(
                      '当前：${fontScaleLabel(scale)}',
                      key: const ValueKey('font-scale-current'),
                      style: ts(
                        12.5,
                        w: FontWeight.w600,
                        color: Accent.byKey('green').hex,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ButtonStrip(
                  key: const ValueKey('font-scale-switch'),
                  options: [
                    for (final e in kFontScaleOptions)
                      MapEntry(e.key, e.value.toString()),
                  ],
                  value: scale.toString(),
                  ripple: true,
                  onChanged: (v) =>
                      app.setFontScale(double.tryParse(v) ?? kFontScaleDefault),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 9, left: 2, right: 2),
                  child: Text(
                    '字号只放大文字本身，不改变卡片、按钮等容器尺寸；系统字体缩放仍生效。',
                    style: ts(11.5, color: C.text3, h: 1.5),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SectionTitle('软件内置字体', sub: '选择应用文字使用的字体'),
        CardBox(
          padding: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '字体来源',
                  style: ts(12.5, w: FontWeight.w600, color: C.soft),
                ),
                const SizedBox(height: 10),
                ButtonStrip(
                  key: const ValueKey('builtin-font-switch'),
                  options: const [
                    MapEntry('系统字体', 'system'),
                    MapEntry('内置字体', 'builtin'),
                  ],
                  value: s.useBuiltinFont ? 'builtin' : 'system',
                  ripple: true,
                  onChanged: (v) => app.setUseBuiltinFont(v == 'builtin'),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 9, left: 2, right: 2),
                  child: Text(
                    '内置字体为 HarmonyOS Sans SC，随应用打包，离线可用。',
                    style: ts(11.5, color: C.text3, h: 1.5),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '内置字体首次切换即生效；如不想使用，可随时切回系统字体。',
          style: ts(11, color: C.text3, h: 1.5),
        ),
      ],
    );
  }
}

class _ThemeOpt extends StatelessWidget {
  final String label;
  final IconData icon;
  final List<Color> colors;
  final bool on;
  final VoidCallback onTap;
  const _ThemeOpt({
    Key? key,
    required this.label,
    required this.icon,
    required this.colors,
    required this.on,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent;
    return RippleTap(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      color: on ? accent.a(0.12) : C.fill,
      side: BorderSide(color: on ? accent.hex : Colors.transparent, width: 1.5),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 32,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: C.hairline),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: colors,
                  ),
                ),
                child: Center(
                  child: Icon(icon, size: 16, color: on ? accent.hex : C.text3),
                ),
              ),
              const Spacer(),
              if (on)
                Icon(LucideIcons.circleCheck, size: 19, color: accent.hex)
              else
                Icon(LucideIcons.circle, size: 19, color: C.faint),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            label,
            style: ts(
              14.5,
              w: FontWeight.w700,
              color: on ? accent.hex : C.text,
            ),
          ),
        ],
      ),
    );
  }
}

/* ---------- 储存空间 / 数据备份 ---------- */
class _DataSheet extends StatefulWidget {
  final AppState app;
  const _DataSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<_DataSheet> createState() => _DataSheetState();
}

class _DataSheetState extends State<_DataSheet> {
  BackupExportOptions _opts = BackupExportOptions.full;

  @override
  void initState() {
    super.initState();
    widget.app.refreshAutoBackupInfo();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final parts = app.storageParts();
    final total = parts.fold<int>(0, (sum, p) => sum + p.bytes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部：占用总览 + 全部清除
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 2, 0, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('拾学占用空间', style: ts(12.5, color: C.text3)),
                    const SizedBox(height: 4),
                    Text(
                      formatStorageBytes(total),
                      key: const ValueKey('storage-total'),
                      style: ts(
                        28,
                        w: FontWeight.w800,
                        color: C.strong,
                        h: 1.15,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              RippleTap(
                key: const ValueKey('storage-clear-all'),
                onTap: app.clearAllData,
                borderRadius: BorderRadius.circular(999),
                color: app.clearArmed ? const Color(0x1FFF5E57) : C.fill2,
                side: BorderSide(
                  color: app.clearArmed ? const Color(0x8CFF5E57) : C.lineSoft,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 9,
                ),
                child: Text(
                  app.clearArmed ? '再点一次确认' : '全部清除',
                  style: ts(
                    13,
                    w: FontWeight.w600,
                    color: app.clearArmed ? C.redSoft : C.text,
                  ),
                ),
              ),
            ],
          ),
        ),
        // 各分区占用
        CardBox(
          padding: EdgeInsets.zero,
          margin: const EdgeInsets.only(bottom: 10),
          child: Column(
            children: [
              for (var i = 0; i < parts.length; i++) ...[
                if (i > 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Divider1(),
                  ),
                _StoragePartRow(
                  part: parts[i],
                  armed: app.clearPartArmed == parts[i].id,
                  onClear: () => app.armOrClearPart(parts[i].id),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 16),
          child: Text(
            '以上为拾学 AI 保存在本机的全部数据，按实际 JSON 体积统计；清除只影响对应分区，操作不可撤销。',
            style: ts(11.5, color: C.text3, h: 1.55),
          ),
        ),

        // 数据备份：二维码传输为主，文件导入导出兜底
        const SectionTitle('数据备份'),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            '换机或重装前建议备份。二维码传输需两台设备连接同一 Wi-Fi：'
            '这台设备展示二维码，另一台设备在「储存空间 → 扫码导入备份」扫描即可。备份不含 API Key。'
            '本机已有数据时导入默认合并（保留本机设置与 API Key），不会直接覆盖。',
            style: ts(11.5, color: C.text3, h: 1.55),
          ),
        ),
        _SheetBtn(
          key: const ValueKey('backup-qr-export'),
          icon: LucideIcons.qrCode,
          title: '二维码导出备份',
          sub: '在这台设备展示二维码，另一台扫码接收',
          onTap: () => showBackupQrExportDialog(context, app),
        ),
        const SizedBox(height: 10),
        _SheetBtn(
          key: const ValueKey('backup-qr-import'),
          icon: LucideIcons.scanLine,
          title: '扫码导入备份',
          sub: '扫描另一台设备展示的备份二维码并恢复',
          onTap: () => showBackupQrImportDialog(context, app),
        ),
        const SizedBox(height: 10),
        _SheetBtn(
          key: const ValueKey('backup-bt-open'),
          icon: LucideIcons.bluetooth,
          title: '蓝牙分享备份',
          sub: '两台已配对手机互传完整备份（含图片与演示源码）',
          onTap: () => showBackupBluetoothDialog(context, app),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 16, 2, 8),
          child: Text(
            '文件导入导出（备用）',
            style: ts(12.5, w: FontWeight.w600, color: C.text3),
          ),
        ),
        // 导出内容选项
        _optsRow(context, '包含图片', app: app),
        const SizedBox(height: 8),
        _optsRow(context, '包含 HTML 演示源码', app: app),
        const SizedBox(height: 10),
        _SheetBtn(
          key: const ValueKey('backup-file-export-full'),
          icon: LucideIcons.hardDrive,
          title: '导出备份文件',
          sub: '当前内容：${_opts.label}',
          onTap: () => app.exportData(_opts),
        ),
        const SizedBox(height: 10),
        _SheetBtn(
          key: const ValueKey('backup-file-import'),
          icon: LucideIcons.chevronsUpDown,
          title: '从文件导入备份',
          sub: '选择之前导出的备份 zip 文件恢复（旧版 JSON 也能导入；本机已有数据时自动合并）',
          onTap: app.importData,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 16, 2, 8),
          child: Text(
            '自动备份',
            style: ts(12.5, w: FontWeight.w600, color: C.text3),
          ),
        ),
        CardBox(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          margin: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                app.autoBackupLabel.isEmpty
                    ? '还没有自动备份'
                    : '最近自动备份：${app.autoBackupLabel}',
                style: ts(13, w: FontWeight.w600, color: C.text),
              ),
              const SizedBox(height: 4),
              Text(
                '覆盖导入或「全部清除」前会自动把当前数据另存到应用私有目录（最多 8 份），'
                '本地数据损坏时启动会自动尝试恢复。',
                style: ts(11.5, color: C.text3, h: 1.55),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _miniBtn(
                      key: const ValueKey('backup-auto-create'),
                      label: app.autoBackupBusy ? '备份中…' : '立即备份',
                      onTap: app.autoBackupBusy
                          ? null
                          : () => app.createAutoBackupNow(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _miniBtn(
                      key: const ValueKey('backup-auto-restore'),
                      label: '恢复最近自动备份',
                      onTap: app.autoBackupLabel.isEmpty
                          ? null
                          : app.restoreLatestAutoBackup,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _miniBtn({
    required Key key,
    required String label,
    required VoidCallback? onTap,
  }) {
    return RippleTap(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      color: C.fill2,
      side: BorderSide(color: C.lineSoft),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: ts(
          12.5,
          w: FontWeight.w600,
          color: onTap == null ? C.faint : C.text,
        ),
      ),
    );
  }

  Widget _optsRow(BuildContext context, String label, {required AppState app}) {
    final bool on;
    switch (label) {
      case '包含图片':
        on = _opts.images;
        break;
      case '包含 HTML 演示源码':
        on = _opts.html;
        break;
      default:
        on = false;
    }
    void toggle() {
      setState(() {
        if (label == '包含图片') {
          _opts = BackupExportOptions(
            images: !_opts.images,
            html: _opts.html,
            maxImages: _opts.maxImages,
          );
        } else {
          _opts = BackupExportOptions(
            images: _opts.images,
            html: !_opts.html,
            maxImages: _opts.maxImages,
          );
        }
      });
    }

    return RippleTap(
      key: ValueKey('backup-opt-$label'),
      onTap: toggle,
      borderRadius: BorderRadius.circular(12),
      color: C.card,
      side: BorderSide(color: C.lineSoft),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: ts(13, color: C.text)),
          ),
          Icon(
            on ? LucideIcons.circleCheck : LucideIcons.circle,
            size: 18,
            color: on ? app.accent.hex : C.faint,
          ),
        ],
      ),
    );
  }
}

class _StoragePartRow extends StatelessWidget {
  final StoragePart part;
  final bool armed;
  final VoidCallback onClear;
  const _StoragePartRow({
    Key? key,
    required this.part,
    required this.armed,
    required this.onClear,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  part.title,
                  style: ts(14, w: FontWeight.w600, color: C.body),
                ),
                const SizedBox(height: 5),
                Text(
                  formatStorageBytes(part.bytes),
                  key: ValueKey('storage-size-${part.id}'),
                  style: ts(19, w: FontWeight.w800, color: C.strong, h: 1.2),
                ),
                const SizedBox(height: 7),
                Text(part.desc, style: ts(12, color: C.text3, h: 1.6)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: RippleTap(
              key: ValueKey('storage-clear-${part.id}'),
              onTap: onClear,
              borderRadius: BorderRadius.circular(999),
              color: armed ? const Color(0x1FFF5E57) : Colors.transparent,
              side: BorderSide(
                color: armed ? const Color(0x8CFF5E57) : C.hairline,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Text(
                armed ? '确认清除' : '清除',
                style: ts(
                  12.5,
                  w: FontWeight.w600,
                  color: armed ? C.redSoft : C.text2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _kvRow(String k, String v) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 11),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(k, style: ts(12.5, color: C.text2)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            v,
            textAlign: TextAlign.right,
            style: ts(12.5, w: FontWeight.w600, color: C.body, h: 1.5),
          ),
        ),
      ],
    ),
  );
}

class _SheetBtn extends StatelessWidget {
  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback onTap;

  const _SheetBtn({
    Key? key,
    required this.icon,
    required this.title,
    required this.sub,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return RippleTap(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      color: C.card,
      side: BorderSide(color: C.lineSoft),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          Icon(icon, size: 20, color: C.soft),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: ts(14, w: FontWeight.w600, color: C.text),
                ),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(sub, style: ts(11.5, color: C.text4)),
                ],
              ],
            ),
          ),
          Icon(LucideIcons.chevronRight, size: 16, color: C.text3),
        ],
      ),
    );
  }
}

/* ---------- 设备检测 ---------- */
class _DeviceSheet extends StatelessWidget {
  final AppState app;
  const _DeviceSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final d = app.deviceInfo;
    final accent = app.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 13),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          decoration: BoxDecoration(
            color: C.fill,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              _kvRow('平台 / 语言', d.platform),
              _kvRow('网络', d.network),
              _kvRow('设备', d.env),
            ],
          ),
        ),
        SectionTitle('能力检测', sub: '${d.okCount} / ${d.caps.length} 可用'),
        CardBox(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          margin: const EdgeInsets.only(bottom: 6),
          child: Column(
            children: [
              for (var i = 0; i < d.caps.length; i++) ...[
                if (i > 0) const Divider1(),
                ListRow(
                  icon: d.caps[i].ok
                      ? LucideIcons.check
                      : LucideIcons.circleAlert,
                  title: d.caps[i].name,
                  value: d.caps[i].detail,
                  valueColor: d.caps[i].ok ? accent.soft : C.redSoft,
                ),
              ],
            ],
          ),
        ),
        const SectionTitle('常用工具', sub: '应用内 WebView 调试工具'),
        CardBox(
          padding: EdgeInsets.zero,
          margin: const EdgeInsets.only(bottom: 6),
          child: Column(
            children: [
              ListRow(
                key: const ValueKey('device-tool-network'),
                icon: LucideIcons.wifi,
                title: '网络测速',
                value: 'm.speedtest.cn',
                trailing: LucideIcons.chevronRight,
                ripple: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                rippleRadius: const BorderRadius.vertical(
                  top: Radius.circular(18),
                ),
                onTap: () => showWebToolPage(
                  context,
                  title: '网络测速',
                  url: 'https://m.speedtest.cn/',
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                key: const ValueKey('device-tool-webview'),
                icon: LucideIcons.codeXml,
                title: 'WebView 检测',
                value: 'WebView 环境信息',
                trailing: LucideIcons.chevronRight,
                ripple: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                rippleRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(18),
                ),
                onTap: () => showWebToolPage(
                  context,
                  title: 'WebView 检测',
                  asset: 'webview_info.html',
                ),
              ),
            ],
          ),
        ),
        if (d.ua.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 4, 2, 6),
            child: Text(
              d.ua,
              style: ts(
                10,
                color: C.faint,
                h: 1.6,
              ).copyWith(fontFamily: 'monospace'),
            ),
          ),
      ],
    );
  }
}

/* ---------- 个人资料 ---------- */
class _ProfileSheet extends StatefulWidget {
  final AppState app;
  const _ProfileSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<_ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends State<_ProfileSheet> {
  final _name = ImeTextController();
  bool _inited = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (!_inited) {
      _inited = true;
      _name.text = app.profileDraft.name;
      _name.addListener(() {
        app.profileDraft.name = _name.text;
        setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final draft = app.profileDraft;
    final initial = draft.name.trim().isEmpty
        ? '拾'
        : draft.name.trim().characters.first;
    final avatar = draft.avatar;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Field(
          '头像',
          Row(
            children: [
              ProfileAvatar(
                key: const ValueKey('profile-avatar'),
                avatar: avatar,
                initial: initial,
                size: 68,
                busy: app.profileAvatarBusy,
                onTap: () => app.pickProfileAvatar(),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      draft.hasAvatar ? '点击头像可更换' : '点击头像选择图片',
                      style: ts(12, color: C.text3, h: 1.5),
                    ),
                    if (draft.hasAvatar) ...[
                      const SizedBox(height: 6),
                      GestureDetector(
                        key: const ValueKey('profile-avatar-clear'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => app.clearProfileAvatar(),
                        child: Text(
                          '移除头像',
                          style: ts(12.5, w: FontWeight.w600, color: C.text2),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        _Field('用户名', MInput(controller: _name, maxLength: 16, hint: '请输入用户名')),
        const SizedBox(height: 2),
        CtaBtn('保存', onTap: app.saveProfile),
      ],
    );
  }
}

/* ============================================================
 * 加载覆盖层 & Toast
 * ============================================================ */
class LoadingOverlay extends StatelessWidget {
  final AppState app;
  const LoadingOverlay(this.app, {Key? key}) : super(key: key);

  Widget _buildSkeleton() {
    final bars = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 12,
          width: 92,
          decoration: BoxDecoration(
            color: C.fill2,
            borderRadius: BorderRadius.circular(6),
          ),
        ),
        const SizedBox(height: 9),
        Container(
          height: 9,
          width: double.infinity,
          decoration: BoxDecoration(
            color: C.fill2,
            borderRadius: BorderRadius.circular(5),
          ),
        ),
        const SizedBox(height: 7),
        Container(
          height: 9,
          width: 168,
          decoration: BoxDecoration(
            color: C.fill2,
            borderRadius: BorderRadius.circular(5),
          ),
        ),
      ],
    );
    // HTML 渲染器下 ShaderMask 依赖的 createImageBitmap 可能失败并拖垮整帧，Web 端改用透明度呼吸动画
    if (kIsWeb) return _PulseFade(child: bars);
    return Shimmer.fromColors(
      baseColor: C.fill2,
      highlightColor: C.dark
          ? const Color(0xFF3E3E46)
          : const Color(0xFFF6F6FA),
      child: bars,
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = app.accent;
    return Positioned.fill(
      // 批改遮罩会压暗整屏：状态栏图标临时切浅色，撤销后恢复主题样式
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: kDarkSystemUiStyle,
        child: Container(
          color: const Color(0x99000000),
          alignment: Alignment.center,
          child: Container(
            width: 256,
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
            decoration: BoxDecoration(
              color: C.card,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: C.lineSoft),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 36,
                  offset: Offset(0, 14),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        valueColor: AlwaysStoppedAnimation<Color>(accent.hex),
                        backgroundColor: C.hairline,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      app.single.loading ? 'AI 正在批改…' : '正在批改整卷…',
                      style: ts(15.5, w: FontWeight.w700, color: C.strong),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _buildSkeleton(),
                const SizedBox(height: 14),
                Text(
                  app.loadingSub,
                  textAlign: TextAlign.center,
                  style: ts(12.5, color: C.text2, h: 1.6),
                ),
                const SizedBox(height: 16),
                Semantics(
                  button: true,
                  label: '取消批改',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => app.single.loading
                        ? app.cancelSingle()
                        : app.cancelExam(),
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: C.fill,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: C.line2),
                      ),
                      child: Text(
                        '取消',
                        style: ts(13, w: FontWeight.w600, color: C.soft),
                      ),
                    ),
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

/// 自绘 Toast：底部居中、最大宽 480、淡入 + 上滑 260ms。
/// 不使用 TDesign TMessage——其宽度固定且平板端会横向铺满，无法收束。
class ToastOverlay extends StatefulWidget {
  final AppState app;
  const ToastOverlay(this.app, {Key? key}) : super(key: key);

  @override
  State<ToastOverlay> createState() => _ToastOverlayState();
}

/// 全局轻提示桥接层：统一改用 TDesign 的 [TMessage] 组件展示，
/// 外观、图标、动效与主题 token 均由 TDesign 接管。
class _ToastOverlayState extends State<ToastOverlay> {
  int _lastSeq = 0;

  @override
  void initState() {
    super.initState();
    _lastSeq = widget.app.toast.seq;
    widget.app.addListener(_onAppChanged);
  }

  @override
  void didUpdateWidget(covariant ToastOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app != widget.app) {
      oldWidget.app.removeListener(_onAppChanged);
      _lastSeq = widget.app.toast.seq;
      widget.app.addListener(_onAppChanged);
    }
  }

  @override
  void dispose() {
    widget.app.removeListener(_onAppChanged);
    super.dispose();
  }

  void _onAppChanged() {
    final t = widget.app.toast;
    if (!t.show || t.seq == _lastSeq) return;
    _lastSeq = t.seq;
    final content = t.text;
    final duration = Duration(milliseconds: t.durationMs);
    final status = switch (t.theme) {
      'success' => TMessageStatus.success,
      'warning' => TMessageStatus.warning,
      'error' => TMessageStatus.error,
      _ => TMessageStatus.info,
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      TMessage.show(
        context: context,
        content: content,
        status: status,
        duration: duration,
      );
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _PulseFade extends StatefulWidget {
  final Widget child;
  const _PulseFade({Key? key, required this.child}) : super(key: key);

  @override
  State<_PulseFade> createState() => _PulseFadeState();
}

class _PulseFadeState extends State<_PulseFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(
        begin: 0.45,
        end: 1.0,
      ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut)),
      child: widget.child,
    );
  }
}

/// 某条 AI 消息的消耗明细：预估费用、Token 数据与缓存率、费用分项
class _MsgCostSheet extends StatelessWidget {
  final AppState app;
  const _MsgCostSheet(this.app, {Key? key}) : super(key: key);

  static String _full(int n) {
    final s = n.abs().toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return n < 0 ? '-$buf' : buf.toString();
  }

  static String _num(double v) =>
      v == v.roundToDouble() ? v.round().toString() : v.toString();

  String _subtitle(PriceEstimate e) {
    switch (e.source) {
      case 'custom':
        return '按你填写的自定义单价计算（元 / 百万 token）';
      case 'deepseek-peak':
        return '按 DeepSeek 官方价估算 · ${e.model} · 高峰时段';
      case 'deepseek-offpeak':
        return '按 DeepSeek 官方价估算 · ${e.model} · 空闲时段';
      default:
        return '当前模型不在 DeepSeek 价格表内，填写自定义单价后可估算';
    }
  }

  Widget _tokenRow(
    String label,
    String value, {
    bool strong = false,
    String? sub,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: ts(13, color: strong ? C.text : C.text2)),
                if (sub != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(sub, style: ts(11, color: C.text4)),
                  ),
              ],
            ),
          ),
          Text(
            value,
            style: ts(
              13,
              w: strong ? FontWeight.w700 : FontWeight.w500,
              color: strong ? C.text : C.text2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _costRow(String label, String formula, double cost) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: ts(13, color: C.text2)),
                const SizedBox(height: 1),
                Text(formula, style: ts(11, color: C.text4)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              formatPrice(cost),
              style: ts(13, w: FontWeight.w600, color: C.text2),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = app.costMsg;
    final accent = app.accent.hex;
    if (m == null || !m.hasTokens) {
      return CardBox(
        key: const ValueKey('msg-cost-sheet'),
        child: Text('这条消息没有记录到 Token 用量。', style: ts(13, color: C.text2)),
      );
    }
    final b = app.priceBreakdown(m);
    final e = b.estimate;
    final ratePct = (b.cacheRate * 100).clamp(0.0, 100.0);
    final rateText = '${ratePct.toStringAsFixed(1)}%';
    return Column(
      key: const ValueKey('msg-cost-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.coins, size: 15, color: accent),
                  const SizedBox(width: 6),
                  Text(
                    '预估费用',
                    style: ts(13, w: FontWeight.w600, color: C.text2),
                  ),
                  const Spacer(),
                  BadgeTag(e.label, tone: e.available ? 'green' : 'amber'),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                formatPrice(e.yuan),
                key: const ValueKey('msg-cost-total'),
                style: ts(28, w: FontWeight.w800, color: C.text, h: 1.1),
              ),
              const SizedBox(height: 6),
              Text(_subtitle(e), style: ts(11.5, color: C.text4, h: 1.5)),
            ],
          ),
        ),
        CardBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Token 数据',
                style: ts(14, w: FontWeight.w700, color: C.text),
              ),
              const SizedBox(height: 4),
              _tokenRow('输入 Tokens', _full(b.prompt), strong: true),
              _tokenRow('其中缓存命中', _full(b.cacheHit)),
              _tokenRow('其中缓存未命中', _full(b.cacheMiss)),
              Container(
                height: 1,
                color: C.lineSoft,
                margin: const EdgeInsets.symmetric(vertical: 6),
              ),
              _tokenRow(
                '输出 Tokens',
                _full(b.output),
                strong: true,
                sub: b.reasoning > 0 ? '其中思考 ${_full(b.reasoning)}' : null,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text('缓存率', style: ts(13, color: C.text2)),
                  const Spacer(),
                  Text(
                    rateText,
                    key: const ValueKey('msg-cost-rate'),
                    style: ts(14, w: FontWeight.w700, color: accent),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: b.cacheRate.clamp(0.0, 1.0),
                  minHeight: 6,
                  backgroundColor: C.fill,
                  valueColor: AlwaysStoppedAnimation<Color>(accent),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '缓存命中 ${_full(b.cacheHit)} / 输入 ${_full(b.prompt)}',
                style: ts(11, color: C.text4),
              ),
            ],
          ),
        ),
        if (e.available)
          CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '费用明细',
                  style: ts(14, w: FontWeight.w700, color: C.text),
                ),
                const SizedBox(height: 2),
                _costRow(
                  '缓存命中输入',
                  '${_full(b.cacheHit)} × ¥${_num(b.hitPpm)} / 百万',
                  b.hitCost,
                ),
                _costRow(
                  '缓存未命中输入',
                  '${_full(b.cacheMiss)} × ¥${_num(b.missPpm)} / 百万',
                  b.missCost,
                ),
                _costRow(
                  '输出（含思考）',
                  '${_full(b.output)} × ¥${_num(b.outPpm)} / 百万',
                  b.outCost,
                ),
                Container(
                  height: 1,
                  color: C.lineSoft,
                  margin: const EdgeInsets.only(top: 4),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    children: [
                      Text(
                        '合计（预估）',
                        style: ts(13, w: FontWeight.w600, color: C.text2),
                      ),
                      const Spacer(),
                      Text(
                        formatPrice(e.yuan),
                        style: ts(16, w: FontWeight.w800, color: accent),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        CtaBtn('Token 单价设置', onTap: () => app.openSheet('tokenPrice')),
        const SizedBox(height: 10),
        Text(
          '单价留空时按 DeepSeek 官方价（缓存命中 / 未命中 / 输出）与高峰、空闲时段自动估算；填了自定义单价则按自定义价计算。估算值仅供参考，以官方账单为准。',
          style: ts(11.5, color: C.text4, h: 1.55),
        ),
      ],
    );
  }
}

/// Token 单价设置：按自定义输入/输出单价（元 / 百万 token）估算每次回复的费用
class _TokenPriceSheet extends StatefulWidget {
  final AppState app;
  const _TokenPriceSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<_TokenPriceSheet> createState() => _TokenPriceSheetState();
}

class _TokenPriceSheetState extends State<_TokenPriceSheet> {
  late final TextEditingController _in;
  late final TextEditingController _out;
  late final TextEditingController _cache;
  bool _inited = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_inited) return;
    _inited = true;
    final s = widget.app.settings;
    String fmt(double v) => v <= 0
        ? ''
        : (v == v.roundToDouble() ? v.round().toString() : v.toString());
    _in = TextEditingController(text: fmt(s.priceIn));
    _out = TextEditingController(text: fmt(s.priceOut));
    _cache = TextEditingController(text: fmt(s.priceCache));
  }

  @override
  void dispose() {
    _in.dispose();
    _out.dispose();
    _cache.dispose();
    super.dispose();
  }

  double _parse(String t) =>
      double.tryParse(t.trim().replaceAll('¥', '').replaceAll('￥', '')) ?? 0;

  void _save() {
    final app = widget.app;
    final s = app.settings;
    final vIn = _parse(_in.text);
    final vOut = _parse(_out.text);
    final vCache = _parse(_cache.text);
    if (vIn < 0 || vOut < 0 || vCache < 0 || vIn > 100000 || vOut > 100000) {
      app.tip('单价格式不正确', 'warning');
      return;
    }
    s.priceIn = vIn;
    s.priceOut = vOut;
    s.priceCache = vCache;
    app.saveTokenPrices();
  }

  Widget _officialPriceHint() {
    final model = widget.app.settings.llmModel;
    final peak = DeepSeekPricing.isPeak(DateTime.now());
    final p = DeepSeekPricing.priceFor(model, isPeak: peak);
    if (p == null) {
      return Text(
        '当前模型「$model」不在内置 DeepSeek 价格表内，请填写自定义单价。',
        style: ts(11.5, color: C.text4, h: 1.5),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: C.fill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: C.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${DeepSeekPricing.canonicalModel(model)} · ${peak ? '高峰时段' : '空闲时段'}',
            style: ts(11.5, w: FontWeight.w600, color: C.text2),
          ),
          const SizedBox(height: 3),
          Text(
            '缓存命中 ¥${p.cacheHit} · 缓存未命中 ¥${p.cacheMiss} · 输出 ¥${p.output} / 百万 token',
            style: ts(11, color: C.text3, h: 1.5),
          ),
          const SizedBox(height: 2),
          Text(
            '北京时间工作日 9:00-12:00、14:00-18:00 为高峰，其余时段（含周末与法定节假日）为空闲。',
            style: ts(10.5, color: C.text4, h: 1.5),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final example = estimateRequestPrice(
      Settings(
        priceIn: _parse(_in.text),
        priceOut: _parse(_out.text),
        priceCache: _parse(_cache.text),
      ),
      model: widget.app.settings.llmModel,
      prompt: 1000,
      completion: 1000,
      reasoning: 0,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '留空即按 DeepSeek 官方价自动估算（按当前模型与高峰/空闲时段）；填写后按自定义单价计算，单位均为元 / 百万 token。',
                style: ts(13, color: C.text2, h: 1.65),
              ),
              const SizedBox(height: 8),
              _officialPriceHint(),
            ],
          ),
        ),
        _Field(
          '输入单价（元 / 百万 token）',
          MInput(
            key: const ValueKey('price-in-input'),
            controller: _in,
            hint: '例如 2',
            onChanged: (_) => setState(() {}),
          ),
        ),
        _Field(
          '输出单价（元 / 百万 token）',
          MInput(
            key: const ValueKey('price-out-input'),
            controller: _out,
            hint: '例如 8',
            onChanged: (_) => setState(() {}),
          ),
        ),
        _Field(
          '缓存读取单价（可选，元 / 百万 token）',
          MInput(
            key: const ValueKey('price-cache-input'),
            controller: _cache,
            hint: '未填默认按输入单价',
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 12),
          child: Text(
            '示例：输入 1k、输出 1k 时约 ${formatPrice(example.yuan)}',
            style: ts(11.5, color: C.text4),
          ),
        ),
        CtaBtn('保存单价', onTap: _save),
        const SizedBox(height: 10),
        CtaBtn(
          '清空单价',
          ghost: true,
          onTap: () {
            _in.clear();
            _out.clear();
            _cache.clear();
            _save();
          },
        ),
      ],
    );
  }
}
