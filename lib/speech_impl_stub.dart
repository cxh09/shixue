import 'speech_engine.dart';

/// 兜底实现：不支持的平台当作不可用处理
class SpeechStubEngine implements SpeechEngine {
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
    onEvent?.call('error', '当前平台不支持语音识别');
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

SpeechEngine createSpeechEngine() => SpeechStubEngine();
