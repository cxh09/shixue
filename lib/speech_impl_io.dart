import 'dart:async';
import 'safe_log.dart';
import 'dart:typed_data';

import 'package:record/record.dart';

import 'speech_engine.dart';
import 'tencent_asr.dart';

/// App 端语音转文字：录音结束后上传腾讯云「一句话识别」（SentenceRecognition）。
///
/// 交互沿用「按住说话 → 松手 → 出结果」：录音时按 16k / 单声道 / 16bit PCM
/// 收集音频，松手后封装为 WAV 并调用腾讯云 ASR，返回识别文本。
class SpeechIoEngine implements SpeechEngine {
  static const int _sampleRate = 16000;

  /// 单次录音上限（秒）。腾讯云一句话识别支持 60 秒以内的音频，这里沿用 30 秒。
  static const int _maxSeconds = 30;

  @override
  void Function(String type, String text)? onEvent;

  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _sub;
  final BytesBuilder _pcm = BytesBuilder(copy: false);

  /// 会话代号：每次开始/取消都会变化，用于丢弃过期会话的异步回调
  int _gen = 0;

  bool _starting = false;
  bool _active = false; // 正在录音
  bool _collecting = false; // 正在接收音频流数据
  bool _ended = true;
  Timer? _limitTimer;

  @override
  bool get available => true;

  @override
  bool get listening => _active;

  /// 在线识别无需预热模型
  @override
  Future<void> preload() async {}

  @override
  Future<void> start() async {
    if (_active || _starting) return;
    final gen = ++_gen;
    _starting = true;
    _ended = false;
    _pcm.clear();

    try {
      // 1. 麦克风权限（record 会根据需要弹出系统授权）
      var perm = false;
      try {
        _recorder ??= AudioRecorder();
        perm = await _recorder!.hasPermission();
      } catch (e) { logIgnored(e); }
      if (gen != _gen) return;
      if (!perm) {
        _starting = false;
        onEvent?.call('error', '缺少麦克风权限，请在系统设置中开启');
        _emitEnd();
        return;
      }

      // 2. 开始录音，收集 16k/单声道/16bit PCM
      final stream = await _recorder!.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
      ));
      if (gen != _gen) {
        await _stopRecorder();
        return;
      }
      _collecting = true;
      _sub = stream.listen(
        (data) {
          if (!_collecting || gen != _gen) return;
          final pcm = _align(data);
          if (pcm.isNotEmpty) _pcm.add(pcm);
        },
        onError: (_) {
          if (gen == _gen && _active && !_ended) {
            onEvent?.call('error', '录音失败，请检查麦克风是否被占用');
          }
        },
      );
      _active = true;
      _starting = false;
      _limitTimer = Timer(const Duration(seconds: _maxSeconds), () {
        if (_active && gen == _gen) stop();
      });
    } catch (_) {
      if (gen != _gen) return;
      _starting = false;
      _active = false;
      await _stopRecorder();
      onEvent?.call('error', '语音识别启动失败');
      _emitEnd();
    }
  }

  @override
  Future<void> stop() async {
    // 还在准备阶段（权限弹窗中）就再点一次：直接取消
    if (_starting && !_active) {
      _gen++;
      _starting = false;
      _emitEnd();
      await _stopRecorder();
      return;
    }
    if (!_active) return;

    final gen = _gen;
    _active = false;
    await _stopRecorder();
    if (gen != _gen) return; // 已被取消

    final pcm = _pcm.takeBytes();
    _pcm.clear();
    if (pcm.isEmpty) {
      onEvent?.call('error', '未能听清，请重试');
      _emitEnd();
      return;
    }

    try {
      final text = await TencentAsr.recognizePcm(pcm, sampleRate: _sampleRate);
      if (gen != _gen) return;
      final t = text.trim();
      if (t.isNotEmpty) {
        onEvent?.call('result', t);
      } else {
        onEvent?.call('error', '未能听清，请重试');
      }
    } catch (e) {
      if (gen != _gen) return;
      onEvent?.call(
        'error',
        e is AsrException ? e.message : '语音识别失败，请重试',
      );
    }
    if (gen != _gen) return;
    _emitEnd();
  }

  @override
  Future<void> cancel() async {
    _gen++;
    _active = false;
    _starting = false;
    await _stopRecorder();
    _pcm.clear();
    _emitEnd();
  }

  Future<void> _stopRecorder() async {
    _limitTimer?.cancel();
    _limitTimer = null;
    try {
      await _recorder?.stop();
    } catch (e) { logIgnored(e); }
    _collecting = false;
    try {
      await _sub?.cancel();
    } catch (e) { logIgnored(e); }
    _sub = null;
  }

  /// 把音频块整理成对齐的 16bit PCM（偶数长度），避免 WAV 数据长度为奇数
  static Uint8List _align(Uint8List data) {
    final n = data.length & ~1;
    if (n == 0) return Uint8List(0);
    return Uint8List.fromList(n == data.length ? data : data.sublist(0, n));
  }

  /// 保证一次收音只向外发出一次 end 事件
  void _emitEnd() {
    if (_ended) return;
    _ended = true;
    _active = false;
    _starting = false;
    _collecting = false;
    onEvent?.call('end', '');
  }
}

SpeechEngine createSpeechEngine() => SpeechIoEngine();
