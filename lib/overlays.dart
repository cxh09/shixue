import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:shimmer/shimmer.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import 'engine.dart';
import 'models.dart';
import 'state.dart';
import 'dev.dart';
import 'responsive.dart';
import 'scan.dart';
import 'theme.dart';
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
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    widget.anim.addListener(_onAnimTick);
  }

  @override
  void didUpdateWidget(covariant DrawerOverlay old) {
    super.didUpdateWidget(old);
    if (old.anim != widget.anim) {
      old.anim.removeListener(_onAnimTick);
      widget.anim.addListener(_onAnimTick);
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

  @override
  Widget build(BuildContext context) {
    if (!app.drawerOpen && widget.anim.value <= 0) return const SizedBox.shrink();
    final size = MediaQuery.of(context).size;
    final panelW = drawerPanelWidth(size.width);
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final accent = app.accent;
    final q = _query.trim().toLowerCase();
    final searching = q.isNotEmpty;
    // 抽屉内容随所在 Tab 变化：答疑显示对话记录，批改显示批改记录
    final isAsk = app.tab == 'ask';
    final history = searching
        ? app.history
            .where((h) => h.title.toLowerCase().contains(q) || historyLabel(h).toLowerCase().contains(q))
            .toList()
        : app.history;
    final asks = searching
        ? app.askRecords
            .where((r) => r.question.toLowerCase().contains(q) || r.answer.toLowerCase().contains(q))
            .toList()
        : app.askRecords;
    final sectionTitle = isAsk ? '对话记录' : '批改记录';
    final badgeCount = isAsk ? asks.length : history.length;

    final panel = Container(
      key: const ValueKey('drawer-panel'),
      width: panelW,
      decoration: BoxDecoration(
        color: C.drawerBg,
        boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 50, offset: Offset(24, 0))],
      ),
      child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(14, topInset + 10, 14, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    /* 搜索栏 + 新建 */
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 42,
                            padding: const EdgeInsets.symmetric(horizontal: 13),
                            decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(21)),
                            child: Row(
                              children: [
                                Icon(LucideIcons.search, size: 20, color: C.text3),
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
                                    onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                                    style: ts(14.5, color: C.text),
                                    cursorColor: accent.hex,
                                    cursorHeight: 18,
                                    textAlignVertical: TextAlignVertical.center,
                                    maxLines: 1,
                                    textInputAction: TextInputAction.search,
                                    decoration: InputDecoration(
                                      isCollapsed: true,
                                      border: InputBorder.none,
                                      hintText: isAsk ? '搜索对话' : '搜索任务或题目',
                                      hintStyle: ts(14.5, color: C.text3),
                                    ),
                                  ),
                                ),
                                if (_query.isNotEmpty)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: _clearSearch,
                                    child: Icon(LucideIcons.circleX, size: 17, color: C.text3),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    if (!searching) ...[
                      const SizedBox(height: 14),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Container(height: 1, color: C.line),
                      ),
                      _SecLabel(sectionTitle,
                          badge: badgeCount == 0 ? null : '$badgeCount'),
                    ],

                    if (searching && (isAsk ? asks.isEmpty : history.isEmpty))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: Column(
                            children: [
                              Icon(LucideIcons.searchX, size: 34, color: C.faint),
                              const SizedBox(height: 10),
                              Text('没有找到相关记录', style: ts(13.5, color: C.text3)),
                            ],
                          ),
                        ),
                      ),

                    if (isAsk && asks.isEmpty && !searching)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: Column(
                            children: [
                              Icon(LucideIcons.messageCircle, size: 34, color: C.faint),
                              const SizedBox(height: 10),
                              Text('还没有对话记录', style: ts(13.5, color: C.text3)),
                              const SizedBox(height: 4),
                              Text('在答疑中提问后会出现在这里',
                                  style: ts(11.5, color: C.faint)),
                            ],
                          ),
                        ),
                      ),

                    if (isAsk)
                      for (final r in asks)
                        _NavRow(
                          leading: _CircleIcon(
                            icon: r.hasImage ? LucideIcons.image : LucideIcons.messageCircle,
                          ),
                          label: r.answer.isEmpty ? r.question : '${r.question} — ${r.answer}',
                          active: app.ask.focusIndex == r.index && app.tab == 'ask',
                          onTap: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                            app.openAskRecord(r.index);
                          },
                        )
                    else
                      for (final h in history)
                        _NavRow(
                          leading: _CircleIcon(
                            icon: h.kind == 'exam' ? LucideIcons.scrollText : LucideIcons.messageCircle,
                          ),
                          label: historyLabel(h),
                          active: app.currentId == h.id && app.correctView != 'idle' && app.tab == 'correct',
                          onTap: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                            app.openHistoryItem(h);
                          },
                        ),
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
                          Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: app.accent.hex, shape: BoxShape.circle),
                            child: Text(
                              app.profile.avatarChar,
                              style: ts(13, w: FontWeight.w700, color: Colors.white).copyWith(fontFamily: 'serif'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              app.profile.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ts(14.5, w: FontWeight.w600, color: C.strong),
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
                  _IconTap(key: const ValueKey('drawer-scan'), icon: LucideIcons.scanLine, tooltip: '扫码', onTap: app.openScan),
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
          final wash = (app.isDark ? Colors.white : Colors.black)
              .withOpacity((app.isDark ? 0.12 : 0.10) * v);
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
                  child: child,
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
  final Widget leading;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _NavRow({Key? key, required this.leading, required this.label, required this.active, required this.onTap})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 52,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: active ? C.fill2 : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ts(15.5, w: active ? FontWeight.w700 : FontWeight.w600, color: active ? C.strong : C.body),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleIcon extends StatelessWidget {
  final IconData icon;
  const _CircleIcon({Key? key, required this.icon}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: C.round,
        shape: BoxShape.circle,
        border: Border.all(color: C.hairline),
      ),
      child: Icon(icon, size: 17, color: C.soft),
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
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
      child: Row(
        children: [
          Text(text, style: ts(12, color: C.text3)),
          const Spacer(),
          if (badge != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(color: C.fill2, borderRadius: BorderRadius.circular(8)),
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
  final double size;
  const _IconTap({Key? key, required this.icon, required this.onTap, this.tooltip, this.size = 23}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final btn = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Icon(icon, size: size, color: C.text),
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
  'settings': '模型接入',
  'products': '全部产物',
  'accent': '外观模式',
  'data': '数据备份',
  'device': '设备检测',
  'profile': '编辑资料',
  'more': '对话选项',
  'about': '关于软件',
  'dev': '开发者选项',
  'devLogs': '请求日志',
  'devLog': '请求详情',
  'devMsg': '消息调试',
  'scan': '扫一扫',
};

class SheetPage extends StatelessWidget {
  final AppState app;
  final String name;
  const SheetPage(this.app, this.name, {Key? key}) : super(key: key);

  Widget _body() {
    switch (name) {
      case 'settings':
        return _SettingsSheet(app);
      case 'products':
        return _ProductsSheet(app);
      case 'accent':
        return _AccentSheet(app);
      case 'data':
        return _DataSheet(app);
      case 'device':
        return _DeviceSheet(app);
      case 'profile':
        return _ProfileSheet(app);
      case 'more':
        return _MoreSheet(app);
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
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (name == 'scan') return ScanPage(app);
    return Material(
      color: C.bg,
      child: SafeArea(
        child: MaxWidthFrame(
          maxWidth: kSheetMaxWidth,
          child: Column(
            children: [
              MHead(
                left: RoundBtn(icon: LucideIcons.chevronLeft, tooltip: '返回', onTap: app.goBack),
                title: kSheetTitles[name] ?? '',
              ),
              Expanded(
                child: SingleChildScrollView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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

class _Sec extends StatelessWidget {
  final String title;
  final String? sub;
  const _Sec(this.title, this.sub, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(title, style: ts(14, w: FontWeight.w700, color: C.strong)),
          const SizedBox(width: 8),
          Expanded(child: Text(sub ?? '', style: ts(11.5, color: C.text3))),
        ],
      ),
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
            child: Text(label, style: ts(12.5, w: FontWeight.w600, color: C.soft)),
          ),
          child,
        ],
      ),
    );
  }
}

/* ---------- 模型接入 ---------- */
class _SettingsSheet extends StatefulWidget {
  final AppState app;
  const _SettingsSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  final _llmBase = TextEditingController();
  final _llmKey = TextEditingController();
  final _llmModel = TextEditingController();
  final _llmVision = TextEditingController();
  final _difyBase = TextEditingController();
  final _difyKey = TextEditingController();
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
      _difyBase.text = draft.baseUrl;
      _difyKey.text = draft.workflowKey;
      // 编辑期间只写入草稿，返回不生效；只有「保存设置」才写入正式配置
      _llmBase.addListener(() {
        if (app.settingsDraft.llmBaseUrl != _llmBase.text) app.settingsDraft.llmBaseUrl = _llmBase.text;
      });
      _llmKey.addListener(() {
        if (app.settingsDraft.llmKey != _llmKey.text) app.settingsDraft.llmKey = _llmKey.text;
      });
      _llmModel.addListener(() {
        if (app.settingsDraft.llmModel != _llmModel.text) app.settingsDraft.llmModel = _llmModel.text;
      });
      _llmVision.addListener(() {
        if (app.settingsDraft.llmVisionModel != _llmVision.text) app.settingsDraft.llmVisionModel = _llmVision.text;
      });
      _difyBase.addListener(() {
        if (app.settingsDraft.baseUrl != _difyBase.text) app.settingsDraft.baseUrl = _difyBase.text;
      });
      _difyKey.addListener(() {
        if (app.settingsDraft.workflowKey != _difyKey.text) app.settingsDraft.workflowKey = _difyKey.text;
      });
    } else {
      _sync(_llmBase, draft.llmBaseUrl);
      _sync(_llmKey, draft.llmKey);
      _sync(_llmModel, draft.llmModel);
      _sync(_llmVision, draft.llmVisionModel);
      _sync(_difyBase, draft.baseUrl);
      _sync(_difyKey, draft.workflowKey);
    }
  }

  void _sync(TextEditingController c, String v) {
    if (c.text != v) {
      c.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
    }
  }

  @override
  void dispose() {
    _llmBase.dispose();
    _llmKey.dispose();
    _llmModel.dispose();
    _llmVision.dispose();
    _difyBase.dispose();
    _difyKey.dispose();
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
        _Field(
          '运行模式',
          ButtonStrip(
            options: const [
              MapEntry('大模型 API', 'llm'),
              MapEntry('Dify', 'dify'),
            ],
            value: s.mode,
            ripple: true,
            onChanged: (v) {
              if (v != s.mode) {
                s.mode = v;
                app.touch();
              }
            },
          ),
        ),
        if (s.mode == 'llm') ...[
          _Field('API Base URL（兼容 OpenAI）', MInput(controller: _llmBase, hint: 'https://api.deepseek.com/v1')),
          _Field('API Key', MInput(controller: _llmKey, password: true, hint: 'sk-…')),
          _Field(
            '文本模型',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MInput(controller: _llmModel, hint: 'deepseek-flash / deepseek-chat / gpt-4o-mini / qwen-plus'),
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
                          side: BorderSide(color: on ? accent.a(0.5) : Colors.transparent),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          child: Text(id,
                              style: ts(10.5, w: FontWeight.w600, color: on ? accent.hex : C.soft)),
                        );
                      }).toList(),
                    ),
                  ),
              ],
            ),
          ),
          _Field(
            '视觉模型（选填）',
            MInput(controller: _llmVision, hint: '留空时默认使用文本模型识别图片，例如 gpt-4o-mini'),
          ),
          _Field(
            '联网搜索',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ButtonStrip(
                  key: const ValueKey('llm-web-search'),
                  options: const [
                    MapEntry('关闭', 'off'),
                    MapEntry('开启', 'on'),
                  ],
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
                    child: Text(app.llmTest.loading ? '正在测试…' : '测试连接并拉取模型',
                        style: ts(13.5, w: FontWeight.w600, color: accent.hex)),
                  ),
                ),
                if (app.llmTest.message.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, left: 2, right: 2),
                    child: Text(
                      app.llmTest.message,
                      style: ts(12,
                          h: 1.6,
                          color: app.llmTest.ok == true
                              ? accent.soft
                              : (app.llmTest.ok == false ? C.redSoft : C.text2)),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (s.mode == 'dify') ...[
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: C.fill2,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: C.lineSoft),
            ),
            child: Text(
              'Dify 工作流目前仅接入单题批改：整卷、AI 讲题、每日出题与图片答疑需切换「大模型 API」。',
              style: ts(11.5, color: C.text2, h: 1.55),
            ),
          ),
          _Field('Dify API Base', MInput(controller: _difyBase, hint: 'https://api.dify.ai/v1')),
          _Field('Workflow App Key（单题批改）', MInput(controller: _difyKey, password: true, hint: 'app-xxxxxxxxxxxxxxxx')),
          _Field(
            'Workflow 输入 / 输出约定',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  decoration: BoxDecoration(
                    color: C.field,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: C.line),
                  ),
                  child: Text(
                    kContractText,
                    style: ts(10.5, color: C.codeText, h: 1.65).copyWith(fontFamily: 'monospace'),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 2),
        CtaBtn('保存设置', onTap: app.saveSettings),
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
          sub: '按 Memory 推荐的 3 道题',
          onTap: () {
            app.closeSheet();
            app.dailySub = 'rec';
            app.switchTab('home');
          },
        ),
        _Sec('最近批改', '${app.history.length} 条'),
        if (app.history.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 22),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(14)),
            child: Text('暂无批改记录，完成一次批改后将自动保存在此处',
                textAlign: TextAlign.center, style: ts(12.5, color: C.text3, h: 1.7)),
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
                                            ? const [Color(0xFF8062FF), Color(0xFF5A3FE0)]
                                            : const [Color(0xFF538FFF), Color(0xFF2C63DB)],
                                      ),
                                    ),
                                    child: Icon(h.kind == 'single' ? LucideIcons.fileText : LucideIcons.clipboardList,
                                        size: 18, color: Colors.white),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(14, w: FontWeight.w600, color: C.text)),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${app.fmtTime(h.time)} · ${h.kind == 'single' ? '单题' : '整卷'}${h.originKind == null ? '' : ' · 来源：${h.originKind == 'similar' ? '相似题' : h.originKind == 'weak' ? '薄弱点' : '每日一题'}'} · ${fmtScoreShort(num.tryParse('${h.report['score']}') ?? 0)}/${fmtScoreShort(num.tryParse('${h.report['fullScore']}') ?? 0)} 分',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: ts(11, color: C.text2),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(LucideIcons.chevronRight, size: 16, color: C.text3),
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
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
            ),
            child: Icon(icon, size: 22, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: ts(15.5, w: FontWeight.w600, color: C.text)),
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

