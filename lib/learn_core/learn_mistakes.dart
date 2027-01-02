// 学习分析核心 · 错题间隔复习（SM-2 简化版，纯 Dart）
const int kDayMs = 86400000;
const int kStableStreak = 3;

class ReviewSchedule {
  final int interval; // 天
  final double ease;
  final int dueAtMs;
  final int correctStreak;
  const ReviewSchedule({required this.interval, required this.ease, required this.dueAtMs, required this.correctStreak});
}

ReviewSchedule initialSchedule(int nowMs) =>
    ReviewSchedule(interval: 0, ease: 2.5, dueAtMs: nowMs, correctStreak: 0);

/// 复习一次：对 → 间隔×ease（至少 1 天）；错 → 归零、10 分钟后再来。
ReviewSchedule reviewSchedule(ReviewSchedule s, bool correct, int nowMs) {
  if (correct) {
    final base = s.interval < 1 ? 1 : s.interval;
    final nextInterval = (base * s.ease).round() < 1 ? 1 : (base * s.ease).round();
    final nextEase = (s.ease + 0.1) > 3.0 ? 3.0 : (s.ease + 0.1);
    return ReviewSchedule(
      interval: nextInterval,
      ease: nextEase,
      dueAtMs: nowMs + nextInterval * kDayMs,
      correctStreak: s.correctStreak + 1,
    );
  }
  final nextEase = (s.ease - 0.2) < 1.3 ? 1.3 : (s.ease - 0.2);
  return ReviewSchedule(interval: 0, ease: nextEase, dueAtMs: nowMs + 10 * 60000, correctStreak: 0);
}

bool isDue(int dueAtMs, int nowMs) => dueAtMs <= nowMs;
bool isSteady(int correctStreak) => correctStreak >= kStableStreak;
