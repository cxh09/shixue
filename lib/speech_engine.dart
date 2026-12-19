/// 语音识别引擎的统一接口。
///
/// 每个平台提供一份实现：
/// - Android / iOS：`speech_impl_io.dart`（录音后调用腾讯云一句话识别）
/// - Web：`speech_impl_web.dart`（暂不支持浏览器，点击时给出提示）
/// - 其它：`speech_impl_stub.dart`
///
/// 事件模型沿用旧约定，`onEvent(type, text)`：
/// - `partial`：识别中的中间结果（一句话识别只在结束时出结果，可不发）
/// - `result`：最终识别结果
/// - `error`：错误文案（可直接展示给用户）
/// - `end`：本次收音结束（无论成功、失败还是取消，每次收音只发一次）
abstract class SpeechEngine {
  void Function(String type, String text)? onEvent;

  bool get available;
  bool get listening;

  /// 预热：提前加载模型等资源（在线识别为空实现）
  Future<void> preload();

  /// 开始一次收音
  Future<void> start();

  /// 结束收音并等待最终识别结果
  Future<void> stop();

  /// 立即取消本次识别，不产生最终结果
  Future<void> cancel();
}
