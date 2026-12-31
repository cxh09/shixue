import 'package:flutter/foundation.dart';

/// 记录被忽略的异常，避免 `catch (_) {}` 把失败完全吞掉。
/// 仅在 debug 构建输出，release 不产生额外日志开销。
void logIgnored(Object error, [StackTrace? stack, String where = '']) {
  if (!kDebugMode) return;
  debugPrint('[ignored]${where.isEmpty ? '' : ' $where'}: $error');
  if (stack != null) debugPrint(stack.toString().split('\n').take(4).join('\n'));
}
