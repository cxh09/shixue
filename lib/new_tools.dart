import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'image_viewer.dart';
import 'md.dart';
import 'models.dart';
import 'pricing.dart';
import 'responsive.dart';
import 'state.dart';
import 'theme.dart';
import 'transitions.dart';
import 'widgets.dart';

/* ============================================================
 * LLM 工具展示组件：ShowReport 报告卡 / AskForUpload 上传卡 / 消息 Token 行
 * ============================================================ */

/// 消息底部的 Tokens 消耗行：输入 / 输出 / 思考 + 预估费用
class TokenUsageLine extends StatelessWidget {
  final ChatMsg m;
  const TokenUsageLine(this.m, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (!m.hasTokens) return const SizedBox.shrink();
    final app = AppScope.read(context);
    final e = app.priceEstimate(m);
    final parts = <String>[
      '输入 ${_fmtTok(m.tokPrompt)}',
      '输出 ${_fmtTok(m.tokCompletion)}',
      if (m.tokReasoning > 0) '思考 ${_fmtTok(m.tokReasoning)}',
      if (m.tokCacheHit > 0) '缓存命中 ${_fmtTok(m.tokCacheHit)}',
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        label: '本次消耗 ${parts.join('，')}',
        child: Row(
          children: [
            Icon(LucideIcons.coins, size: 12, color: C.text4),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '${parts.join(' · ')}  |  '
                '${e.available ? '预估 ${formatPrice(e.yuan)} · ${e.label}' : '未设单价'}',
                key: const ValueKey('msg-token-line'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ts(11, color: C.text4),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              key: const ValueKey('msg-token-price'),
              onTap: () => app.openSheet('tokenPrice'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.settings2, size: 11, color: C.text3),
                    const SizedBox(width: 3),
                    Text('单价', style: ts(11, color: C.text3)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _fmtTok(int n) => n >= 1000
      ? '${(n / 1000).toStringAsFixed(n >= 100000 ? 0 : 1)}k'
      : '$n';

}

/// 消息操作栏右侧的预估价格胶囊：点击打开单价设置
class MsgCostChip extends StatelessWidget {
  final ChatMsg m;
  const MsgCostChip(this.m, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (!m.hasTokens) return const SizedBox.shrink();
    final app = AppScope.read(context);
    final e = app.priceEstimate(m);
    final text = e.available ? '预估 ${formatPrice(e.yuan)}' : '设置单价';
    return GestureDetector(
      key: const ValueKey('msg-cost-chip'),
      behavior: HitTestBehavior.opaque,
      onTap: () => app.openMsgCost(m),
      child: Semantics(
        button: true,
        label: e.available
            ? '本次预估费用 ${formatPrice(e.yuan)}，${e.label}，点击设置单价'
            : '设置单价以估算费用',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: C.fill,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: C.lineSoft),
          ),
          child: Text(
            text,
            style: ts(11, color: C.text3, w: FontWeight.w500),
          ),
        ),
      ),
    );
  }
}

/// 分数环配色（与批改结果页 ScoreRing 一致：≥80% 青绿、≥60% 蓝、≥40% 琥珀、其余红）
Color reportScoreColor(double ratio, Color accent) => ratio >= 0.8
    ? accent
    : ratio >= 0.6
    ? C.blue
    : ratio >= 0.4
    ? C.amber
    : C.red;

/// 单题报告内容片段（分数环 + 评语 + 错误标注 + 错因 + Tips），多题时由外层报告卡复用
class _ItemReportBody extends StatelessWidget {
  final ReportItem item;
  final Color accentColor;
  final bool compact;
  const _ItemReportBody(this.item, this.accentColor, {this.compact = false});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final full = item.fullScore > 0 ? item.fullScore : 0.0;
    final ratio = full <= 0
        ? 0.0
        : (item.score / full).clamp(0.0, 1.0).toDouble();
    final ringColor = reportScoreColor(ratio, accentColor);
    final verdictMode = item.usesVerdict;
    final verdictText = item.gradeLabel;
    final annots = item.errors.where((e) => e.quote.isNotEmpty).toList();
    final causes = item.errors.where((e) => e.quote.isEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 分数行：有评分细则显示分数环，无评分细则显示 全对/半对/全错 三档判定
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (verdictMode)
              VerdictRing(label: verdictText, size: 62)
            else
              SizedBox(
                width: 62,
                height: 62,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        color: ringColor.withOpacity(0.12),
                        shape: BoxShape.circle,
                        border: Border.all(color: ringColor, width: 2.5),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          fmtScoreShort(item.score),
                          style: ts(19, w: FontWeight.w800, color: C.strong, h: 1.05),
                        ),
                        if (full > 0)
                          Text(
                            '/ ${fmtScoreShort(full)}',
                            style: ts(10, color: C.text2, h: 1.2),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (verdictMode)
                        BadgeTag('无评分细则 · 三档判定', tone: 'amber')
                      else ...[
                        BadgeTag('按评分细则给分', tone: 'green'),
                        if (full > 0) BadgeTag('得分率 ${(ratio * 100).round()}%'),
                      ],
                    ],
                  ),
                  if (item.knowledge.isNotEmpty) ...[
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: item.knowledge.map((k) => ChipTag(k)).toList(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (item.comment.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          MdText(
            item.comment,
            size: compact ? 13 : 13.5,
            color: C.soft,
            height: 1.75,
            dense: true,
          ),
        ],
        if (annots.isNotEmpty) ...[
          const SizedBox(height: 14),
          _reportSection('错误标注', '${annots.length} 处'),
          for (final a in annots)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration: BoxDecoration(
                  color: C.red.withOpacity(C.dark ? 0.12 : 0.06),
                  borderRadius: BorderRadius.circular(10),
                  border: Border(
                    left: BorderSide(color: C.red.withOpacity(0.7), width: 3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (a.quote.isNotEmpty) ...[
                      Text(
                        '原文：${a.quote}',
                        style: ts(12.5, w: FontWeight.w600, color: C.text, h: 1.55),
                      ),
                      const SizedBox(height: 3),
                    ],
                    Text(
                      a.note.isNotEmpty ? a.note : a.detail,
                      style: ts(12, color: C.text2, h: 1.65),
                    ),
                  ],
                ),
              ),
            ),
        ],
        if (causes.isNotEmpty) ...[
          const SizedBox(height: 12),
          _reportSection('错因分析', '${causes.length} 处问题'),
          for (var i = 0; i < causes.length; i++)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 9),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    margin: const EdgeInsets.only(top: 1),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: C.fill2,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${i + 1}',
                      style: ts(10.5, w: FontWeight.w700, color: C.soft),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MdText(
                          causes[i].title,
                          size: 13,
                          weight: FontWeight.w600,
                          color: C.text,
                          height: 1.45,
                          dense: true,
                        ),
                        if (causes[i].detail.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          MdText(
                            causes[i].detail,
                            size: 12.5,
                            color: C.text2,
                            height: 1.7,
                            dense: true,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (item.tips.isNotEmpty) ...[
          const SizedBox(height: 14),
          _reportSection('Tips · 提分建议', null),
          for (var i = 0; i < item.tips.length; i++)
            Padding(
              padding: EdgeInsets.only(bottom: i == item.tips.length - 1 ? 0 : 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 9),
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accentColor.withOpacity(0.75),
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: MdText(
                      item.tips[i],
                      size: 13,
                      color: C.soft,
                      height: 1.7,
                      dense: true,
                    ),
                  ),
                ],
              ),
            ),
        ],
        // 错题本操作
        Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.allCorrect
                        ? '本题已全部答对，无需存入错题本'
                        : (item.weakPoints.isNotEmpty
                              ? '薄弱点：${item.weakPoints.join('、')}'
                              : '核对错因后，建议放进错题本定期重做'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ts(11.5, color: C.text3, h: 1.5),
                  ),
                ),
                const SizedBox(width: 8),
                if (!item.allCorrect)
                  Builder(
                  builder: (ctx) {
                    final saved = app.inMistakes(item);
                    return GestureDetector(
                      key: const ValueKey('report-save-mistake'),
                      behavior: HitTestBehavior.opaque,
                      onTap: saved ? null : () => app.saveMistake(item),
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: saved
                              ? C.fill
                              : accentColor.withOpacity(C.dark ? 0.16 : 0.10),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: saved
                                ? C.lineSoft
                                : accentColor.withOpacity(0.45),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              saved ? LucideIcons.bookmarkCheck : LucideIcons.bookmarkPlus,
                              size: 14,
                              color: saved ? C.text3 : accentColor,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              saved ? '已存入错题本' : '存入错题本',
                              style: ts(
                                12.5,
                                w: FontWeight.w600,
                                color: saved ? C.text3 : accentColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 报告卡分区标题：复用公共 SectionTitle，固定报告卡的字号与间距。
SectionTitle _reportSection(String title, [String? trailing]) => SectionTitle(
      title,
      trailing: trailing,
      padding: const EdgeInsets.only(bottom: 8),
      fontSize: 13,
    );

/// 打开批改报告详情页（全屏新页面）：聊天里的报告只显示摘要卡片，点击才进入完整报告
Future<void> showReportDetail(BuildContext context, ReportToolArgs r) {
  final app = AppScope.read(context);
  return trackModalRoute(
    Navigator.of(context),
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: '批改报告',
      barrierColor: const Color(0xF20A0A0C),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, a1, a2) => AppScope(
        app: app,
        child: Material(color: C.bg, child: ReportDetailPage(r: r)),
      ),
      transitionBuilder: popupFadeScaleTransition,
    ),
  );
}

/// ShowReport 批改报告摘要卡片：卡片只展示判分 / 三档判定与题目摘要，
/// 点击整张卡片进入 [ReportDetailPage] 查看完整批改报告。
class ReportToolCard extends StatelessWidget {
  final ChatMsg m;
  const ReportToolCard(this.m, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final r = m.reportTool;
    if (r == null || r.count == 0) return const SizedBox.shrink();
    final accent = app.accent.hex;
    final items = r.resolvedItems;
    final isExam = r.isExam;
    final single = !isExam && items.length == 1 ? items.first : null;
    final title = isExam ? '整卷批改报告' : '批改报告';
    return GestureDetector(
      key: const ValueKey('report-tool-card'),
      behavior: HitTestBehavior.opaque,
      onTap: () => showReportDetail(context, r),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        decoration: BoxDecoration(
          color: C.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: C.lineSoft),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: accent.withOpacity(C.dark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(LucideIcons.fileCheck2, size: 19, color: accent),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        title,
                        style: ts(14.5, w: FontWeight.w700, color: C.strong),
                      ),
                      const Spacer(),
                      Text(
                        '查看完整报告',
                        style: ts(11.5, w: FontWeight.w600, color: accent),
                      ),
                      Icon(LucideIcons.chevronRight, size: 15, color: accent),
                    ],
                  ),
                  const SizedBox(height: 7),
                  if (single != null)
                    Row(
                      children: [
                        _scorePill(single, accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _cardSubtitle(single),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ts(12.5, color: C.text2, h: 1.5),
                          ),
                        ),
                      ],
                    )
                  else
                    Text(
                      _multiSummary(r, items),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(12.5, color: C.text2, h: 1.5),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _cardSubtitle(ReportItem it) {
    final stem = it.stem.trim();
    if (stem.isNotEmpty) return stem;
    final comment = it.comment.trim();
    if (comment.isNotEmpty) return comment;
    return '点击查看完整批改报告';
  }

  static String _multiSummary(ReportToolArgs r, List<ReportItem> items) {
    if (r.isExam) {
      final e = r.exam!;
      return '共 ${e.count} 题 · 得分 ${fmtScoreShort(e.score)} / ${fmtScoreShort(e.fullScore)} 分';
    }
    if (items.isEmpty) return '点击查看完整批改报告';
    if (items.every((it) => it.usesVerdict)) {
      var ok = 0, half = 0, wrong = 0;
      for (final it in items) {
        final g = it.gradeLabel;
        if (g == '全对') {
          ok++;
        } else if (g == '半对') {
          half++;
        } else {
          wrong++;
        }
      }
      final parts = <String>[
        if (ok > 0) '全对 $ok',
        if (half > 0) '半对 $half',
        if (wrong > 0) '全错 $wrong',
      ];
      return '共 ${items.length} 题 · ${parts.join(' · ')}';
    }
    final full = items.fold<double>(0, (s, it) => s + it.fullScore);
    final got = items.fold<double>(0, (s, it) => s + it.score);
    if (full > 0) {
      return '共 ${items.length} 题 · 总分 ${fmtScoreShort(got)} / ${fmtScoreShort(full)} 分';
    }
    return '共 ${items.length} 题 · 点击查看逐题批改';
  }
}

/// 报告摘要里的小分数/判定胶囊
Widget _scorePill(ReportItem it, Color accent) {
  final verdictMode = it.usesVerdict;
  final label = verdictMode
      ? it.gradeLabel
      : '${fmtScoreShort(it.score)}/${fmtScoreShort(it.fullScore)}分';
  final ratio = it.fullScore <= 0
      ? 0.0
      : (it.score / it.fullScore).clamp(0.0, 1.0).toDouble();
  final color = verdictMode
      ? verdictColorOf(it.gradeLabel, accent)
      : reportScoreColor(ratio, accent);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withOpacity(C.dark ? 0.18 : 0.10),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: color.withOpacity(0.45)),
    ),
    child: Text(label, style: ts(12, w: FontWeight.w700, color: color)),
  );
}

/// 批改报告详情页：全屏展示分数/三档判定、错误标注、错因分析、Tips 与错题本操作
class ReportDetailPage extends StatefulWidget {
  final ReportToolArgs r;
  const ReportDetailPage({Key? key, required this.r}) : super(key: key);

  @override
  State<ReportDetailPage> createState() => _ReportDetailPageState();
}

class _ReportDetailPageState extends State<ReportDetailPage> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final r = widget.r;
    final accent = app.accent.hex;
    final items = r.resolvedItems;
    final isExam = r.isExam;
    return SafeArea(
      child: Column(
        children: [
          MHead(
            left: RoundBtn(
              icon: LucideIcons.chevronLeft,
              tooltip: '返回',
              onTap: () => Navigator.of(context).maybePop(),
            ),
            title: isExam ? '整卷批改报告' : '批改报告',
            right: isExam
                ? Text(
                    '${fmtScoreShort(r.exam!.score)} / ${fmtScoreShort(r.exam!.fullScore)} 分',
                    style: ts(12.5, w: FontWeight.w600, color: C.text2),
                  )
                : (items.length > 1
                      ? Text(
                          '共 ${items.length} 题',
                          style: ts(12.5, color: C.text3),
                        )
                      : const SizedBox(width: 36)),
          ),
          Expanded(
            child: ListView(
              key: const ValueKey('report-detail-page'),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                MaxWidthFrame(
                  maxWidth: kPageMaxWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (r.note.trim().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            r.note.trim(),
                            style: ts(13, color: C.text2, h: 1.6),
                          ),
                        ),
                      if (items.length > 1 || isExam) ...[
                        SizedBox(
                          height: 34,
                          child: ListView.separated(
                            key: const ValueKey('report-tool-tabs'),
                            scrollDirection: Axis.horizontal,
                            itemCount: items.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 6),
                            itemBuilder: (_, i) {
                              final sel = i == _index.clamp(0, items.length - 1);
                              final label = items[i].no.trim().isNotEmpty
                                  ? items[i].no.trim()
                                  : '第 ${i + 1} 题';
                              return GestureDetector(
                                key: ValueKey('report-tool-tab-$i'),
                                behavior: HitTestBehavior.opaque,
                                onTap: () => setState(() => _index = i),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: sel ? accent : C.fill,
                                    borderRadius: BorderRadius.circular(17),
                                    border: Border.all(
                                      color: sel ? accent : C.lineSoft,
                                    ),
                                  ),
                                  child: Text(
                                    label,
                                    style: ts(
                                      12.5,
                                      w: sel ? FontWeight.w700 : FontWeight.w500,
                                      color: sel ? app.accent.ink : C.text2,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Container(
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 13),
                        decoration: BoxDecoration(
                          color: C.card,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: C.lineSoft),
                        ),
                        child: _buildBody(r, items, accent, app),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    ReportToolArgs r,
    List<ReportItem> items,
    Color accent,
    AppState app,
  ) {
    if (r.isExam) {
      final e = r.exam!;
      final idx = _index.clamp(0, items.isEmpty ? 0 : items.length - 1);
      final row = idx < e.rows.length ? e.rows[idx] : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 整卷统计
          Row(
            children: [
              _examStat('${e.count}', '总题数', accent),
              _examStat(fmtScoreShort(e.score), '得分', accent),
              _examStat(fmtScoreShort(e.lost), '失分', accent),
              _examStat(e.weakModule, '最薄弱', accent),
            ],
          ),
          if (row != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 5,
                child: Row(
                  children: [
                    Expanded(
                      flex: (row.got.clamp(0, row.full) * 10 + 1).toInt(),
                      child: Container(
                        color: row.got >= row.full
                            ? accent
                            : (row.got <= 0 ? C.red : C.amber),
                      ),
                    ),
                    Expanded(
                      flex: ((row.full - row.got).clamp(0, row.full) * 10 + 1)
                          .toInt(),
                      child: Container(color: C.fill2),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '${row.no} · ${row.type}',
              style: ts(13.5, w: FontWeight.w700, color: C.text),
            ),
            const SizedBox(height: 4),
            Text(
              '${fmtScoreShort(row.got)} / ${fmtScoreShort(row.full)} 分'
              '${row.reason != '—' ? ' · ${row.reason}' : ''}',
              style: ts(12.5, color: C.text2, h: 1.6),
            ),
          ],
          if (e.causes.isNotEmpty) ...[
            const SizedBox(height: 12),
            _reportSection('错因一览', '按扣分从高到低'),
            for (final c in e.causes)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            c.name,
                            style: ts(13, w: FontWeight.w600, color: C.text),
                          ),
                        ),
                        Text(
                          '−${fmtScoreShort(c.lose)} 分',
                          style: ts(12, w: FontWeight.w600, color: C.redSoft),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (c.desc.isNotEmpty)
                      Text(c.desc, style: ts(12, color: C.text2, h: 1.6)),
                  ],
                ),
              ),
          ],
          if (e.advices.isNotEmpty) ...[
            const SizedBox(height: 4),
            _reportSection('下一步建议', null),
            for (final a in e.advices)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: accent.withOpacity(0.75),
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(a, style: ts(13, color: C.soft, h: 1.65)),
                    ),
                  ],
                ),
              ),
          ],
          _saveRow(app, items, accent),
        ],
      );
    }
    final idx = _index.clamp(0, items.length - 1);
    final item = items[idx];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (items.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.no.isEmpty ? '第 ${idx + 1} 题' : item.no,
                  style: ts(13, w: FontWeight.w700, color: accent),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.stem.trim().isEmpty
                        ? '（未提供题目内容）'
                        : (item.stem.length > 80
                              ? '${item.stem.substring(0, 80)}…'
                              : item.stem),
                    style: ts(12.5, color: C.text2, h: 1.55),
                  ),
                ),
              ],
            ),
          )
        else if (item.stem.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      item.no.trim().isEmpty ? '题目' : item.no.trim(),
                      style: ts(12, w: FontWeight.w700, color: accent),
                    ),
                    const SizedBox(width: 6),
                    Text('题干', style: ts(11, color: C.text4)),
                  ],
                ),
                const SizedBox(height: 4),
                MdText(
                  item.stem,
                  size: 13,
                  color: C.body,
                  height: 1.65,
                  dense: true,
                ),
              ],
            ),
          ),
        _ItemReportBody(
          item,
          accent,
          compact: items.length > 1,
        ),
      ],
    );
  }

  Widget _saveRow(AppState app, List<ReportItem> items, Color accent) {
    final allSaved = items.isNotEmpty && items.every(app.inMistakes);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              allSaved ? '错题本已收录本题' : '把错题存入错题本，方便回顾、重做与举一反三',
              style: ts(11.5, color: C.text3, h: 1.5),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            key: const ValueKey('report-save-mistake-exam'),
            behavior: HitTestBehavior.opaque,
            onTap: allSaved ? null : () => app.saveMistakesBatch(items),
            child: Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: allSaved ? C.fill : accent.withOpacity(C.dark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: allSaved ? C.lineSoft : accent.withOpacity(0.45),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    allSaved ? LucideIcons.bookmarkCheck : LucideIcons.bookmarkPlus,
                    size: 14,
                    color: allSaved ? C.text3 : accent,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    allSaved ? '已存入错题本' : '全部存入错题本',
                    style: ts(12.5, w: FontWeight.w600, color: allSaved ? C.text3 : accent),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _examStat(String value, String label, Color accent) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ts(15, w: FontWeight.w700, color: C.text),
          ),
          const SizedBox(height: 3),
          Text(label, style: ts(10.5, color: C.text4)),
        ],
      ),
    );
  }
}