/* ---------- 外观模式（深浅切换，主题色固定青绿） ---------- */
class _AccentSheet extends StatelessWidget {
  final AppState app;
  const _AccentSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _ThemeOpt(
                label: '深色',
                icon: LucideIcons.moon,
                colors: const [Color(0xFF17171A), Color(0xFF2A2A30)],
                on: app.settings.theme == 'dark',
                onTap: () => app.setTheme('dark'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _ThemeOpt(
                label: '浅色',
                icon: LucideIcons.sun,
                colors: const [Color(0xFFF7F7F9), Color(0xFFFFFFFF)],
                on: app.settings.theme == 'light',
                onTap: () => app.setTheme('light'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _ThemeOpt(
                label: '跟随系统',
                icon: LucideIcons.monitor,
                colors: const [Color(0xFF3A3A3F), Color(0xFF9AA0AA)],
                on: app.settings.theme == 'system',
                onTap: () => app.setTheme('system'),
              ),
            ),
          ],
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
    final accent = AppScope.of(context).accent;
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
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
                ),
                child: Center(child: Icon(icon, size: 16, color: on ? accent.hex : C.text3)),
              ),
              const Spacer(),
              if (on)
                Icon(LucideIcons.circleCheck, size: 19, color: accent.hex)
              else
                Icon(LucideIcons.circle, size: 19, color: C.faint),
            ],
          ),
          const SizedBox(height: 10),
          Text(label, style: ts(14.5, w: FontWeight.w700, color: on ? accent.hex : C.text)),
        ],
      ),
    );
  }
}

