import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// 语音识别错误（message 可直接展示给用户）
class AsrException implements Exception {
  final String message;
  AsrException(this.message);

  @override
  String toString() => message;
}

/// 腾讯云语音识别「一句话识别」（SentenceRecognition）。
///
/// 录音端输出 16k / 单声道 / 16bit PCM，这里封装成 WAV 后以 base64 上传，
/// 使用 TC3-HMAC-SHA256 签名直接调用 `asr.tencentcloudapi.com`。
class TencentAsr {
  // 腾讯云 API 密钥（SecretId / SecretKey），构建时通过 --dart-define 注入
  static const String secretId = String.fromEnvironment('TENCENT_SECRET_ID');
  static const String secretKey = String.fromEnvironment('TENCENT_SECRET_KEY');

  static const String _endpoint = 'asr.tencentcloudapi.com';
  static const String _service = 'asr';
  static const String _action = 'SentenceRecognition';
  static const String _version = '2019-06-14';

  /// 中文普通话 16k 模型
  static const String _engine = '16k_zh';

  /// 识别一段 16bit PCM 音频，返回识别文本（可能为空串）
  static Future<String> recognizePcm(
    Uint8List pcm, {
    int sampleRate = 16000,
    http.Client? client,
  }) async {
    if (secretId.isEmpty || secretKey.isEmpty) {
      throw AsrException('未配置腾讯云语音识别密钥');
    }
    if (pcm.isEmpty) return '';

    final wav = wrapWav(pcm, sampleRate);
    final payload = jsonEncode({
      'ProjectId': 0,
      'SubServiceType': 2,
      'EngSerViceType': _engine,
      'SourceType': 1,
      'VoiceFormat': 'wav',
      'Data': base64Encode(wav),
      'DataLen': wav.length,
      'WordInfo': 0,
    });

    final now = DateTime.now().toUtc();
    final timestamp = now.millisecondsSinceEpoch ~/ 1000;
    final date = _formatDate(now);
    final authorization = _authorization(payload, timestamp, date);

    http.Response resp;
    final c = client ?? http.Client();
    try {
      resp = await c
          .post(
            Uri.parse('https://$_endpoint/'),
            headers: {
              'Content-Type': 'application/json; charset=utf-8',
              'X-TC-Action': _action,
              'X-TC-Version': _version,
              'X-TC-Timestamp': '$timestamp',
              'Authorization': authorization,
            },
            body: utf8.encode(payload),
          )
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw AsrException('语音识别超时，请重试');
    } catch (_) {
      throw AsrException('语音识别请求失败，请检查网络后重试');
    } finally {
      if (client == null) c.close();
    }

    if (resp.statusCode != 200) {
      throw AsrException('语音识别失败（HTTP ${resp.statusCode}）');
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    } catch (_) {
      throw AsrException('语音识别失败，请重试');
    }
    final r = decoded is Map ? decoded['Response'] : null;
    if (r is! Map) {
      throw AsrException('语音识别失败，请重试');
    }
    final err = r['Error'];
    if (err is Map) {
      throw AsrException(_friendlyError(
        '${err['Code'] ?? ''}',
        '${err['Message'] ?? ''}',
      ));
    }
    final result = r['Result'];
    return result is String ? result : '';
  }

  /// 给 PCM 数据加上 44 字节标准 WAV 头（PCM 16bit 单声道）
  static Uint8List wrapWav(Uint8List pcm, int sampleRate) {
    final n = pcm.length;
    final out = Uint8List(44 + n);
    final b = ByteData.sublistView(out);
    void ascii(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        out[offset + i] = s.codeUnitAt(i);
      }
    }

    ascii(0, 'RIFF');
    b.setUint32(4, 36 + n, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    b.setUint32(16, 16, Endian.little);
    b.setUint16(20, 1, Endian.little); // PCM
    b.setUint16(22, 1, Endian.little); // 单声道
    b.setUint32(24, sampleRate, Endian.little);
    b.setUint32(28, sampleRate * 2, Endian.little); // 字节率
    b.setUint16(32, 2, Endian.little); // 块对齐
    b.setUint16(34, 16, Endian.little); // 采样位数
    ascii(36, 'data');
    b.setUint32(40, n, Endian.little);
    out.setRange(44, 44 + n, pcm);
    return out;
  }

  /// 腾讯云 API 3.0 签名（TC3-HMAC-SHA256）
  static String _authorization(String payload, int timestamp, String date) {
    const signedHeaders = 'content-type;host';
    const canonicalHeaders =
        'content-type:application/json; charset=utf-8\nhost:$_endpoint\n';
    final canonicalRequest = 'POST\n/\n\n$canonicalHeaders\n$signedHeaders\n'
        '${_sha256Hex(payload)}';
    final credentialScope = '$date/$_service/tc3_request';
    final stringToSign = 'TC3-HMAC-SHA256\n$timestamp\n$credentialScope\n'
        '${_sha256Hex(canonicalRequest)}';

    final secretDate = _hmac(utf8.encode('TC3$secretKey'), utf8.encode(date));
    final secretService = _hmac(secretDate, utf8.encode(_service));
    final secretSigning = _hmac(secretService, utf8.encode('tc3_request'));
    final signature = _hex(_hmac(secretSigning, utf8.encode(stringToSign)));

    return 'TC3-HMAC-SHA256 Credential=$secretId/$credentialScope, '
        'SignedHeaders=$signedHeaders, Signature=$signature';
  }

  static String _sha256Hex(String s) => _hex(sha256.convert(utf8.encode(s)).bytes);

  static List<int> _hmac(List<int> key, List<int> data) =>
      Hmac(sha256, key).convert(data).bytes;

  static String _hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static String _formatDate(DateTime utc) {
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String _friendlyError(String code, String message) {
    if (code.contains('SecretId')) return '语音识别密钥无效，请检查配置';
    if (code.contains('Signature')) return '语音识别签名失败，请检查密钥';
    if (code.contains('UnauthorizedOperation')) {
      return '语音识别未授权，请在腾讯云 CAM 中授予 asr 权限';
    }
    if (code.startsWith('AuthFailure') || code.contains('Unauthorized')) {
      return '语音识别服务未开通或无权限，请检查腾讯云配置';
    }
    if (code.contains('NoAudioDetected') ||
        code.contains('SilentAudio') ||
        code.contains('ErrorRecognize')) {
      return '未能听清，请重试';
    }
    if (code.contains('RequestLimitExceeded') || code.contains('LimitExceeded')) {
      return '语音识别请求过于频繁，请稍后重试';
    }
    if (code.contains('ServiceIsolate') ||
        code.contains('ResourcesSoldOut') ||
        code.contains('InternalError') ||
        code.contains('FailedOperation.Service')) {
      return '语音识别服务暂不可用，请稍后重试';
    }
    final detail = message.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (detail.isEmpty) return '语音识别失败，请重试';
    final short = detail.length > 60 ? '${detail.substring(0, 60)}…' : detail;
    return '语音识别失败：$short';
  }
}
