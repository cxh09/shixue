import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/share_card.dart';

/// 读取 PNG 宽高（IHDR）
(int, int) _pngSize(List<int> png) {
  final bd = ByteData.sublistView(Uint8List.fromList(png));
  return (bd.getUint32(16), bd.getUint32(20));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('超长海报分片导出：宽度完整、跨分片无缝、底部内容不被截断', (tester) async {
    final key = GlobalKey();
    const logicalW = 390.0;
    const logicalH = 2000.0; // 2000 * (1080/390) ≈ 5538px，超过单片 4096px 上限
    await tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: logicalW,
              height: logicalH,
              child: Stack(
                children: [
                  const ColoredBox(color: Colors.white),
                  // 跨越分片边界（约 1479 逻辑高度）的绿色横条
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 1460,
                    height: 40,
                    child: const ColoredBox(color: Color(0xFF00FF00)),
                  ),
                  // 底部整宽红条，用于验证最后一片没有被截断
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 120,
                    child: const ColoredBox(color: Color(0xFFFF0000)),
                  ),
                ],
              ),
            ),
          ),
          ),
        ),
      ),
    );
    await tester.pump();

    final png = await tester.runAsync(
      () => captureBoundaryPng(key, targetWidth: kShareImageWidthPx),
    );
    expect(png, isNotNull);
    final (w, h) = _pngSize(png!);
    expect(w, 1080);
    expect(h, greaterThanOrEqualTo(5530));

    final img = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(png);
      final f = await codec.getNextFrame();
      codec.dispose();
      return f.image;
    });
    final rgba = (await tester.runAsync(() async {
      final bd = await img!.toByteData(format: ui.ImageByteFormat.rawRgba);
      return bd!.buffer.asUint8List();
    }))!;
    Color at(int x, int y) {
      final i = (y * w + x) * 4;
      return Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]);
    }

    // 跨分片边界的绿色横条应当存在且横向铺满
    final greenY = (1460 / logicalH * h).round() + 5;
    for (final x in [2, 540, w - 3]) {
      expect(at(x, greenY), const Color(0xFF00FF00), reason: 'x=$x');
    }
    // 底部红条铺满整宽（左缘到右缘都有内容）
    for (final x in [2, 540, w - 3]) {
      expect(at(x, h - 5), const Color(0xFFFF0000), reason: 'x=$x');
    }
    img!.dispose();
  });
}
