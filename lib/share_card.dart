import 'dart:async';
import 'dart:math' as math;
import 'safe_log.dart';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'chat.dart';
import 'html_runner.dart';
import 'md.dart';
import 'models.dart';
import 'native.dart';
import 'plot.dart';
import 'state.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

/// 与对话页面保持一致的消息长图：
/// - 用户消息直接复用 [UserBubble]（右对齐、同色气泡、180x135 图片、文档标签）；
/// - AI 消息复刻 [AiTextBlock] 的排版与卡片 offset 穿插位置、点击链接；
/// - 卡片外框复刻 InlineHtmlCard（图标标题行 + 14 圆角冷白底 1px 边框），
///   内容用离屏 WebView 渲染出的真实 PNG 填充（避免平台视图无法被截图）。
/// - 逻辑宽度与聊天列表完全相同（左右各 16 边距），不截断正文。
class SharePosterCard extends StatelessWidget {
  final bool ai;
  final String question;
  final String content;
  final String dateLabel;
  final Color accent;
  final String imageDataUrl;
  final List<Uint8List?> cardShots;
  final List<String> cardTitles;
  final List<String> cardFallbacks;
  final bool cardsRendering;

  /// 原始消息与上下文提问（传入后按对话原貌渲染）
  final ChatMsg? msg;
  final ChatMsg? userContextMsg;
  final List<HtmlCard> cards;

