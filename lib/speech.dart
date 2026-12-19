import 'speech_engine.dart';
import 'speech_impl_stub.dart'
    if (dart.library.io) 'speech_impl_io.dart'
    if (dart.library.html) 'speech_impl_web.dart' as impl;

/// 语音转文字的统一封装（对外接口与旧版保持一致）。
///
/// - App 端（Android/iOS）：走 [SpeechIoEngine]，录音结束后上传腾讯云
///   「一句话识别」（SentenceRecognition）在线识别，需要网络。
/// - Web 端：[SpeechWebEngine] 仅给出提示。
///
/// 对外沿用 ('partial' | 'result' | 'error' | 'end', text) 事件模型，
/// 供 AppState 的语音输入状态机消费。
class Speech {
  static SpeechEngine? _engine;
  static void Function(String type, String text)? _handler;

  /// 引擎懒创建：只有真正用到语音时才实例化平台实现（单测可直接注入替身）
  static SpeechEngine get _impl {
    final e = _engine ??= impl.createSpeechEngine();
    e.onEvent = _handler;
    return e;
  }

  static void Function(String type, String text)? get onEvent => _handler;

  static set onEvent(void Function(String type, String text)? h) {
    _handler = h;
    _engine?.onEvent = h;
  }

  /// 测试用：注入替身引擎，并把当前事件回调接过去
  static set debugEngine(SpeechEngine engine) {
    _engine = engine;
    engine.onEvent = _handler;
  }

  static bool get available => _impl.available;

  static bool get listening => _impl.listening;

  /// 预热（在线识别无需预加载，保留接口以兼容调用方）
  static Future<void> preload() => _impl.preload();

  /// 开始一次收音
  static Future<void> start() => _impl.start();

  /// 结束收音并等待最终识别结果（用户再次点按麦克风时调用）
  static Future<void> stop() => _impl.stop();

  /// 立即取消本次识别，不产生最终结果（返回键 / 切页 / 清理状态时调用）
  static Future<void> cancel() => _impl.cancel();
}
