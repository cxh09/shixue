import 'models.dart';

/// DeepSeek 官方定价（元 / 百万 tokens）
/// 参考：https://api-docs.deepseek.com/zh-cn/quick_start/pricing/
///
/// 空闲时段为高峰时段半价；北京时间周一至周五（不含中国法定节假日）
/// 9:00-12:00、14:00-18:00 为高峰，其余时段（含周末）为空闲。
class DeepSeekPrice {
  final double cacheHit;
  final double cacheMiss;
  final double output;

  const DeepSeekPrice({
    required this.cacheHit,
    required this.cacheMiss,
    required this.output,
  });
}

class DeepSeekPricing {
  /// 空闲时段价格
  static const Map<String, DeepSeekPrice> offPeak = {
    'deepseek-flash': DeepSeekPrice(cacheHit: 0.02, cacheMiss: 1.0, output: 4.0),
    'deepseek-v4-pro': DeepSeekPrice(cacheHit: 0.15, cacheMiss: 4.5, output: 13.5),
  };

  /// 高峰时段价格
  static const Map<String, DeepSeekPrice> peak = {
    'deepseek-flash': DeepSeekPrice(cacheHit: 0.04, cacheMiss: 2.0, output: 8.0),
    'deepseek-v4-pro': DeepSeekPrice(cacheHit: 0.30, cacheMiss: 9.0, output: 27.0),
  };

  /// 将用户填写的模型名归一到官方定价表 key；不在表内返回空串
  static String canonicalModel(String model) {
    final m = model.trim().toLowerCase();
    if (m.isEmpty) return '';
    if (m.contains('v4-pro') || m == 'deepseek-pro') return 'deepseek-v4-pro';
    if (m.contains('flash')) return 'deepseek-flash';
    return '';
  }

  static DeepSeekPrice? priceFor(String model, {required bool isPeak}) {
    final key = canonicalModel(model);
    if (key.isEmpty) return null;
    return (isPeak ? peak : offPeak)[key];
  }

  /// 2026 年中国法定节假日放假日期（国务院办公厅通知），用于判断空闲时段
  static const Set<String> _holidays2026 = {
    '2026-01-01', '2026-01-02', '2026-01-03',
    '2026-02-15', '2026-02-16', '2026-02-17', '2026-02-18',
    '2026-02-19', '2026-02-20', '2026-02-21', '2026-02-22', '2026-02-23',
    '2026-04-04', '2026-04-05', '2026-04-06',
    '2026-05-01', '2026-05-02', '2026-05-03', '2026-05-04', '2026-05-05',
    '2026-06-19', '2026-06-20', '2026-06-21',
    '2026-09-25', '2026-09-26', '2026-09-27',
    '2026-10-01', '2026-10-02', '2026-10-03', '2026-10-04',
    '2026-10-05', '2026-10-06', '2026-10-07',
  };

  /// 判断给定时刻（任意时区）按北京时间是否处于高峰时段
  static bool isPeak(DateTime time) {
    final bj = time.toUtc().add(const Duration(hours: 8));
    if (bj.weekday > 5) return false;
    final y = bj.year;
    if (y == 2026) {
      final key = '2026-'
          '${bj.month.toString().padLeft(2, '0')}-'
          '${bj.day.toString().padLeft(2, '0')}';
      if (_holidays2026.contains(key)) return false;
    }
    final minutes = bj.hour * 60 + bj.minute;
    return (minutes >= 9 * 60 && minutes < 12 * 60) ||
        (minutes >= 14 * 60 && minutes < 18 * 60);
  }
}

/// 一次请求的费用估算结果
class PriceEstimate {
  /// 预估费用（元）
  final double yuan;

  /// 'custom' | 'deepseek-peak' | 'deepseek-offpeak' | 'none'
  final String source;

  /// 归一化后的模型名（仅 DeepSeek 官方表命中时非空）
  final String model;

  const PriceEstimate({
    required this.yuan,
    required this.source,
    this.model = '',
  });

  bool get available => source != 'none';
  bool get isCustom => source == 'custom';
  bool get isPeak => source == 'deepseek-peak';

  /// 简短说明，用于提示与单价设置页
  String get label {
    switch (source) {
      case 'custom':
        return '按自定义单价';
      case 'deepseek-peak':
        return 'DeepSeek 高峰价';
      case 'deepseek-offpeak':
        return 'DeepSeek 空闲价';
      default:
        return '未设单价';
    }
  }
}

/// 单次请求的费用明细（用于弹层展示 token 数据与缓存率）
class PriceBreakdown {
  final PriceEstimate estimate;

  /// 输入 token 总数（= 缓存命中 + 缓存未命中）
  final int prompt;

  /// 输入中命中缓存的部分
  final int cacheHit;

  /// 输入中未命中缓存的部分
  final int cacheMiss;

