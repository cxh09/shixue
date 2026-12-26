import 'package:flutter/material.dart';

Widget buildHtmlView(String html, {Key? key}) => Center(
  key: key,
  child: Padding(
    padding: const EdgeInsets.all(24),
    child: Text(
      '当前平台暂不支持在应用内运行 HTML',
      textAlign: TextAlign.center,
      style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
    ),
  ),
);

Widget buildAdaptiveHtmlView(
  String html, {
  Key? key,
  ValueChanged<double>? onHeight,
}) => buildHtmlView(html, key: key);

Widget buildUrlView(String url) => const SizedBox.shrink();

Widget buildMoyuView() => const SizedBox.shrink();

Future<void> reloadMoyuView() async {}

Future<void> disposeMoyuView() async {}

Future<void> prewarmMoyuView() async {}

Widget buildMoyuPrewarmView({required VoidCallback onDone}) {
  onDone();
  return const SizedBox.shrink();
}
