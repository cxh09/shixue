import 'speech_engine.dart';

/// Web 端：暂不支持语音录音识别，
/// 点击麦克风时给出明确提示，避免静默失败。
class SpeechWebEngine implements SpeechEngine {
  @override
  void Function(String type, String text)? onEvent;

  @override
  bool get available => false;

  @override
  bool get listening => false;

  @override
  Future<void> preload() async {}

  @override
  Future<void> start() async {
    onEvent?.call('error', '语音识别仅支持 App 端，请在手机上使用');
    onEvent?.call('end', '');
  }

  @override
  Future<void> stop() async {
    onEvent?.call('end', '');
  }

  @override
  Future<void> cancel() async {
    onEvent?.call('end', '');
  }
}

SpeechEngine createSpeechEngine() => SpeechWebEngine();
