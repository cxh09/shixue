import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../md.dart';
import '../models.dart';
import '../responsive.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

/// 题卡内的折叠答案区：默认收起，避免一进来就看到答案。
class _AnswerFold extends StatefulWidget {
  final DailyQuestion q;
  const _AnswerFold(this.q, {Key? key}) : super(key: key);
  @override
  State<_AnswerFold> createState() => _AnswerFoldState();
}

class _AnswerFoldState extends State<_AnswerFold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final q = widget.q;
    if (q.answer.isEmpty && q.analysis.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_open ? '收起参考答案' : '查看参考答案',
                    style: ts(12, w: FontWeight.w600, color: app.accent.hex)),
                const SizedBox(width: 4),
                Icon(_open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                    size: 14, color: app.accent.hex),
              ],
            ),
          ),
        ),
        if (_open)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: C.fill2,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MdText('**答案：** ${q.answer}',
                    size: 12.5, color: C.text, height: 1.55, dense: true),
                if (q.analysis.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  MdText('**解析：** ${q.analysis}',
                      size: 12, color: C.text2, height: 1.55, dense: true),
                ],
              ],
            ),
          ),
      ],
    );
  }

  AppState get app => AppScope.of(context);
}

class DailyTab extends StatelessWidget {
  final AppState app;
  const DailyTab(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // 订阅全局状态：切到每日页后，分段切换与每日题更新即时刷新
    final app = AppScope.of(context);
    return MaxWidthFrame(
      maxWidth: kPageMaxWidth,
      child: Column(
        children: [
          // 顶部分段控件固定宽度 168（两段各 81 + 左右内边距 3），水平居中
          SizedBox(
            height: 56,
            child: Center(child: _subSwitch()),
          ),
          Expanded(
            child: app.dailySub == 'rec'
                ? _rec(context)
                : MaxWidthFrame(maxWidth: 760, child: _weak(context)),
          ),
        ],
      ),
    );
  }

