import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/llm.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/pricing.dart';
import 'package:shixue_ai/state.dart';

/// 把北京时间转成 UTC（用于构造高峰/空闲时段）
DateTime _bj(int year, int month, int day, int hour) =>
    DateTime.utc(year, month, day, hour - 8);

void main() {
  group('DeepSeek 官方定价与时段', () {
    test('高峰/空闲时段按北京时间与 2026 法定节假日判断', () {
      // 2026-12-31 周四：高峰 9-12、14-18；其余空闲
      expect(DeepSeekPricing.isPeak(_bj(2026, 12, 31, 10)), isTrue);
      expect(DeepSeekPricing.isPeak(_bj(2026, 12, 31, 13)), isFalse);
      expect(DeepSeekPricing.isPeak(_bj(2026, 12, 31, 15)), isTrue);
      expect(DeepSeekPricing.isPeak(_bj(2026, 12, 31, 20)), isFalse);
      // 周末全天空闲
      expect(DeepSeekPricing.isPeak(_bj(2026, 12, 26, 10)), isFalse);
      // 国庆法定节假日（周四）空闲
      expect(DeepSeekPricing.isPeak(_bj(2026, 10, 1, 10)), isFalse);
    });

    test('模型名归一与价格表与官方文档一致', () {
      expect(DeepSeekPricing.canonicalModel('deepseek-flash'), 'deepseek-flash');
      expect(DeepSeekPricing.canonicalModel('deepseek-v4-flash-vision-exp'),
          'deepseek-flash');
      expect(DeepSeekPricing.canonicalModel('deepseek-v4-pro'), 'deepseek-v4-pro');
      expect(DeepSeekPricing.canonicalModel('gpt-4o-mini'), '');

      final off = DeepSeekPricing.priceFor('deepseek-flash', isPeak: false)!;
      expect(off.cacheHit, 0.02);
      expect(off.cacheMiss, 1.0);
      expect(off.output, 4.0);
      final peak = DeepSeekPricing.priceFor('deepseek-v4-pro', isPeak: true)!;
      expect(peak.cacheHit, 0.30);
      expect(peak.cacheMiss, 9.0);
      expect(peak.output, 27.0);
    });

    test('按模型、时段与缓存命中估算费用', () {
      final s = Settings(llmModel: 'deepseek-flash');
      final off = _bj(2026, 12, 31, 20);
      final peak = _bj(2026, 12, 31, 10);

      // 空闲：输入 1M 未命中 1 元 + 输出 1M 4 元
      expect(
        estimateRequestPrice(
          s,
          model: 'deepseek-flash',
          prompt: 1000000,
          completion: 1000000,
          reasoning: 0,
          now: off,
        ).yuan,
        closeTo(5.0, 1e-9),
      );
      // 高峰翻倍
      expect(
        estimateRequestPrice(
          s,
          model: 'deepseek-flash',
          prompt: 1000000,
          completion: 1000000,
          reasoning: 0,
          now: peak,
        ).yuan,
        closeTo(10.0, 1e-9),
      );
      // 缓存命中 500k：0.5*0.02 + 0.5*1 + 1M*4 = 4.51
      expect(
        estimateRequestPrice(
          s,
          model: 'deepseek-flash',
          prompt: 1000000,
          completion: 1000000,
          reasoning: 0,
          cacheHit: 500000,
          now: off,
        ).yuan,
        closeTo(4.51, 1e-9),
      );
      // 输出已包含思考 token（completion_tokens 含 reasoning_tokens），不重复计费
      expect(
        estimateRequestPrice(
          s,
          model: 'deepseek-v4-pro',
          prompt: 1000000,
          completion: 500000,
          reasoning: 500000,
          now: off,
        ).yuan,
        closeTo(4.5 + 0.5 * 13.5, 1e-9),
      );
      // 非 DeepSeek 模型未填单价时不可估算
      expect(
        estimateRequestPrice(
          s,
          model: 'gpt-4o-mini',
          prompt: 1000,
          completion: 1000,
          reasoning: 0,
        ).available,
        isFalse,
      );
    });

    test('自定义单价优先于内置 DeepSeek 价格', () {
      final s = Settings(
        llmModel: 'deepseek-flash',
        priceIn: 2,
        priceOut: 8,
        priceCache: 0.5,
      );
      final e = estimateRequestPrice(
        s,
        model: 'deepseek-flash',
        prompt: 1000000,
        completion: 1000000,
        reasoning: 0,
        cacheHit: 500000,
        now: _bj(2026, 12, 31, 20),
      );
      expect(e.source, 'custom');
      expect(e.yuan, closeTo(9.25, 1e-9));
    });
  });

  test('usage 提取缓存命中 token', () {
    final u = Llm.extractUsage({
      'usage': {
        'prompt_tokens': 1200,
        'completion_tokens': 800,
        'prompt_cache_hit_tokens': 900,
        'completion_tokens_details': {'reasoning_tokens': 300},
      }
    });
    expect(u, [1200, 800, 300, 900]);
    final u2 = Llm.extractUsage({
      'usage': {
        'prompt_tokens': 100,
        'completion_tokens': 50,
        'prompt_tokens_details': {'cached_tokens': 40},
      }
    });
    expect(u2, [100, 50, 0, 40]);
  });

  testWidgets('AI 回复操作栏右侧显示预估价格，点击查看 token 明细与缓存率',
      (WidgetTester tester) async {
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 250));

    app.ask.messages.add(ChatMsg(role: 'user', text: '这道二次函数怎么做？'));
    app.ask.messages.add(ChatMsg(
      role: 'ai',
      text: '先画草图',
      tokPrompt: 2000,
      tokCompletion: 1000,
      tokCacheHit: 500,
      tokReasoning: 300,
    ));
    app.touch();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const ValueKey('msg-cost-chip')), findsOneWidget);
    expect(find.textContaining('预估 ¥'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('msg-cost-chip')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.sheet, 'msgCost');
    expect(find.text('本次消耗'), findsWidgets);
    expect(find.byKey(const ValueKey('msg-cost-sheet')), findsOneWidget);
    // 缓存率 = 500 / 2000
    expect(find.byKey(const ValueKey('msg-cost-rate')), findsOneWidget);
    expect(find.text('25.0%'), findsOneWidget);
    // 输入拆分与输出（含思考）
    expect(find.text('其中缓存命中'), findsOneWidget);
    expect(find.text('其中缓存未命中'), findsOneWidget);
    expect(find.text('其中思考 300'), findsOneWidget);
    // 费用分项
    expect(find.text('费用明细'), findsOneWidget);
    expect(find.text('缓存命中输入'), findsOneWidget);

    // 可继续进入单价设置页
    await tester.ensureVisible(find.text('Token 单价设置'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Token 单价设置'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(app.sheet, 'tokenPrice');
    expect(find.textContaining('DeepSeek 官方价'), findsWidgets);
  });
}