  const SharePosterCard({
    Key? key,
    required this.ai,
    required this.content,
    required this.accent,
    this.question = '',
    this.dateLabel = '',
    this.imageDataUrl = '',
    this.cardShots = const [],
    this.cardTitles = const [],
    this.cardFallbacks = const [],
    this.cardsRendering = false,
    this.msg,
    this.userContextMsg,
    this.cards = const [],
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final effective =
        msg ??
        ChatMsg(
          role: ai ? 'ai' : 'user',
          text: content,
          image: imageDataUrl,
          cards: cards,
        );
    final ctxMsg =
        userContextMsg ??
        (question.trim().isNotEmpty
            ? ChatMsg(role: 'user', text: question)
            : null);

    final children = <Widget>[];
    if (effective.role != 'ai') {
      // 用户消息：原封不动复用聊天气泡
      children.add(UserBubble(effective));
    } else {
      if (ctxMsg != null) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: UserBubble(ctxMsg),
          ),
        );
      }
      children.add(_buildAiLikeConversation(effective));
    }

    // 海报排版固定按设计稿字号渲染，不跟随系统「字体大小」缩放，
    // 避免真机把系统字体调大后行宽溢出、导出图与设计不一致。
    return MediaQuery.withNoTextScaling(
      child: ColoredBox(
        color: C.bg,
        child: Padding(
          // 与答疑列表 ListView 的 padding (16, 6, 16, 14) 完全一致
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        ),
      ),
    );
  }

  Widget _buildAiLikeConversation(ChatMsg m) {
    if (m.error) {
      return Container(
        key: const ValueKey('share-ai-error'),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: const Color(0x1AFF6B5E),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: C.redSoft.withOpacity(0.45)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(LucideIcons.circleAlert, size: 16, color: C.redSoft),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(m.text, style: ts(13, color: C.redSoft, h: 1.55)),
            ),
          ],
        ),
      );
    }

    final sourceText = m.text;
    final rawCards = (msg != null
        ? m.cards
        : cards.isNotEmpty
        ? cards
        : const <HtmlCard>[]);
    final sortedCards = List<HtmlCard>.of(rawCards)
      ..sort((a, b) => a.offset.compareTo(b.offset));
    // 将每张卡映射到对应的截图索引（按原列表顺序）
    final shotByCard = <HtmlCard, int>{};
    for (var i = 0; i < rawCards.length; i++) {
      shotByCard[rawCards[i]] = i;
    }

    final children = <Widget>[];
    void addText(String raw) {
      final t = raw.trim();
      if (t.isEmpty) return;
      children.add(
        MdText(t, size: 14.5, color: C.body, height: 1.78, typing: false),
      );
    }

    if (sortedCards.isEmpty) {
      addText(sourceText);
    } else {
      var pos = 0;
      for (var ci = 0; ci < sortedCards.length; ci++) {
        final c = sortedCards[ci];
        final off = c.offset.clamp(pos, sourceText.length);
        addText(sourceText.substring(pos, off));
        final shotIdx = shotByCard[c] ?? ci;
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: _StaticInlineCard(
              key: ValueKey('share-inline-card-$ci'),
              card: c,
              shot: shotIdx < cardShots.length ? cardShots[shotIdx] : null,
              fallback: shotIdx < cardFallbacks.length
                  ? cardFallbacks[shotIdx]
                  : htmlCardPlainText(c.html),
              rendering: cardsRendering,
              accent: accent,
            ),
          ),
        );
        pos = off;
      }
      addText(sourceText.substring(pos));
    }

    final actionUrl = m.actionUrl.trim();
    if (actionUrl.isNotEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            '点击链接',
            style: ts(
              14,
              color: accent,
              h: 1.6,
            ).copyWith(decoration: TextDecoration.underline),
          ),
        ),
      );
    }

    // 函数图像：与聊天页 AiTextBlock 一致，紧跟在正文/卡片之后一起进入分享长图
    if (m.plot != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _StaticPlotCard(
            key: const ValueKey('share-plot-card'),
            plot: m.plot!,
            accent: accent,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}

/// 函数图像卡片的静态等价外观（复用聊天页 [PlotView] + 右上角公式角标，
/// 不挂点击放大手势，随海报一起被 RepaintBoundary 截进导出图）。
class _StaticPlotCard extends StatelessWidget {
  final String plot;
  final Color accent;

  const _StaticPlotCard({
    Key? key,
    required this.plot,
    required this.accent,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final spec = PlotSpec.tryParse(plot);
    if (spec == null || spec.curves.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: AspectRatio(
          aspectRatio: PlotView.cardAspect(spec),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: PlotView(plot, accentColor: accent),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 216),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x8C0A0A0C),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: PlotFormula(
                        spec,
                        key: const ValueKey('share-plot-formula'),
                        fontSize: 10.5,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// InlineHtmlCard 的静态等价外观（用于导出长图，避免平台视图无法被截图）
class _StaticInlineCard extends StatelessWidget {
  final HtmlCard card;
  final Uint8List? shot;
  final String fallback;
  final bool rendering;
  final Color accent;

  const _StaticInlineCard({
    Key? key,
    required this.card,
    required this.shot,
    required this.fallback,
    required this.rendering,
    required this.accent,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final hasWeb = card.html.trim().isNotEmpty;
    final hasImg = card.image.trim().isNotEmpty;
    final hasUrl = card.url.trim().isNotEmpty;
    if (!hasWeb && !hasImg && !hasUrl) return const SizedBox.shrink();
    final title = card.title.trim().isEmpty ? '网页卡片' : card.title.trim();

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 2, right: 2, bottom: 5),
              child: Row(
                children: [
                  Icon(LucideIcons.layoutTemplate, size: 13, color: accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(12.5, w: FontWeight.w600, color: C.text2),
                    ),
                  ),
                  if (hasWeb)
                    Icon(LucideIcons.maximize2, size: 14, color: C.text3),
                ],
              ),
            ),
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: kCardColdWhite,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: C.dark
                      ? const Color(0xFF343842)
                      : const Color(0xFFD3DCEB),
                  width: 1,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hasImg)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          height: 176,
                          width: double.infinity,
                          child: card.image.trim().startsWith('data:image')
                              ? DataImage(
                                  card.image.trim(),
                                  width: double.infinity,
                                  height: 176,
                                  placeholderHeight: 176,
                                  fit: BoxFit.cover,
                                )
                              : Image.network(
                                  card.image.trim(),
                                  height: 176,
                                  width: double.infinity,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => ColoredBox(
                                    color: C.field,
                                    child: Center(
                                      child: Icon(
                                        LucideIcons.imageOff,
                                        size: 22,
                                        color: C.text3,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  if (hasUrl)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      color: C.card,
                      child: Row(
                        children: [
                          Icon(
                            LucideIcons.externalLink,
                            size: 15,
                            color: accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              card.url.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ts(
                                12.5,
                                w: FontWeight.w500,
                                color: C.text2,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '打开',
                            style: ts(12.5, w: FontWeight.w600, color: accent),
                          ),
                        ],
                      ),
                    ),
                  if (hasWeb)
                    shot != null && shot!.isNotEmpty
                        ? Image.memory(
                            shot!,
                            key: const ValueKey('share-card-shot'),
                            width: double.infinity,
                            fit: BoxFit.fitWidth,
                          )
                        : Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              fallback.isNotEmpty
                                  ? fallback
                                  : (rendering ? '卡片图片生成中…' : '卡片暂时无法截图'),
                              style: ts(
                                13,
                                color: const Color(0xFF1F2937),
                                h: 1.6,
                              ),
                            ),
                          ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 提取卡片 HTML 里的纯文本（去掉脚本、样式和标签），截图不可用时作为兜底
String htmlCardPlainText(String html) {
  var s = html
      .replaceAll(
        RegExp(r'<script[\s\S]*?</script>', caseSensitive: false),
        ' ',
      )
      .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.length > 600 ? '${s.substring(0, 600)}…' : s;
}

/// 将屏幕上已绘制的 RepaintBoundary 导出为 PNG 字节
const double kShareImageWidthPx = 1080;

/// 分享长图的固定逻辑宽度（dp）。
/// 无论手机还是平板，海报都按这个宽度排版，再导出为 [kShareImageWidthPx] 宽的 PNG。
/// 这样不同 DPI / 屏幕尺寸的设备生成的图片排版与字号完全一致，
/// 不会出现平板上因为排版更宽而显得字小、行密的问题。
const double kSharePosterLogicalWidth = 390;

Future<Uint8List?> captureBoundaryPng(
  GlobalKey boundaryKey, {
  double? pixelRatio,
  double? targetWidth,
}) async {
  final ctx = boundaryKey.currentContext;
  if (ctx == null) return null;
  final renderObject = ctx.findRenderObject();
  if (renderObject is! RenderRepaintBoundary || !renderObject.hasSize) {
    return null;
  }
  final size = renderObject.size;
  if (size.isEmpty) return null;
  final ratio = targetWidth != null && size.width > 0
      ? targetWidth / size.width
      : (pixelRatio ?? 2);
  final outW = (size.width * ratio).ceil();
  final outH = (size.height * ratio).ceil();
  // 多题卡片海报（20 题可达 3 万像素以上）单次 toImage 可能超过 GPU 最大纹理尺寸
  // （常见 8192 / 16384），在真机上会被截断或错位。超长时按竖向分片截取再拼回整张。
  const maxSlicePx = 4096;
  // RepaintBoundary 的 OffsetLayer 支持按子矩形 toImage，用于超长海报分片截取
  // ignore: invalid_use_of_protected_member
  final layer = renderObject.layer;
  if (outH > maxSlicePx && layer is OffsetLayer) {
    final stitched = await _captureInSlices(
      layer,
      size: size,
      ratio: ratio,
      outW: outW,
      outH: outH,
      maxSlicePx: maxSlicePx,
    );
    if (stitched != null) return stitched;
    // 分片失败时回退到整张截取
  }
  ui.Image? image;
  try {
    image = await renderObject.toImage(pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
  }
}

/// 竖向分片截取 RepaintBoundary 的 Layer 再拼成一张完整 PNG
Future<Uint8List?> _captureInSlices(
  OffsetLayer layer, {
  required Size size,
  required double ratio,
  required int outW,
  required int outH,
  required int maxSlicePx,
}) async {
  final slices = <ui.Image>[];
  ui.Image? merged;
  try {
    var yPx = 0;
    while (yPx < outH) {
      final slicePx = math.min(maxSlicePx, outH - yPx);
      final y0 = yPx / ratio;
      final y1 = math.min(size.height, (yPx + slicePx) / ratio);
      final img = await layer.toImage(
        Rect.fromLTWH(0, y0, size.width, y1 - y0),
        pixelRatio: ratio,
      );
      slices.add(img);
      yPx += slicePx;
    }
    if (slices.isEmpty) return null;
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    final paint = Paint()..filterQuality = FilterQuality.medium;
    var dy = 0.0;
    for (final s in slices) {
      canvas.drawImage(s, Offset(0, dy), paint);
      dy += s.height.toDouble();
    }
    final totalH = math.max(outH, dy.ceil());
    merged = await rec.endRecording().toImage(outW, totalH);
    final data = await merged.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  } finally {
    for (final s in slices) {
      s.dispose();
    }
    merged?.dispose();
  }
}

/// 长按菜单「分享」入口：打开「分享」面板（文字分享 / 生成图片 / 复制文字）
Future<void> showMessageShareSheet(
  BuildContext context,
  AppState app,
  ChatMsg m,
) async {
  final question = _precedingUserQuestion(app, m);
  var imageUrl = m.image;
  if (imageUrl.isEmpty && m.role != 'user') {
    imageUrl = _precedingUserImage(app, m);
  }
  final plain = m.text.trim().isNotEmpty ? m.text : app.msgPlainText(m);
  final action = await trackModalRoute(
    Navigator.of(context),
    showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return AppScope(
          app: app,
          child: Container(
            key: const ValueKey('msg-share-sheet'),
            padding: EdgeInsets.fromLTRB(
              20,
              14,
              20,
              18 + MediaQuery.of(ctx).padding.bottom,
            ),
            decoration: BoxDecoration(
              color: C.sheetBg,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      '分享',
                      style: ts(17, w: FontWeight.w700, color: C.strong),
                    ),
                    const Spacer(),
                    Semantics(
                      button: true,
                      label: '关闭分享',
                      child: GestureDetector(
                        key: const ValueKey('msg-share-close'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => Navigator.of(ctx).pop(),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(LucideIcons.x, size: 20, color: C.text3),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _ShareGridItem(
                        itemKey: const ValueKey('share-opt-text'),
                        icon: LucideIcons.send,
                        label: '文字分享',
                        color: app.accent.hex,
                        onTap: () => Navigator.of(ctx).pop('text'),
                      ),
                    ),
                    Expanded(
                      child: _ShareGridItem(
                        itemKey: const ValueKey('share-opt-image'),
                        icon: LucideIcons.image,
                        label: '生成图片',
                        color: app.accent.hex,
                        onTap: () => Navigator.of(ctx).pop('image'),
                      ),
                    ),
                    Expanded(
                      child: _ShareGridItem(
                        itemKey: const ValueKey('share-opt-copy'),
                        icon: LucideIcons.copy,
                        label: '复制文字',
                        color: app.accent.hex,
                        onTap: () => Navigator.of(ctx).pop('copy'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (!context.mounted || action == null) return;
  if (action == 'text') {
    app.shareMsg(m);
  } else if (action == 'copy') {
    app.copyMsg(m);
  } else if (action == 'image') {
    await showShareImagePreview(
      context,
      app,
      ai: m.role != 'user',
      question: question,
      content: plain,
      imageDataUrl: imageUrl,
      cards: m.cards,
      msg: m,
      userContextMsg: _precedingUserMsg(app, m),
    );
  }
}

ChatMsg? _precedingUserMsg(AppState app, ChatMsg m) {
  if (m.role == 'user') return null;
  final idx = app.ask.messages.indexOf(m);
  for (var i = idx - 1; i >= 0; i--) {
    if (app.ask.messages[i].role == 'user') return app.ask.messages[i];
  }
  return null;
}

String _precedingUserQuestion(AppState app, ChatMsg m) {
  if (m.role == 'user') return '';
  final idx = app.ask.messages.indexOf(m);
  for (var i = idx - 1; i >= 0; i--) {
    final p = app.ask.messages[i];
    if (p.role == 'user') return p.text.trim();
  }
  return '';
}

String _precedingUserImage(AppState app, ChatMsg m) {
  final idx = app.ask.messages.indexOf(m);
  for (var i = idx - 1; i >= 0; i--) {
    final p = app.ask.messages[i];
    if (p.role == 'user') return p.image;
  }
  return '';
}

class _ShareGridItem extends StatelessWidget {
  final Key itemKey;
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _ShareGridItem({
    required this.itemKey,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: itemKey,
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: C.card,
                shape: BoxShape.circle,
                border: Border.all(color: C.lineSoft, width: 0.8),
              ),
              child: Icon(icon, size: 25, color: color),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: ts(13, w: FontWeight.w600, color: C.strong),
            ),
          ],
        ),
      ),
    );
  }
}

/// 生成图片预览弹窗：WYSIWYG 预览海报长图，支持「保存相册 / 下载」与「分享图片」
Future<void> showShareImagePreview(
  BuildContext context,
  AppState app, {
  required bool ai,
  required String question,
  required String content,
  String imageDataUrl = '',
  List<HtmlCard> cards = const [],
  ChatMsg? msg,
  ChatMsg? userContextMsg,
}) {
  final boundaryKey = GlobalKey();
  final shots = List<Uint8List?>.filled(cards.length, null);
  bool cardsReady = cards.isEmpty;
  bool renderStarted = false;

  Future<void> renderCards(
    StateSetter setSheetState, {
    required int widthCss,
  }) async {
    for (var i = 0; i < cards.length; i++) {
      // 纯图/纯链接卡片无需网页截图，外观直接静态复刻
      if (cards[i].html.trim().isEmpty) {
        shots[i] = null;
        continue;
      }
      try {
        final bytes = await Native.renderHtmlImage(
          normalizeHtmlDocument(cards[i].html),
          widthCss: widthCss,
        ).timeout(const Duration(seconds: 16));
        if (bytes != null && bytes.isNotEmpty) {
          shots[i] = bytes;
          // 预先解码，避免刚放进树里尚未解码就被 RepaintBoundary 截成空白
          if (context.mounted) {
            unawaited(
              precacheImage(
                MemoryImage(bytes),
                context,
              ).catchError((Object _) {}),
            );
          }
        }
      } catch (e) { logIgnored(e); }
      setSheetState(() {});
    }
    cardsReady = true;
    setSheetState(() {});
  }

  final now = DateTime.now();
  final dateLabel =
      '${now.month}月${now.day}日 ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

  return trackModalRoute(
    Navigator.of(context),
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        bool busy = false;
        String status = '';
        bool statusOk = true;
        return StatefulBuilder(
          builder: (ctx, setState) {
            // 海报固定按手机端逻辑宽度排版，平板/桌面端由 FittedBox 缩放显示
            const posterW = kSharePosterLogicalWidth;
            if (!renderStarted && cards.isNotEmpty) {
              renderStarted = true;
              // 卡片截图宽度与海报内容区实际宽度一致，保证排版与清晰度匹配
              final cardW = (posterW - 32).round().clamp(240, 1200);
              renderCards(setState, widthCss: cardW);
            }

            Future<void> run(String kind) async {
              if (busy) return;
              setState(() {
                busy = true;
                status = cards.isEmpty ? '' : '正在把网页卡片渲染进图片…';
              });
              try {
                // 导出前确保网页卡片截图全部完成，避免把加载占位画进最终图片。
                // 多题卡片逐张离屏渲染耗时较长（20 题约 15~30s），等待上限放宽到 45s。
                var waited = 0;
                while (!cardsReady && waited < 45000) {
                  await Future<void>.delayed(const Duration(milliseconds: 60));
                  waited += 60;
                }
                if (!ctx.mounted) return;
                setState(() => status = '');
                final bytes = await captureBoundaryPng(
                  boundaryKey,
                  targetWidth: kShareImageWidthPx,
                );
                if (!ctx.mounted) return;
                if (bytes == null || bytes.isEmpty) {
                  setState(() {
                    status = '图片生成失败，请稍后重试';
                    statusOk = false;
                  });
                  return;
                }
                final stamp =
                    '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}.png';
                if (kind == 'share') {
                  if (kIsWeb) {
                    final ok = await AppStore.downloadImageBytes(stamp, bytes);
                    if (!ctx.mounted) return;
                    setState(() {
                      statusOk = ok;
                      status = ok ? '已下载 PNG 图片，可在下载目录中找到并分享' : '浏览器下载失败，请重试';
                    });
                  } else {
                    final ok = await Native.shareImage(
                      bytes,
                      name: stamp,
                      text: '来自 拾学 AI',
                    );
                    if (!ctx.mounted) return;
                    final desktop = isDesktopPlatform(defaultTargetPlatform);
                    setState(() {
                      statusOk = ok;
                      if (ok) {
                        status = desktop ? '图片已复制到剪贴板，可直接粘贴分享' : '';
                      } else {
                        status = desktop
                            ? '分享图片失败，可先「保存图片」'
                            : '当前设备不支持直接分享图片，可先「保存图片」';
                      }
                    });
                  }
                } else {
                  if (kIsWeb) {
                    final ok = await AppStore.downloadImageBytes(stamp, bytes);
                    if (!ctx.mounted) return;
                    setState(() {
                      statusOk = ok;
                      status = ok ? '已开始下载 PNG 图片' : '浏览器下载失败，请重试';
                    });
                  } else {
                    final ok = await Native.saveImage(bytes, name: stamp);
                    if (!ctx.mounted) return;
                    final desktop = isDesktopPlatform(defaultTargetPlatform);
                    setState(() {
                      statusOk = ok;
                      if (ok) {
                        status = desktop
                            ? '已保存到 Pictures/拾学AI 文件夹'
                            : '已保存到系统相册（Pictures/拾学AI）';
                      } else {
                        status = desktop
                            ? '未保存图片（已取消或保存失败）'
                            : '保存到相册失败，可尝试「分享图片」发送给自己';
                      }
                    });
                  }
                }
              } catch (_) {
                if (ctx.mounted) {
                  setState(() {
                    status = '操作失败，请重试';
                    statusOk = false;
                  });
                }
              } finally {
                if (ctx.mounted) setState(() => busy = false);
              }
            }

            final mq = MediaQuery.of(ctx);
            return AppScope(
              app: app,
              child: Container(
                key: const ValueKey('share-image-sheet'),
                constraints: BoxConstraints(maxHeight: mq.size.height * 0.88),
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  10,
                  12 + mq.viewPadding.bottom,
                ),
                decoration: BoxDecoration(
                  color: C.sheetBg,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(20),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          '生成分享图片',
                          style: ts(16.5, w: FontWeight.w700, color: C.strong),
                        ),
                        const Spacer(),
                        Semantics(
                          button: true,
                          label: '关闭',
                          child: GestureDetector(
                            key: const ValueKey('share-image-close'),
                            behavior: HitTestBehavior.opaque,
                            onTap: busy ? null : () => Navigator.of(ctx).pop(),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Icon(
                                LucideIcons.x,
                                size: 20,
                                color: C.text3,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: LayoutBuilder(
                          builder: (ctx, box) {
                            // 海报固定手机端逻辑宽度；预览区更窄时由 FittedBox 缩小
                            const posterW = kSharePosterLogicalWidth;
                            return Align(
                              alignment: Alignment.topCenter,
                              child: SingleChildScrollView(
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: box.maxWidth,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.topCenter,
                                    child: RepaintBoundary(
                                      key: boundaryKey,
                                      child: SizedBox(
                                        width: posterW,
                                        child: SharePosterCard(
                                          ai: ai,
                                          question: question,
                                          content: content,
                                          dateLabel: dateLabel,
                                          accent: app.accent.hex,
                                          imageDataUrl: imageDataUrl,
                                          cardShots: shots,
                                          cardTitles: [
                                            for (final c in cards) c.title,
                                          ],
                                          cardFallbacks: [
                                            for (final c in cards)
                                              htmlCardPlainText(c.html),
                                          ],
                                          cardsRendering: renderStarted,
                                          msg: msg,
                                          userContextMsg: userContextMsg,
                                          cards: cards,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    if (status.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          status,
                          key: const ValueKey('share-image-status'),
                          textAlign: TextAlign.center,
                          style: ts(
                            12,
                            w: FontWeight.w600,
                            color: statusOk ? app.accent.hex : C.red,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('share-image-save'),
                            onPressed: busy ? null : () => run('save'),
                            icon: const Icon(LucideIcons.download, size: 17),
                            label: Text(busy ? '生成中…' : '保存图片'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: C.strong,
                              side: BorderSide(color: C.line),
                              minimumSize: const Size(0, 46),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(23),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            key: const ValueKey('share-image-send'),
                            onPressed: busy ? null : () => run('share'),
                            icon: const Icon(LucideIcons.share, size: 17),
                            label: const Text('分享图片'),
                            style: FilledButton.styleFrom(
                              backgroundColor: app.accent.hex,
                              foregroundColor: app.accent.ink,
                              minimumSize: const Size(0, 46),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(23),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