  Widget _subSwitch() {
    final accent = app.accent;
    const opts = [MapEntry('推荐', 'rec'), MapEntry('薄弱点', 'weak')];
    final idx = app.dailySub == 'weak' ? 1 : 0;
    return Container(
      key: const ValueKey('daily-sub-switch'),
      width: 168,
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: C.fill2, borderRadius: BorderRadius.circular(18)),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: ButtonStrip.kAnim,
            curve: Curves.easeOutCubic,
            alignment: idx == 0 ? Alignment.centerLeft : Alignment.centerRight,
            child: Container(
              width: 81,
              height: 30,
              decoration: BoxDecoration(color: accent.hex, borderRadius: BorderRadius.circular(15)),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final o in opts)
                Semantics(
                  button: true,
                  selected: o.value == app.dailySub,
                  label: o.key,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (o.value == app.dailySub) return;
                      app.dailySub = o.value;
                      app.touch();
                    },
                    child: SizedBox(
                      width: 81,
                      height: 30,
                      child: Center(
                        child: Text(
                          o.key,
                          style: ts(14,
                              w: FontWeight.w700,
                              color: o.value == app.dailySub ? accent.ink : C.text2),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rec(BuildContext context) {
    final list = app.dailyList;
    final ai = app.daily.ai != null && app.daily.ai!.isNotEmpty;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 6, 0, 18),
          child: Row(
            children: [
              _memCell('${app.memory.days}', '天连续学习'),
              const SizedBox(width: 10),
              _memCell('${_dueCount()}', '待复习', onTap: () {
                app.dailySub = 'weak';
                app.touch();
              }),
              const SizedBox(width: 10),
              _memCell('${app.memory.weak.length}', '个薄弱点'),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 2, 2, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text('今日推荐', style: ts(16, w: FontWeight.w700, color: C.strong)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(ai ? 'AI 生成 · 3 题' : '依据记忆记录挑选 · 3 题', style: ts(11.5, color: C.text3)),
              ),
              _refreshBtn(),
            ],
          ),
        ),
        LayoutBuilder(builder: (context, box) {
          if (box.maxWidth < 760) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < list.length; i++) _qcard(list[i], i),
              ],
            );
          }
          final cardW = (box.maxWidth - 12) / 2;
          return Wrap(
            spacing: 12,
            runSpacing: 0,
            children: [
              for (var i = 0; i < list.length; i++)
                SizedBox(width: cardW, child: _qcard(list[i], i)),
            ],
          );
        }),
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 10),
          child: Text('AI 内容仅供学习参考，分数不代表实际考试成绩', textAlign: TextAlign.center, style: ts(11, color: C.faint)),
        ),
      ],
    );
  }

  /// 推荐列表的刷新入口：放在「今日推荐」标题行，避免悬浮按钮压住题卡「去练这道」
  Widget _refreshBtn() {
    final accent = app.accent;
    return Semantics(
      button: true,
      label: '换一批题目',
      child: GestureDetector(
        key: const ValueKey('daily-refresh'),
        behavior: HitTestBehavior.opaque,
        onTap: app.nextDaily,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: C.card,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: C.lineSoft),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (app.daily.loading)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, valueColor: AlwaysStoppedAnimation<Color>(accent.hex)),
                )
              else
                Icon(LucideIcons.refreshCw, size: 14, color: accent.hex),
              const SizedBox(width: 4),
              Text('换一批', style: ts(12, w: FontWeight.w600, color: accent.hex)),
            ],
          ),
        ),
      ),
    );
  }

  int _dueCount() {
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    return app.memory.points.where((p) {
      if (!p.isWeak) return false;
      final t = DateTime.tryParse(p.lastAt);
      return t == null || t.isBefore(cutoff);
    }).length;
  }

  Widget _memCell(String num, String label, {VoidCallback? onTap}) {
    final cell = Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 11),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(num, style: ts(20, w: FontWeight.w700, color: C.strong, h: 1.15)),
          const SizedBox(height: 3),
          Text(label, style: ts(11, color: C.text2)),
        ],
      ),
    );
    return Expanded(
      child: onTap == null
          ? cell
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: cell,
            ),
    );
  }

  Widget _qcard(DailyQuestion q, int i) {
    final accent = app.accent;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: q.weak ? accent.a(0.35) : C.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ChipTag(q.kp, green: q.weak),
              Text('0${i + 1}', style: ts(12, w: FontWeight.w600, color: C.faint, ls: 1)),
            ],
          ),
          const SizedBox(height: 9),
          MdText(q.stem, size: 14.5, weight: FontWeight.w500, color: C.text, height: 1.65, dense: true),
          const SizedBox(height: 10),
          Row(
            children: [
              Text('难度 ${q.level}', style: ts(11.5, color: C.text3)),
              const SizedBox(width: 12),
              Text('建议 ${q.time}', style: ts(11.5, color: C.text3)),
            ],
          ),
          const SizedBox(height: 9),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(color: C.lineSoft, borderRadius: BorderRadius.circular(10)),
            child: MdText(q.reason, size: 12, color: C.text2, height: 1.55, dense: true),
          ),
          _AnswerFold(q, key: ValueKey('answer-${q.id}-${q.stem}')),
          Align(
            alignment: Alignment.centerRight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => app.practiceDaily(q),
              child: Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('练习此题', style: ts(13, w: FontWeight.w600, color: accent.hex)),
                    Icon(LucideIcons.chevronRight, size: 16, color: accent.hex),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _weak(BuildContext context) {
    if (app.memory.weak.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(28, 64, 28, 30),
        children: [
          const Center(child: CatBotArt()),
          const SizedBox(height: 10),
          Text('暂无薄弱点', textAlign: TextAlign.center, style: ts(15, w: FontWeight.w600, color: C.soft)),
          const SizedBox(height: 6),
          Text('完成批改后，将在此显示需重点复习的知识点',
              textAlign: TextAlign.center, style: ts(12.5, color: C.text3, h: 1.65)),
        ],
      );
    }
    final weak = app.memory.weakPointsSorted.map((p) => p.kp).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 2, 2, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('薄弱知识点', style: ts(16, w: FontWeight.w700, color: C.strong)),
              const SizedBox(width: 8),
              Expanded(child: Text('来自批改与讲题记录', style: ts(11.5, color: C.text3))),
            ],
          ),
        ),
        CardBox(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          child: Column(
            children: [
              for (var i = 0; i < weak.length; i++) ...[
                if (i > 0) const Divider1(),
                ListRow(
                  icon: LucideIcons.circleAlert,
                  title: weak[i],
                  value: '去练习',
                  trailing: LucideIcons.chevronRight,
                  onTap: () => app.practiceWeak(weak[i]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