/* ---------- 数据备份 ---------- */
class _DataSheet extends StatelessWidget {
  final AppState app;
  const _DataSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 13),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(14)),
          child: Column(
            children: [
              _kvRow('本地占用', '${app.statsKb} KB'),
              _kvRow('批改记录', '${app.history.length} 条 · ${app.memory.weak.length} 个薄弱点'),
              _kvRow('学习 Memory', '${app.memory.checked} 题'),
              _kvRow('连续学习', '${app.memory.days} 天'),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            '备份不含 API Key；导入时保留本机已填的 Key，不会覆盖。',
            style: ts(11, color: C.text3, h: 1.5),
          ),
        ),
        _SheetBtn(
          icon: LucideIcons.hardDrive,
          title: '导出备份（不含图片）',
          sub: '体积小，适合长期保存',
          onTap: () => app.exportData(includeImages: false),
        ),
        const SizedBox(height: 10),
        _SheetBtn(
          icon: LucideIcons.image,
          title: '导出备份（含图片）',
          sub: '',
          onTap: () => app.exportData(includeImages: true),
        ),
        const SizedBox(height: 10),
        _SheetBtn(
          icon: LucideIcons.chevronsUpDown,
          title: '导入备份',
          sub: '',
          onTap: app.importData,
        ),
        const SizedBox(height: 10),
        _SheetBtn(
          icon: LucideIcons.circleAlert,
          title: app.clearArmed ? '再次点击确认清空' : '清空本机所有数据',
          sub: app.clearArmed ? '此操作不可恢复' : '',
          danger: true,
          armed: app.clearArmed,
          onTap: app.clearAllData,
        ),
      ],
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
          child: Text(v, textAlign: TextAlign.right, style: ts(12.5, w: FontWeight.w600, color: C.body, h: 1.5)),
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
  final bool danger;
  final bool armed;

  const _SheetBtn({
    Key? key,
    required this.icon,
    required this.title,
    required this.sub,
    required this.onTap,
    this.danger = false,
    this.armed = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return RippleTap(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      color: danger && armed ? const Color(0x1FFF5E57) : C.card,
      side: BorderSide(color: danger && armed ? const Color(0x8CFF5E57) : C.lineSoft),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          Icon(icon, size: 20, color: danger ? C.redSoft : C.soft),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: ts(14, w: FontWeight.w600, color: danger ? C.redSoft : C.text)),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(sub, style: ts(11.5, color: danger ? C.redSoft : C.text4)),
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
          decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(14)),
          child: Column(
            children: [
              _kvRow('平台 / 语言', d.platform),
              _kvRow('网络', d.network),
              _kvRow('设备', d.env),
            ],
          ),
        ),
        _Sec('能力检测', '${d.okCount} / ${d.caps.length} 可用'),
        CardBox(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          margin: const EdgeInsets.only(bottom: 6),
          child: Column(
            children: [
              for (var i = 0; i < d.caps.length; i++) ...[
                if (i > 0) const Divider1(),
                ListRow(
                  icon: d.caps[i].ok ? LucideIcons.check : LucideIcons.circleAlert,
                  title: d.caps[i].name,
                  value: d.caps[i].detail,
                  valueColor: d.caps[i].ok ? accent.soft : C.redSoft,
                ),
              ],
            ],
          ),
        ),
        if (d.ua.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 4, 2, 6),
            child: Text(d.ua, style: ts(10, color: C.faint, h: 1.6).copyWith(fontFamily: 'monospace')),
          ),
      ],
    );
  }
}

