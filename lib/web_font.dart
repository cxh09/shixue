import 'web_font_stub.dart'
    if (dart.library.html) 'web_font_web.dart' as impl;

/// Web 端启动时加载本地中文字体（覆盖界面与答疑内容的常用字），
/// 避免 CanvasKit 回退到 fonts.gstatic.com 逐个下载字体分片导致的长时间白屏/卡顿。
/// 其它平台使用系统字体，无需加载。
Future<void> loadWebFonts() => impl.loadWebFonts();
