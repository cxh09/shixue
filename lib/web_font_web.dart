// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:typed_data';

import 'dart:html' as html;

import 'package:flutter/services.dart';

/// 本地字体的字族名：与 theme.dart 的 kFont 保持一致，
/// 这样所有 `ts()` 文字样式与 Material 主题默认文字都直接命中本地字体。
const String _family = 'sans-serif';

Future<ByteData> _fetchFont(String url) async {
  final req = await html.HttpRequest.request(url, responseType: 'arraybuffer');
  final body = req.response;
  if (body is ByteBuffer) return ByteData.view(body);
  if (body is Uint8List) return ByteData.view(body.buffer);
  throw StateError('字体加载失败: $url');
}

/// 在首帧前把常用中文字体注册进 CanvasKit，避免运行时去 fonts.gstatic.com
/// 拉取上百个字体分片（国内网络下会长时间卡住）。
Future<void> loadWebFonts() async {
  try {
    final loader = FontLoader(_family)
      ..addFont(_fetchFont('fonts/NotoSansSC-Regular.woff2'))
      ..addFont(_fetchFont('fonts/NotoSansSC-Bold.woff2'));
    await loader.load().timeout(const Duration(seconds: 6));
  } catch (_) {
    // 加载失败不阻塞启动：退回引擎默认字体行为
  }
}
