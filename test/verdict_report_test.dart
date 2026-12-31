import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/chat.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

Future<void> _pumpReport(WidgetTester tester, AppState app, ChatMsg m) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AppScope(
        app: app,
        child: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(width: 360, child: AiTextBlock(m)),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  test('无评分细则时按三档判定解析：全对 / 半对 / 全错', () {
    final ok = ReportItem.fromJson(
      jsonDecode(
        jsonEncode({
          'no': '2',
          'verdict': '全对',
          'isEstimate': true,
          'comment': '思路清晰',
          'errors': [],
          'tips': [],
        }),
      ) as Map<String, dynamic>,
    );
    expect(ok.usesVerdict, isTrue);
    expect(ok.gradeLabel, '全对');
    expect(ok.allCorrect, isTrue);
    expect(ok.fullScore, 1);
    expect(ok.score, 1);

    final half = ReportItem.fromJson({'no': '3', 'verdict': '半对'});
    expect(half.gradeLabel, '半对');
    expect(half.allCorrect, isFalse);
    expect(half.score, 0.5);

    final wrong = ReportItem.fromJson({'no': '4', 'verdict': '全错'});
    expect(wrong.gradeLabel, '全错');
    expect(wrong.score, 0);

    // 有评分细则时仍按分数展示
    final scored = ReportItem.fromJson({
      'no': '5',
      'score': 8,
      'fullScore': 12,
      'isEstimate': false,
    });
    expect(scored.usesVerdict, isFalse);
    expect(scored.gradeLabel, '半对');

    expect(normalizeVerdict('部分正确'), '半对');
    expect(normalizeVerdict('完全错误'), '全错');
    expect(normalizeVerdict('全部正确'), '全对');
  });

  testWidgets('报告卡：全对时不展示错误标注 / 错因分析 / Tips / 错题本按钮', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final m = ChatMsg(
      role: 'ai',
      reportTool: ReportToolArgs(
        items: [
          ReportItem.fromJson({
            'no': '20',
            'stem': '求 |AB| 的最小值',
            'verdict': '全对',
            'isEstimate': true,
            'comment': '过程完整，结果正确',
            'knowledge': ['椭圆', '直线与圆锥曲线'],
            'errors': [],
            'tips': [],
          }),
        ],
      ),
    );
    await _pumpReport(tester, app, m);
    // 聊天里只展示摘要卡片
    expect(find.text('批改报告'), findsOneWidget);
    expect(find.text('全对'), findsOneWidget);
    expect(find.text('查看完整报告'), findsOneWidget);
    expect(find.text('错误标注'), findsNothing);
    // 点击卡片进入详情新页面
    await tester.tap(find.byKey(const ValueKey('report-tool-card')));
    await tester.pumpAndSettle();
    final page = find.byKey(const ValueKey('report-detail-page'));
    expect(page, findsOneWidget);
    expect(
      find.descendant(of: page, matching: find.text('全对')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: page, matching: find.text('无评分细则 · 三档判定')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: page, matching: find.text('本题已全部答对，无需存入错题本')),
      findsOneWidget,
    );
    expect(find.textContaining('得分率'), findsNothing);
    expect(find.text('错误标注'), findsNothing);
    expect(find.text('错因分析'), findsNothing);
    expect(find.text('Tips · 提分建议'), findsNothing);
    expect(find.text('存入错题本'), findsNothing);
    expect(find.text('本题已全部答对，无需存入错题本'), findsOneWidget);
  });

  testWidgets('报告卡：半对时展示三档判定与错因', (tester) async {
    final app = AppState();
    addTearDown(app.dispose);
    final m = ChatMsg(
      role: 'ai',
      reportTool: ReportToolArgs(
        items: [
          ReportItem.fromJson({
            'no': '2',
            'verdict': '半对',
            'isEstimate': true,
            'comment': '思路正确，最后一步算错',
            'annotations': [
              {'quote': 'a=2', 'note': '应为 a=1'},
            ],
            'errors': [
              {'title': '计算失误', 'detail': '开方时漏掉负根'},
            ],
            'tips': ['开方后先写 ± 再取舍'],
          }),
        ],
      ),
    );
    await _pumpReport(tester, app, m);
    expect(find.text('半对'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('report-tool-card')));
    await tester.pumpAndSettle();
    final page = find.byKey(const ValueKey('report-detail-page'));
    expect(page, findsOneWidget);
    expect(
      find.descendant(of: page, matching: find.text('半对')),
      findsOneWidget,
    );
    expect(find.text('无评分细则 · 三档判定'), findsOneWidget);
    expect(find.text('错误标注'), findsOneWidget);
    expect(find.text('错因分析'), findsOneWidget);
    expect(find.text('Tips · 提分建议'), findsOneWidget);
    expect(find.text('存入错题本'), findsOneWidget);
  });

  test('SingleReport 无评分细则且只有 verdict 时归一为三档', () {
    final r = SingleReport(
      isEstimate: true,
      verdict: '全错',
      score: 0,
      fullScore: 1,
    );
    expect(r.usesVerdict, isTrue);
    expect(r.gradeLabel, '全错');
    expect(r.allCorrect, isFalse);
    final back = SingleReport.fromJson(
      jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>,
    );
    expect(back.verdict, '全错');
    expect(back.usesVerdict, isTrue);
  });
}
