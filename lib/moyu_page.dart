import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'html_view.dart';
import 'responsive.dart';
import 'state.dart';
import 'theme.dart';
import 'widgets.dart';

/// 摸鱼小程序内各原生弹层（三点菜单 / 评分 / 反馈）统一宽度：
/// 仿平板横屏居中收窄，左右留出明显空白，绝不左右铺满。
double moyuOverlayWidth(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return math.min(400.0, math.max(280.0, w * 0.58));
}

/// 「云游二高」小程序页面：进入即强制全屏横屏（隐藏标题栏与系统栏），
/// 顶部居中为三点「⋯」胶囊按钮，点击呼出 Flutter 原生小程序菜单底部弹层；
/// 系统返回键退出小程序后恢复竖屏与普通系统栏。
class MoyuPage extends StatefulWidget {
  final AppState app;
  const MoyuPage(this.app, {super.key});

  @override
  State<MoyuPage> createState() => _MoyuPageState();
}

class _MoyuPageState extends State<MoyuPage> with WidgetsBindingObserver {
  Timer? _immersiveTimer;
  bool _moyuStopped = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 监听应用状态：一旦小程序页被退出（返回键 / 菜单退出 / 页面栈回退），
    // 立刻停掉 WebView 里的音频并卸载页面——这一步必须发生在 WebView
    // 被拆除之前，否则旧页面仍在发声（BGM 停不下来）。
    widget.app.addListener(_onAppChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _enterLandscape();
    });
  }

  void _onAppChanged() {
    if (_moyuStopped) return;
    if (widget.app.sheet == 'moyu') return;
    _moyuStopped = true;
    disposeMoyuView();
  }

  @override
  void didChangeMetrics() {
    _applyImmersiveSticky();
  }

  void _applyImmersiveSticky() {
    if (!mounted) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _immersiveTimer?.cancel();
    _immersiveTimer = Timer(const Duration(milliseconds: 380), () {
      if (mounted) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
    });
  }

  Future<void> _enterLandscape() async {
    if (!mounted) return;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _applyImmersiveSticky();
  }

  @override
  void dispose() {
    _immersiveTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.app.removeListener(_onAppChanged);
    // 退出小程序解除方向锁定，让系统随传感器自由旋转；
    // UI 按当前横竖屏自动切换（横屏平板端、竖屏手机端）。
    resetPreferredOrientations();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    // 兜底：确保 WebView 里的音频被停掉、页面被卸载
    disposeMoyuView();
    super.dispose();
  }

  Future<void> _showMenuSheet(BuildContext context) async {
    // 仿平板横屏：底部弹层宽度收窄居中，两侧留出明显空白
    final maxSheetW = moyuOverlayWidth(context);
    await trackModalRoute(
      Navigator.of(context),
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: C.card,
        barrierColor: const Color(0x66000000),
        isScrollControlled: true,
        useSafeArea: true,
        constraints: BoxConstraints(maxWidth: maxSheetW),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (sheetContext) => _MoyuMenuSheet(
          onClose: () => Navigator.of(sheetContext).pop(),
          onAction: (action) async {
            Navigator.of(sheetContext).pop();
            // 等弹层关闭后再执行，避免连续叠弹窗时的路由冲突
            await Future<void>.delayed(const Duration(milliseconds: 80));
            if (!mounted) return;
            if (action == 'rating') {
              await _showRatingDialog();
            } else if (action == 'reload') {
              await reloadMoyuView();
            } else if (action == 'feedback') {
              await _showFeedbackDialog();
            } else if (action == 'exit') {
              // 退出小程序：走与系统返回键一致的页面回退（自动恢复竖屏与普通系统栏）
              widget.app.goBack();
            }
          },
        ),
      ),
    );
  }

  Future<void> _showFeedbackDialog() async {
    final text = await trackModalRoute(
      Navigator.of(context),
      showDialog<String>(
        context: context,
        builder: (_) => const _MoyuFeedbackDialog(),
      ),
    );
    if (!mounted || text == null) return;
    widget.app.tip('反馈已提交，感谢你的反馈', 'success');
  }

  Future<void> _showRatingDialog() async {
    final rating = await trackModalRoute(
      Navigator.of(context),
      showDialog<double>(
        context: context,
        builder: (_) => const _MoyuRatingDialog(),
      ),
    );
    if (!mounted || rating == null || rating <= 0) return;
    widget.app.tip('评分已提交，感谢你的支持', 'success');
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('moyu-page'),
      color: const Color(0xFF0C1A2A),
      child: SafeArea(
        // 沉浸横屏下左右也不留安全区黑边，画面真正铺满整块屏幕
        top: false,
        bottom: false,
        left: false,
        right: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(child: buildMoyuView()),
            Positioned(
              top: 6,
              left: 0,
              right: 0,
              child: Center(
                child: Tooltip(
                  message: '更多',
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: const ValueKey('moyu-more-btn'),
                      onTap: () => _showMenuSheet(context),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        width: 48,
                        height: 30,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0x80101C2B),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Icon(
                          LucideIcons.ellipsis,
                          size: 21,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoyuMenuSheet extends StatelessWidget {
  final VoidCallback onClose;
  final ValueChanged<String> onAction;
  const _MoyuMenuSheet({required this.onClose, required this.onAction});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('moyu-menu-sheet'),
        padding: const EdgeInsets.fromLTRB(24, 10, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: C.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  padding: const EdgeInsets.all(5),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: ClipOval(
                    child: Image.asset(
                      'assets/moyu_emblem.png',
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Container(
                        color: const Color(0xFF1455A8),
                        alignment: Alignment.center,
                        child: const Text(
                          '云',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '云游二高',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ts(17.5, w: FontWeight.w700, color: C.strong),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '汤镕彰@二高创客',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ts(13, color: C.text3),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('moyu-menu-close'),
                  tooltip: '关闭',
                  onPressed: onClose,
                  icon: Icon(LucideIcons.x, size: 20, color: C.text3),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Divider(height: 1, color: C.lineSoft),
            const SizedBox(height: 18),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _MenuActionItem(
                    key: const ValueKey('moyu-menu-rating'),
                    icon: LucideIcons.star,
                    label: '评分',
                    onTap: () => onAction('rating'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _MenuActionItem(
                    key: const ValueKey('moyu-menu-feedback'),
                    icon: LucideIcons.triangleAlert,
                    label: '反馈与投诉',
                    onTap: () => onAction('feedback'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _MenuActionItem(
                    key: const ValueKey('moyu-menu-reload'),
                    icon: LucideIcons.rotateCw,
                    label: '重新进入小程序',
                    onTap: () => onAction('reload'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Material(
              color: C.field,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                key: const ValueKey('moyu-menu-exit'),
                onTap: () => onAction('exit'),
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  height: 46,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(LucideIcons.logOut, size: 18, color: C.red),
                      const SizedBox(width: 8),
                      Text(
                        '退出小程序',
                        style: ts(14, w: FontWeight.w600, color: C.red),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                '此服务由yy2g.cxhhh.cn提供',
                key: const ValueKey('moyu-menu-provider'),
                style: ts(11.5, color: C.text4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuActionItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _MenuActionItem({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: C.field,
                borderRadius: BorderRadius.circular(15),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 25, color: C.strong),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: ts(12.5, color: C.text, h: 1.3),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoyuFeedbackDialog extends StatefulWidget {
  const _MoyuFeedbackDialog();

  @override
  State<_MoyuFeedbackDialog> createState() => _MoyuFeedbackDialogState();
}

class _MoyuFeedbackDialogState extends State<_MoyuFeedbackDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: C.card,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      constraints: BoxConstraints(maxWidth: moyuOverlayWidth(context)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: moyuOverlayWidth(context)),
        child: SingleChildScrollView(
          key: const ValueKey('moyu-feedback-card'),
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '反馈与投诉',
                style: ts(16.5, w: FontWeight.w700, color: C.strong),
              ),
              const SizedBox(height: 8),
              Text(
                '请描述你遇到的问题、投诉内容或改进建议，我们会认真阅读每一份反馈。',
                style: ts(12, color: C.text3, h: 1.5),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('moyu-feedback-input'),
                controller: _ctrl,
                autofocus: true,
                maxLines: 3,
                maxLength: 300,
                style: ts(14, color: C.text),
                decoration: InputDecoration(
                  hintText: '请描述你遇到的问题或建议…',
                  hintStyle: ts(13, color: C.text4),
                  filled: true,
                  fillColor: C.field,
                  counterText: '',
                  contentPadding: const EdgeInsets.all(12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: C.line),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const ValueKey('moyu-feedback-cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('取消', style: ts(13.5, color: C.text2)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const ValueKey('moyu-feedback-submit'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF07C160),
                    ),
                    onPressed: () => Navigator.of(context).pop(_ctrl.text),
                    child: Text('提交反馈', style: ts(13.5, color: Colors.white)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 小程序评分弹窗：0.5~5 颗星，点星星左半边给半星、右半边给整星
class _MoyuRatingDialog extends StatefulWidget {
  const _MoyuRatingDialog();

  @override
  State<_MoyuRatingDialog> createState() => _MoyuRatingDialogState();
}

class _MoyuRatingDialogState extends State<_MoyuRatingDialog> {
  double _rating = 0;
  static const double _starSize = 36;
  static const double _starGap = 4;
  static const Color _starOn = Color(0xFFFFB020);

  Widget _star(int index) {
    final fill = (_rating - index).clamp(0.0, 1.0);
    return GestureDetector(
      key: ValueKey('moyu-rating-star-$index'),
      behavior: HitTestBehavior.opaque,
      onTapDown: (d) {
        setState(() {
          _rating = d.localPosition.dx < _starSize / 2
              ? index + 0.5
              : index + 1.0;
        });
      },
      child: SizedBox(
        width: _starSize,
        height: _starSize + 10,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: Size(_starSize, _starSize),
              painter: _StarPainter(fill),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      key: const ValueKey('moyu-rating-dialog'),
      backgroundColor: C.card,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      constraints: BoxConstraints(maxWidth: moyuOverlayWidth(context)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        key: const ValueKey('moyu-rating-card'),
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '给「云游二高」评分',
              textAlign: TextAlign.center,
              style: ts(17, w: FontWeight.w700, color: C.strong),
            ),
            const SizedBox(height: 6),
            Text(
              _rating > 0 ? '${_rating.toStringAsFixed(1)} 分' : '点击星星评分',
              textAlign: TextAlign.center,
              style: ts(14, w: FontWeight.w600, color: _starOn),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 5; i++) ...[
                  if (i > 0) const SizedBox(width: _starGap),
                  _star(i),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '点星星左半边为半星，右半边为整星',
              textAlign: TextAlign.center,
              style: ts(12, color: C.text3),
            ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  key: const ValueKey('moyu-rating-cancel'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('取消', style: ts(13.5, color: C.text2)),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('moyu-rating-submit'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF07C160),
                    disabledBackgroundColor: C.line2,
                  ),
                  onPressed: _rating > 0
                      ? () => Navigator.of(context).pop(_rating)
                      : null,
                  child: Text('提交评分', style: ts(13.5, color: Colors.white)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StarPainter extends CustomPainter {
  final double fill;
  const _StarPainter(this.fill);

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = size.width * 0.44;
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final angle = -math.pi / 2 + i * math.pi / 5;
      final rad = i.isEven ? r : r * 0.42;
      final x = cx + rad * math.cos(angle);
      final y = cy + rad * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = C.line2);
    if (fill > 0) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, 0, size.width * fill, size.height));
      canvas.drawPath(path, Paint()..color = const Color(0xFFFFB020));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _StarPainter old) => old.fill != fill;
}
