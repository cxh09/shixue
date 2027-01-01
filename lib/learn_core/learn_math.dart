// 学习分析核心 · 数学工具（纯 Dart，无 Flutter 依赖）
import 'dart:math' as math;

double sigmoid(double z) => 1.0 / (1.0 + math.exp(-z));
double logit(double p) => math.log(p / (1.0 - p));
double clampD(double x, double lo, double hi) => x < lo ? lo : (x > hi ? hi : x);

/// 可复现的伪随机数（与 JS 版 mulberry32 等价）。
double Function() mulberry32(int seed) {
  var a = seed;
  return () {
    a = (a + 0x6d2b79f5) & 0xffffffff;
    var t = (a ^ (a >>> 15)) & 0xffffffff;
    t = (t + ((t << 7) & 0xffffffff)) & 0xffffffff;
    t = (t ^ (t >>> 9)) & 0xffffffff;
    return ((t ^ (t >>> 8)) & 0xffffffff) / 4294967296.0;
  };
}

String strOf(dynamic v, [String fallback = '']) => v == null ? fallback : '$v';
double numOf(dynamic v, [double fallback = 0]) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}

int intOf(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}