/// AskForUpload 上传卡：请求用户额外上传文字 / 图片 / 文档
class UploadRequestCard extends StatefulWidget {
  final ChatMsg m;
  const UploadRequestCard(this.m, {Key? key}) : super(key: key);

  @override
  State<UploadRequestCard> createState() => _UploadRequestCardState();
}

class _UploadRequestCardState extends State<UploadRequestCard> {
  final _ctrl = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 首次挂载（如切换会话回来）时同步已填写的文字草稿
    final app = AppScope.read(context);
    if (identical(app.askUploadTarget, widget.m) && _ctrl.text != app.askUploadText.text) {
      _ctrl.text = app.askUploadText.text;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent.hex;
    final m = widget.m;
    final req = m.uploadRequest!;
    final submitted = m.uploadAnswer.trim().isNotEmpty;
    final isTarget = identical(app.askUploadTarget, m);
    final latest = app.ask.messages.isNotEmpty && identical(app.ask.messages.last, m);
    final canInteract = !submitted && latest && isTarget && !app.ask.asking;
    final maxH = MediaQuery.of(context).size.height * 0.42;
    return Container(
      key: const ValueKey('upload-request-card'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.upload, size: 15, color: accent),
              const SizedBox(width: 6),
              Text('需要你补充上传', style: ts(11.5, w: FontWeight.w600, color: accent)),
              const Spacer(),
              for (final k in const ['text', 'image', 'doc'])
                if (req.accept.contains(k)) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: C.fill,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      k == 'text' ? '文字' : (k == 'image' ? '图片' : '文档'),
                      style: ts(10.5, color: C.text3),
                    ),
                  ),
                ],
            ],
          ),
          const SizedBox(height: 8),
          Text(req.title, style: ts(14, color: C.text, w: FontWeight.w500, h: 1.55)),
          if (req.hint.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(req.hint.trim(), style: ts(12, color: C.text3, h: 1.55)),
          ],
          if (submitted)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(LucideIcons.check, size: 13, color: C.text3),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '已上传：${m.uploadAnswer.trim()}',
                      style: ts(11.5, color: C.text3, h: 1.5),
                    ),
                  ),
                ],
              ),
            )
          else if (canInteract)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (req.needsText) ...[
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxH),
                    child: TextField(
                      key: const ValueKey('upload-card-input'),
                      controller: _ctrl,
                      maxLines: 6,
                      minLines: 2,
                      scrollController: ScrollController(keepScrollOffset: true),
                      style: ts(13.5, color: C.text, h: 1.55),
                      onChanged: (v) {
                        app.askUploadText.text = v;
                        app.touch();
                        setState(() {});
                      },
                      decoration: InputDecoration(
                        hintText: req.hint.trim().isNotEmpty
                            ? req.hint.trim()
                            : '在这里输入 / 粘贴内容',
                        hintStyle: ts(12.5, color: C.text3),
                        isDense: true,
                        filled: true,
                        fillColor: C.fill,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 9,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: C.lineSoft),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: C.lineSoft),
                        ),
                      ),
                    ),
                  ),
                ],
                if (req.needsImage || req.needsDoc) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (req.needsImage) ...[
                        _pill(
                          key: const ValueKey('upload-card-gallery'),
                          icon: LucideIcons.image,
                          label: '上传图片',
                          onTap: () => app.pickUploadCardImage(source: 'gallery'),
                        ),
                        _pill(
                          key: const ValueKey('upload-card-camera'),
                          icon: LucideIcons.camera,
                          label: '拍照',
                          onTap: () => app.pickUploadCardImage(source: 'camera'),
                        ),
                      ],
                      if (req.needsDoc)
                        _pill(
                          key: const ValueKey('upload-card-doc'),
                          icon: LucideIcons.paperclip,
                          label: '上传文档',
                          onTap: app.pickUploadCardDoc,
                        ),
                    ],
                  ),
                  if (app.askUploadImages.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var i = 0; i < app.askUploadImages.length; i++)
                            SizedBox(
                              width: 56,
                              height: 56,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  GestureDetector(
                                    onTap: () => showImageViewer(
                                      context,
                                      app.askUploadImages[i],
                                      tag: '待上传图片',
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: DataImage(
                                        app.askUploadImages[i],
                                        width: 56,
                                        height: 56,
                                        fit: BoxFit.cover,
                                        cacheWidth: 168,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: -6,
                                    right: -6,
                                    child: GestureDetector(
                                      onTap: () => app.removeUploadCardImage(i),
                                      child: Container(
                                        width: 18,
                                        height: 18,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: C.red,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          LucideIcons.x,
                                          size: 11,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (app.askUploadDocIds.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0; i < app.askUploadDocIds.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Row(
                                children: [
                                  Icon(LucideIcons.fileCheck2, size: 14, color: C.text2),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      i < app.askUploadDocNames.length
                                          ? app.askUploadDocNames[i]
                                          : '文档 ${i + 1}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: ts(12, color: C.text),
                                    ),
                                  ),
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => app.removeUploadCardDoc(i),
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: Icon(LucideIcons.x, size: 13, color: C.text3),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const ValueKey('upload-card-submit'),
                    onPressed: _canSubmit(app, req)
                        ? () {
                            app.askUploadText.text = _ctrl.text;
                            app.submitUploadCard();
                          }
                        : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: app.accent.ink,
                      minimumSize: const Size(0, 42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    child: const Text('上传并发送'),
                  ),
                ),
              ],
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                latest ? '正在整理…' : '该请求已过期，可在下方继续对话',
                style: ts(11.5, color: C.text3),
              ),
            ),
        ],
      ),
    );
  }

  bool _canSubmit(AppState app, UploadRequest req) {
    final text = _ctrl.text.trim();
    return (req.needsText && text.isNotEmpty) ||
        (req.needsImage && app.askUploadImages.isNotEmpty) ||
        (req.needsDoc && app.askUploadDocIds.isNotEmpty);
  }

  Widget _pill({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: C.fill,
          borderRadius: BorderRadius.circular(17),
          border: Border.all(color: C.lineSoft),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: C.strong),
            const SizedBox(width: 5),
            Text(label, style: ts(12.5, w: FontWeight.w500, color: C.strong)),
          ],
        ),
      ),
    );
  }
}

/// 消息调试：逐条展示一次回复里的工具调用（Show/Modify/AskForUpload/ShowReport/Memory）
class ToolEventsCard extends StatelessWidget {
  final ChatMsg m;
  const ToolEventsCard(this.m, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (m.toolEvents.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('tool-events-card'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: C.fill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'LLM 工具调用（${m.toolEvents.length}）',
            style: ts(12.5, w: FontWeight.w700, color: C.strong),
          ),
          const SizedBox(height: 6),
          for (final e in m.toolEvents)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.name,
                    style: ts(12, w: FontWeight.w700, color: AppScope.read(context).accent.soft),
                  ),
                  if (e.arguments.trim().isNotEmpty)
                    SelectableText(
                      e.arguments,
                      style: ts(11, color: C.body, h: 1.5).copyWith(fontFamily: 'monospace'),
                    ),
                  if (e.result.trim().isNotEmpty)
                    SelectableText(
                      '→ ${e.result}',
                      style: ts(11, color: C.text3, h: 1.5),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