/* ---------- 编辑资料 ---------- */
class _ProfileSheet extends StatefulWidget {
  final AppState app;
  const _ProfileSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<_ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends State<_ProfileSheet> {
  final _name = TextEditingController();
  final _grade = TextEditingController();
  final _goal = TextEditingController();
  bool _inited = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (!_inited) {
      _inited = true;
      _name.text = app.profileDraft.name;
      _grade.text = app.profileDraft.grade;
      _goal.text = app.profileDraft.goal;
      _name.addListener(() => app.profileDraft.name = _name.text);
      _grade.addListener(() => app.profileDraft.grade = _grade.text);
      _goal.addListener(() => app.profileDraft.goal = _goal.text);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _grade.dispose();
    _goal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Field('昵称', MInput(controller: _name, maxLength: 16, hint: '请输入你的称呼')),
        _Field('年级 / 身份', MInput(controller: _grade, maxLength: 20, hint: '高三 · 2027 届')),
        _Field('学习目标（选填）', MInput(controller: _goal, maxLength: 24, hint: '例如：数学冲刺 120+')),
        const SizedBox(height: 2),
        CtaBtn('保存资料', onTap: app.saveProfile),
      ],
    );
  }
}

/* ---------- 答疑 · 更多 ---------- */
class _MoreSheet extends StatelessWidget {
  final AppState app;
  const _MoreSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardBox(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              ListRow(icon: LucideIcons.copy, title: '复制整段对话', trailing: LucideIcons.chevronRight, onTap: app.copyAskAll),
              const Divider1(),
              ListRow(icon: LucideIcons.share, title: '分享这段对话', trailing: LucideIcons.chevronRight, onTap: app.shareAsk),
              const Divider1(),
              ListRow(icon: LucideIcons.refreshCw, title: '清空并开始新对话', trailing: LucideIcons.chevronRight, onTap: app.clearAsk),
              const Divider1(),
              ListRow(icon: LucideIcons.slidersHorizontal, title: '模型接入', trailing: LucideIcons.chevronRight, onTap: app.openSettings),
            ],
          ),
        ),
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
        Container(height: 12, width: 92, decoration: BoxDecoration(color: C.fill2, borderRadius: BorderRadius.circular(6))),
        const SizedBox(height: 9),
        Container(height: 9, width: double.infinity, decoration: BoxDecoration(color: C.fill2, borderRadius: BorderRadius.circular(5))),
        const SizedBox(height: 7),
        Container(height: 9, width: 168, decoration: BoxDecoration(color: C.fill2, borderRadius: BorderRadius.circular(5))),
      ],
    );
    // HTML 渲染器下 ShaderMask 依赖的 createImageBitmap 可能失败并拖垮整帧，Web 端改用透明度呼吸动画
    if (kIsWeb) return _PulseFade(child: bars);
    return Shimmer.fromColors(
      baseColor: C.fill2,
      highlightColor: C.dark ? const Color(0xFF3E3E46) : const Color(0xFFF6F6FA),
      child: bars,
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = app.accent;
    return Positioned.fill(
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
            boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 36, offset: Offset(0, 14))],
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
                    child: CircularProgressIndicator(strokeWidth: 2.2, valueColor: AlwaysStoppedAnimation<Color>(accent.hex), backgroundColor: C.hairline),
                  ),
                  const SizedBox(width: 8),
                  Text(app.single.loading ? 'AI 正在批改…' : '正在批改整卷…', style: ts(15.5, w: FontWeight.w700, color: C.strong)),
                ],
              ),
              const SizedBox(height: 16),
              _buildSkeleton(),
              const SizedBox(height: 14),
              Text(app.loadingSub, textAlign: TextAlign.center, style: ts(12.5, color: C.text2, h: 1.6)),
              const SizedBox(height: 16),
              Semantics(
                button: true,
                label: '取消批改',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => app.single.loading ? app.cancelSingle() : app.cancelExam(),
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: C.fill,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: C.line2),
                    ),
                    child: Text('取消', style: ts(13, w: FontWeight.w600, color: C.soft)),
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

