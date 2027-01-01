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
                Text(
                  _open ? '收起参考答案' : '查看参考答案',
                  style: ts(12, w: FontWeight.w600, color: app.accent.hex),
                ),
                const SizedBox(width: 4),
                Icon(
                  _open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                  size: 14,
                  color: app.accent.hex,
                ),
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
                MdText(
                  '**答案：** ${q.answer}',
                  size: 12.5,
                  color: C.text,
                  height: 1.55,
                  dense: true,
                ),
                if (q.analysis.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  MdText(
                    '**解析：** ${q.analysis}',
                    size: 12,
                    color: C.text2,
                    height: 1.55,
                    dense: true,
                  ),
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
    final topPad = statusBarInset(context);
    // 内容铺满全屏（可滚动到状态栏背后），顶栏胶囊悬浮在状态栏下方；
    // 列表用上内边距让出状态栏 + 胶囊区，首屏位置与原来一致。
    return MaxWidthFrame(
      maxWidth: kPageMaxWidth,
      child: Stack(
        children: [
          Positioned.fill(
            child: app.dailySub == 'mistakes'
                ? _MistakeBook(app)
                : _rec(context),
          ),
          Positioned(
            top: topPad,
            left: 0,
            right: 0,
            child: TabTopBar(
              key: const ValueKey('home-top-bar'),
              title: '每日',
              trailing: _MistakeEntryBtn(
                count: app.mistakes.length,
                onTap: app.openMistakes,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _rec(BuildContext context) {
    final list = app.dailyList;
    final ai = app.daily.ai != null && app.daily.ai!.isNotEmpty;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        statusBarInset(context) + kTabTopBarHeight + 4,
        16,
        24 + BottomBarSpace.of(context),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 6, 0, 18),
          child: Row(
            children: [
              _memCell('${app.memory.days}', '天连续学习'),
              const SizedBox(width: 10),
              _memCell(
                '${_dueCount()}',
                '待复习',
                onTap: () {
                  app.openSheet('memory');
                },
              ),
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
              Text(
                '今日推荐',
                style: ts(16, w: FontWeight.w700, color: C.strong),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  ai ? 'AI 生成 · 3 题' : '依据记忆记录挑选 · 3 题',
                  style: ts(11.5, color: C.text3),
                ),
              ),
              _refreshBtn(),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, box) {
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
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 10),
          child: Text(
            'AI 内容仅供学习参考，分数不代表实际考试成绩',
            textAlign: TextAlign.center,
            style: ts(11, color: C.faint),
          ),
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
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(accent.hex),
                  ),
                )
              else
                Icon(LucideIcons.refreshCw, size: 14, color: accent.hex),
              const SizedBox(width: 4),
              Text(
                '换一批',
                style: ts(12, w: FontWeight.w600, color: accent.hex),
              ),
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
          Text(
            num,
            style: ts(20, w: FontWeight.w700, color: C.strong, h: 1.15),
          ),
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
              Text(
                '0${i + 1}',
                style: ts(12, w: FontWeight.w600, color: C.faint, ls: 1),
              ),
            ],
          ),
          const SizedBox(height: 9),
          MdText(
            q.stem,
            size: 14.5,
            weight: FontWeight.w500,
            color: C.text,
            height: 1.65,
            dense: true,
          ),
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
            decoration: BoxDecoration(
              color: C.lineSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: MdText(
              q.reason,
              size: 12,
              color: C.text2,
              height: 1.55,
              dense: true,
            ),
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
                    Text(
                      '练习此题',
                      style: ts(13, w: FontWeight.w600, color: accent.hex),
                    ),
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
}

/// 「记忆」页：两段式。
/// ① 个人描述 —— 用户自己固定「我是什么样的一个人」，AI 每次请求都会阅读但不可修改；
/// ② 薄弱点信息 —— AI 通过 Memory 工具自行补充/修改的长期记忆条目。
class MemoryPane extends StatefulWidget {
  final AppState app;
  const MemoryPane({Key? key, required this.app}) : super(key: key);

  @override
  State<MemoryPane> createState() => _MemoryPaneState();
}

class _MemoryPaneState extends State<MemoryPane> {
  late final TextEditingController _descCtrl = TextEditingController(
    text: widget.app.personalDescription,
  );
  bool _saved = false;

  @override
  void didUpdateWidget(MemoryPane old) {
    super.didUpdateWidget(old);
    // 外部（如导入/清档）改动了个人描述时同步输入框，但不打断用户正在编辑的内容
    if (widget.app.personalDescription != _descCtrl.text && !_saved) {
      _descCtrl.text = widget.app.personalDescription;
    }
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    super.dispose();
  }

  void _save() {
    widget.app.setPersonalDescription(_descCtrl.text);
    setState(() => _saved = true);
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final accent = app.accent;
    final notes = app.agentMemoryNotes;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + BottomBarSpace.of(context)),
      children: [
        // 第一段：个人描述（用户自己设定，AI 只读）
        const SectionTitle(
          '个人描述',
          padding: EdgeInsets.fromLTRB(2, 2, 2, 8),
          fontSize: 16,
        ),
        CardBox(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('daily-personal-desc-input'),
                controller: _descCtrl,
                maxLines: 5,
                minLines: 3,
                style: ts(13.5, color: C.text, h: 1.6),
                decoration: InputDecoration(
                  hintText: '描述一下你是什么样的人，例如：高三理科生，基础中等，函数与解析几何容易失分，希望讲解简洁一些……',
                  hintStyle: ts(12.5, color: C.text3, h: 1.6),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                onChanged: (_) {
                  if (_saved) setState(() => _saved = false);
                },
              ),
              const Divider1(),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  GestureDetector(
                    key: const ValueKey('daily-personal-desc-save'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _save,
                    child: Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: accent.hex,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Center(
                        child: Text(
                          _saved ? '已保存' : '保存',
                          style: ts(
                            12.5,
                            w: FontWeight.w600,
                            color: accent.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        // 学情总结（算法模型：知识点级掌握度 + 补漏 + 建议）
        SectionTitle(
          '学情总结（算法）',
          sub: app.learnCore.hasData ? '根据你的批改与错题自动估计的掌握度' : '完成一次批改后自动生成',
          padding: const EdgeInsets.fromLTRB(2, 2, 2, 8),
          fontSize: 16,
        ),
        CardBox(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!app.learnCore.hasData)
                Text(
                  '完成一次批改或存入错题后，这里会显示模型估计的掌握度、薄弱点与下一步建议。',
                  style: ts(12.5, color: C.text3, h: 1.6),
                )
              else ...[
                Text(app.learnSummaryText, style: ts(13, color: C.text, h: 1.65)),
                if (app.learnWeakKps.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final w in app.learnWeakKps.take(6))
                        ChipTag(
                          '${w['subjectName']}·${w['name']} ${((w['mastery'] as num) * 100).round()}%',
                          green: false,
                        ),
                    ],
                  ),
                ],
                if (app.dueMistakeCount > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    '错题本今天有 ${app.dueMistakeCount} 题到期，建议先复习。',
                    style: ts(12, color: C.text3),
                  ),
                ],
                if (app.learnWeakKps.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  GestureDetector(
                    key: const ValueKey('learn-core-refresh-daily'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      app.closeSheet();
                      app.switchTab('home');
                      app.nextDaily();
                    },
                    child: Container(
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: accent.hex,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '按薄弱点换一批题',
                        style: ts(12.5, w: FontWeight.w600, color: accent.ink),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        // 第二段：薄弱点信息（AI 通过工具自行补充）
        const SectionTitle(
          '薄弱点信息',
          sub: 'AI 在讲题与答疑中自行补充的记忆',
          padding: EdgeInsets.fromLTRB(2, 2, 2, 8),
          fontSize: 16,
        ),
        if (notes.isEmpty)
          CardBox(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
            child: Column(
              children: [
                Text(
                  '暂无薄弱点信息',
                  textAlign: TextAlign.center,
                  style: ts(14.5, w: FontWeight.w600, color: C.soft),
                ),
                const SizedBox(height: 6),
                Text(
                  '在讲题或答疑中说出薄弱点、反复出错时，AI 会自动补充到这里',
                  textAlign: TextAlign.center,
                  style: ts(12, color: C.text3, h: 1.6),
                ),
              ],
            ),
          )
        else
          CardBox(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            child: Column(
              children: [
                for (var i = 0; i < notes.length && i < 30; i++) ...[
                  if (i > 0) const Divider1(),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ChipTag(
                          _memoryKindLabel(notes[i].kind),
                          green: notes[i].kind == 'weakness',
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: MdText(
                            notes[i].content,
                            size: 13,
                            color: C.text,
                            height: 1.55,
                            dense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  static String _memoryKindLabel(String kind) => switch (kind) {
    'weakness' => '薄弱点',
    'preference' => '偏好',
    _ => '备注',
  };
}

/// 每日页右上角「错题本」入口
class _MistakeEntryBtn extends StatelessWidget {
  final int count;
  final VoidCallback onTap;
  const _MistakeEntryBtn({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.read(context).accent.hex;
    return Semantics(
      button: true,
      label: '错题本，共 $count 题',
      child: GestureDetector(
        key: const ValueKey('daily-mistake-entry'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: C.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: C.lineSoft),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.bookMarked, size: 14, color: accent),
              const SizedBox(width: 5),
              Text(
                '错题本',
                style: ts(12.5, w: FontWeight.w600, color: C.strong),
              ),
              if (count > 0) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withOpacity(C.dark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '$count',
                    style: ts(10.5, w: FontWeight.w700, color: accent),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 错题本：回顾错题、重做、举一反三
class _MistakeBook extends StatefulWidget {
  final AppState app;
  const _MistakeBook(this.app);

  @override
  State<_MistakeBook> createState() => _MistakeBookState();
}

class _MistakeBookState extends State<_MistakeBook> {
  String _filter = '';
  String _expandId = '';

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final accent = app.accent.hex;
    final all = app.mistakes;
    final list = _filter.isEmpty
        ? all
        : all.where((e) {
            final blob = '${e.question} ${e.knowledge} ${e.weakPoint} ${e.no}'
                .toLowerCase();
            return blob.contains(_filter.toLowerCase());
          }).toList();
    // 按知识点去重生成筛选标签
    final kps = <String>[];
    for (final e in all) {
      final k = e.primaryKp;
      if (k.isNotEmpty && !kps.contains(k)) kps.add(k);
      if (kps.length >= 8) break;
    }
    return ListView(
      key: const ValueKey('mistake-book'),
      padding: EdgeInsets.fromLTRB(
        16,
        statusBarInset(context) + kTabTopBarHeight + 4,
        16,
        24 + BottomBarSpace.of(context),
      ),
      children: [
        Row(
          children: [
            Text(
              '错题本',
              style: ts(16, w: FontWeight.w700, color: C.strong),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                all.isEmpty
                    ? '存入批改报告里的错题'
                    : '共 ${all.length} 题${app.dueMistakeCount > 0 ? ' · 今日待复习 ${app.dueMistakeCount}' : ''} · 回顾 · 重做 · 举一反三',
                style: ts(11.5, color: C.text3),
              ),
            ),
            GestureDetector(
              key: const ValueKey('mistake-back'),
              behavior: HitTestBehavior.opaque,
              onTap: app.closeMistakes,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.chevronLeft, size: 15, color: C.text3),
                    Text(
                      '返回推荐',
                      style: ts(12.5, w: FontWeight.w600, color: C.text2),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (all.isEmpty)
          CardBox(
            child: Column(
              children: [
                CatBotArt(size: 96),
                const SizedBox(height: 10),
                Text(
                  '错题本还是空的',
                  style: ts(15, w: FontWeight.w700, color: C.strong),
                ),
                const SizedBox(height: 6),
                Text(
                  '在答疑里让 AI 批改作答后，点报告卡上的「存入错题本」，\n这里就能按知识点回顾、重做和举一反三。',
                  textAlign: TextAlign.center,
                  style: ts(12, color: C.text3, h: 1.6),
                ),
              ],
            ),
          )
        else ...[
          if (kps.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SizedBox(
                height: 30,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _filterChip(
                      '全部',
                      _filter.isEmpty,
                      () => setState(() => _filter = ''),
                    ),
                    for (final k in kps) ...[
                      const SizedBox(width: 6),
                      _filterChip(
                        k,
                        _filter == k,
                        () => setState(() => _filter = _filter == k ? '' : k),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          for (final e in list) _entry(e, accent),
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 10),
            child: Text(
              '错题仅保存在本机，随数据备份一同导出',
              textAlign: TextAlign.center,
              style: ts(11, color: C.faint),
            ),
          ),
        ],
      ],
    );
  }

  Widget _filterChip(String label, bool sel, VoidCallback onTap) {
    final accent = widget.app.accent;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: sel ? accent.hex : C.card,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: sel ? accent.hex : C.lineSoft),
        ),
        child: Text(
          label,
          style: ts(
            12,
            w: sel ? FontWeight.w700 : FontWeight.w500,
            color: sel ? accent.ink : C.text2,
          ),
        ),
      ),
    );
  }

  Widget _entry(MistakeEntry e, Color accent) {
    final app = widget.app;
    final open = _expandId == e.id;
    final ratio = e.fullScore <= 0
        ? 0.0
        : (e.score / e.fullScore).clamp(0.0, 1.0);
    final scoreColor = ratio >= 0.8
        ? accent
        : ratio >= 0.6
        ? C.blue
        : ratio >= 0.4
        ? C.amber
        : C.red;
    final date = e.savedAt.length >= 10
        ? e.savedAt.substring(0, 10)
        : e.savedAt;
    return Container(
      key: ValueKey('mistake-${e.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 10),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: C.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (e.no.trim().isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: C.fill2,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    e.no.trim(),
                    style: ts(11.5, w: FontWeight.w700, color: C.soft),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (e.primaryKp.isNotEmpty)
                Flexible(
                  child: ChipTag(e.primaryKp, green: e.weakPoint.isNotEmpty),
                ),
              const Spacer(),
              Text(
                e.report.isNotEmpty
                    ? reportScoreText(e.report)
                    : (e.fullScore > 0
                          ? '${fmtScore(e.score)}/${fmtScore(e.fullScore)}'
                          : '—'),
                style: ts(13, w: FontWeight.w700, color: scoreColor),
              ),
            ],
          ),
          const SizedBox(height: 9),
          MdText(
            e.question,
            size: 14,
            weight: FontWeight.w500,
            color: C.text,
            height: 1.62,
            dense: true,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '入库 $date'
                '${e.reviewCount > 0 ? ' · 已重练 ${e.reviewCount} 次（对 ${e.correctCount}）' : ''}',
                style: ts(11, color: C.text4),
              ),
              const Spacer(),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _expandId = open ? '' : e.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        open ? '收起错因' : '回顾错因',
                        style: ts(12.5, w: FontWeight.w600, color: accent),
                      ),
                      Icon(
                        open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                        size: 14,
                        color: accent,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _scheduleChip(e),
              const Spacer(),
              _reviewBtn(
                key: ValueKey('mistake-remember-${e.id}'),
                label: '记住了',
                filled: true,
                onTap: () => app.markMistakeReview(e, correct: true),
              ),
              const SizedBox(width: 6),
              _reviewBtn(
                key: ValueKey('mistake-again-${e.id}'),
                label: '还不会',
                filled: false,
                onTap: () => app.markMistakeReview(e, correct: false),
              ),
            ],
          ),
          if (open)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: C.fill2,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final err in e.errors) ...[
                    if (err.quote.isNotEmpty) ...[
                      Text(
                        '原文：${err.quote}',
                        style: ts(
                          12.5,
                          w: FontWeight.w600,
                          color: C.text,
                          h: 1.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        err.note.isNotEmpty ? err.note : err.detail,
                        style: ts(12, color: C.text2, h: 1.62),
                      ),
                    ] else ...[
                      Text(
                        err.title,
                        style: ts(
                          12.5,
                          w: FontWeight.w600,
                          color: C.text,
                          h: 1.5,
                        ),
                      ),
                      if (err.detail.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          err.detail,
                          style: ts(12, color: C.text2, h: 1.62),
                        ),
                      ],
                    ],
                    const SizedBox(height: 7),
                  ],
                  if (e.tips.isNotEmpty) ...[
                    Text(
                      'Tips',
                      style: ts(11.5, w: FontWeight.w700, color: accent),
                    ),
                    const SizedBox(height: 3),
                    for (final t in e.tips)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          '· $t',
                          style: ts(12, color: C.text2, h: 1.6),
                        ),
                      ),
                  ],
                  if (e.comment.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(e.comment, style: ts(12, color: C.text2, h: 1.62)),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              _action(
                key: ValueKey('mistake-redo-${e.id}'),
                icon: LucideIcons.rotateCcw,
                label: '重做',
                filled: true,
                onTap: () => app.redoMistake(e),
              ),
              const SizedBox(width: 8),
              _action(
                key: ValueKey('mistake-analogize-${e.id}'),
                icon: LucideIcons.sparkles,
                label: '举一反三',
                onTap: () => app.analogizeMistake(e),
              ),
              const Spacer(),
              GestureDetector(
                key: ValueKey('mistake-remove-${e.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => app.removeMistake(e),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(LucideIcons.trash2, size: 16, color: C.text4),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 错题复习状态：待复习 / N 分钟后复习 / 隔 N 天 / 已稳定
  Widget _scheduleChip(MistakeEntry e) {
    final now = DateTime.now().millisecondsSinceEpoch;
    String label;
    Color color;
    // 到期优先于「已稳定」：否则标题里的待复习数与卡片状态对不上
    if (e.isDue) {
      label = '待复习';
      color = C.red;
    } else if (e.isSteady) {
      label = '已稳定';
      color = widget.app.accent.hex;
    } else if (e.interval == 0) {
      // 刚点过「还不会」：10 分钟后再来，避免误显示成「隔 1 天」
      final mins = ((e.dueAt - now) / 60000).ceil();
      label = mins <= 1 ? '马上复习' : '$mins 分钟后复习';
      color = C.amber;
    } else {
      final days = ((e.dueAt - now) / 86400000).ceil();
      label = '隔 ${days < 1 ? 1 : days} 天';
      color = C.text3;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: C.dark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(label, style: ts(10.5, w: FontWeight.w700, color: color)),
    );
  }

  /// 间隔复习自评按钮（会了 / 还不会）
  Widget _reviewBtn({
    Key? key,
    required String label,
    required bool filled,
    required VoidCallback onTap,
  }) {
    final accent = widget.app.accent;
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: filled
              ? accent.hex
              : accent.hex.withValues(alpha: C.dark ? 0.16 : 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: filled ? accent.hex : accent.hex.withValues(alpha: 0.4),
          ),
        ),
        child: Center(
          child: Text(
            label,
            style: ts(
              11.5,
              w: FontWeight.w600,
              color: filled ? accent.ink : accent.hex,
            ),
          ),
        ),
      ),
    );
  }

  Widget _action({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool filled = false,
  }) {
    final accent = widget.app.accent;
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: filled
              ? accent.hex
              : accent.hex.withOpacity(C.dark ? 0.16 : 0.10),
          borderRadius: BorderRadius.circular(17),
          border: Border.all(
            color: filled ? accent.hex : accent.hex.withOpacity(0.4),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: filled ? accent.ink : accent.hex),
            const SizedBox(width: 5),
            Text(
              label,
              style: ts(
                12.5,
                w: FontWeight.w600,
                color: filled ? accent.ink : accent.hex,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