  /// 输出 token 总数（含思考，官方 completion_tokens 已包含 thinking）
  final int output;

  /// 其中思考 token（reasoning_tokens）
  final int reasoning;

  /// 实际用于计费的单价（元 / 百万 token）
  final double hitPpm;
  final double missPpm;
  final double outPpm;

  /// 分项费用（元）
  final double hitCost;
  final double missCost;
  final double outCost;

  const PriceBreakdown({
    required this.estimate,
    required this.prompt,
    required this.cacheHit,
    required this.cacheMiss,
    required this.output,
    required this.reasoning,
    required this.hitPpm,
    required this.missPpm,
    required this.outPpm,
    required this.hitCost,
    required this.missCost,
    required this.outCost,
  });

  /// 输入缓存命中率（0~1）
  double get cacheRate => prompt <= 0 ? 0 : cacheHit / prompt;

  double get total => estimate.yuan;
}

/// 按自定义单价（优先）或 DeepSeek 官方价估算一次请求，并返回完整明细
PriceBreakdown estimateRequestBreakdown(
  Settings s, {
  required String model,
  required int prompt,
  required int completion,
  required int reasoning,
  int cacheHit = 0,
  DateTime? now,
}) {
  final p = prompt < 0 ? 0 : prompt;
  final reason = reasoning < 0 ? 0 : reasoning;
  final comp = completion < 0 ? 0 : completion;
  // DeepSeek / OpenAI 的 completion_tokens 已包含 reasoning_tokens，
  // 仅在只返回了 reasoning 时以它兜底；避免思考 token 被重复计费
  final out = comp >= reason ? comp : reason;
  final hit = cacheHit < 0 ? 0 : (cacheHit > p ? p : cacheHit);
  final miss = p - hit;

  double hitPpm;
  double missPpm;
  double outPpm;
  PriceEstimate estimate;

  // 用户填写了任意自定义单价时，完全按自定义单价计算
  if (s.priceIn > 0 || s.priceOut > 0 || s.priceCache > 0) {
    final inPpm = s.priceIn > 0 ? s.priceIn : s.priceOut;
    missPpm = inPpm;
    hitPpm = s.priceCache > 0 ? s.priceCache : inPpm;
    outPpm = s.priceOut;
    estimate = const PriceEstimate(yuan: 0, source: 'custom');
  } else {
    final peak = DeepSeekPricing.isPeak(now ?? DateTime.now());
    final ds = DeepSeekPricing.priceFor(model, isPeak: peak);
    if (ds == null) {
      return PriceBreakdown(
        estimate: const PriceEstimate(yuan: 0, source: 'none'),
        prompt: p,
        cacheHit: hit,
        cacheMiss: miss,
        output: out,
        reasoning: reason,
        hitPpm: 0,
        missPpm: 0,
        outPpm: 0,
        hitCost: 0,
        missCost: 0,
        outCost: 0,
      );
    }
    hitPpm = ds.cacheHit;
    missPpm = ds.cacheMiss;
    outPpm = ds.output;
    estimate = PriceEstimate(
      yuan: 0,
      source: peak ? 'deepseek-peak' : 'deepseek-offpeak',
      model: DeepSeekPricing.canonicalModel(model),
    );
  }

  final hitCost = hit * hitPpm / 1e6;
  final missCost = miss * missPpm / 1e6;
  final outCost = out * outPpm / 1e6;
  return PriceBreakdown(
    estimate: PriceEstimate(
      yuan: hitCost + missCost + outCost,
      source: estimate.source,
      model: estimate.model,
    ),
    prompt: p,
    cacheHit: hit,
    cacheMiss: miss,
    output: out,
    reasoning: reason,
    hitPpm: hitPpm,
    missPpm: missPpm,
    outPpm: outPpm,
    hitCost: hitCost,
    missCost: missCost,
    outCost: outCost,
  );
}

/// 按自定义单价（优先）或 DeepSeek 官方价估算一次请求费用
PriceEstimate estimateRequestPrice(
  Settings s, {
  required String model,
  required int prompt,
  required int completion,
  required int reasoning,
  int cacheHit = 0,
  DateTime? now,
}) => estimateRequestBreakdown(
  s,
  model: model,
  prompt: prompt,
  completion: completion,
  reasoning: reasoning,
  cacheHit: cacheHit,
  now: now,
).estimate;

/// 格式化预估费用：小额保留 4 位，避免显示为 ¥0.0000
String formatPrice(double yuan) {
  if (yuan <= 0) return '¥0';
  if (yuan < 0.0001) return '¥<0.0001';
  if (yuan < 0.01) return '¥${yuan.toStringAsFixed(4)}';
  return '¥${yuan.toStringAsFixed(yuan < 1 ? 4 : 2)}';
}