/// 自绘 Toast：底部居中、最大宽 480、淡入 + 上滑 260ms。
/// 不使用 TDesign TMessage——其宽度固定且平板端会横向铺满，无法收束。
class ToastOverlay extends StatefulWidget {
  final AppState app;
  const ToastOverlay(this.app, {Key? key}) : super(key: key);

  @override
  State<ToastOverlay> createState() => _ToastOverlayState();
}

class _ToastOverlayState extends State<ToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  @override
  void initState() {
    super.initState();
    widget.app.addListener(_onAppChanged);
  }

  @override
  void didUpdateWidget(covariant ToastOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app != widget.app) {
      oldWidget.app.removeListener(_onAppChanged);
      widget.app.addListener(_onAppChanged);
    }
  }

  @override
  void dispose() {
    widget.app.removeListener(_onAppChanged);
    _ctrl.dispose();
    super.dispose();
  }

  void _onAppChanged() {
    final t = widget.app.toast;
    if (t.show) {
      if (_ctrl.isDismissed || _ctrl.isCompleted) _ctrl.forward(from: 0);
    } else if (_ctrl.status == AnimationStatus.completed ||
        _ctrl.status == AnimationStatus.forward) {
      _ctrl.reverse();
    }
  }

  IconData _iconFor(String theme) => switch (theme) {
        'success' => LucideIcons.circleCheck,
        'warning' => LucideIcons.circleAlert,
        'error' => LucideIcons.circleX,
        _ => LucideIcons.info,
      };

  Color _colorFor(String theme, Color accent) => switch (theme) {
        'success' => accent,
        'warning' => C.amber,
        'error' => C.red,
        _ => accent,
      };

  @override
  Widget build(BuildContext context) {
    final t = widget.app.toast;
    if (!t.show && _ctrl.isDismissed) return const SizedBox.shrink();
    final accent = widget.app.accent;
    final wide = AppLayout.of(context).isWide;
    final bottom = wide ? 104.0 : 150.0;
    final color = _colorFor(t.theme, accent.hex);

    return Positioned(
      left: 0,
      right: 0,
      bottom: bottom,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, child) {
            return Opacity(
              opacity: _ctrl.value,
              child: Transform.translate(
                offset: Offset(0, 18 * (1 - _ctrl.value)),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: child,
                  ),
                ),
              ),
            );
          },
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: C.elev,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: C.lineSoft),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 8)),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: color.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(_iconFor(t.theme), size: 18, color: color),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t.text,
                      style: ts(13, w: FontWeight.w600, color: C.strong, h: 1.45),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}


class _PulseFade extends StatefulWidget {
  final Widget child;
  const _PulseFade({Key? key, required this.child}) : super(key: key);

  @override
  State<_PulseFade> createState() => _PulseFadeState();
}

class _PulseFadeState extends State<_PulseFade> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 1.0).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut)),
      child: widget.child,
    );
  }
}
