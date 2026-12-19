import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'image_viewer.dart';
import 'md.dart';
import 'models.dart';
import 'theme.dart';
import 'widgets.dart';

class MsgOp {
  final IconData icon;
  final bool on;
  final VoidCallback onTap;
  final String? label;
  const MsgOp(this.icon, this.onTap, {this.on = false, this.label});
}

/// 图标按钮的语义标签（读屏器播报用），供消息操作栏与其它纯图标按钮复用
String iconSemanticLabel(IconData icon) {
  if (icon == LucideIcons.copy) return '复制';
  if (icon == LucideIcons.thumbsUp) return '点赞';
  if (icon == LucideIcons.thumbsDown) return '点踩';
  if (icon == LucideIcons.share) return '分享';
  if (icon == LucideIcons.refreshCw) return '重新生成';
  if (icon == LucideIcons.trash2) return '删除';
  if (icon == LucideIcons.plus) return '添加';
  if (icon == LucideIcons.arrowUp) return '发送';
  if (icon == LucideIcons.x) return '关闭';
  if (icon == LucideIcons.chevronLeft) return '返回';
  if (icon == LucideIcons.chevronRight) return '进入';
  if (icon == LucideIcons.ellipsis) return '更多';
  if (icon == LucideIcons.menu) return '任务列表';
  if (icon == LucideIcons.circleAlert) return '提示';
  return '操作';
}

/// AI 对话底部提示语：答疑与 AI 讲题等对话界面统一展示
const kAiDisclaimer = '此内容由AI生成。持续思考，明辨自持。';

class AiDisclaimer extends StatelessWidget {
  const AiDisclaimer({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(
        kAiDisclaimer,
        textAlign: TextAlign.center,
        style: ts(11, color: C.faint),
      ),
    );
  }
}

/* AI 消息下方的操作图标行 */
class MsgOpsRow extends StatelessWidget {
  final List<MsgOp> ops;
  const MsgOpsRow(this.ops, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    return Padding(
      padding: const EdgeInsets.only(top: 12, left: 2),
      child: Row(
        children: [
          for (final op in ops)
            Padding(
              padding: const EdgeInsets.only(right: 20),
              child: Semantics(
                button: true,
                selected: op.on,
                label: op.label ?? iconSemanticLabel(op.icon),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: op.onTap,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(op.icon, size: 18, color: op.on ? accent.hex : C.text4),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/* 用户气泡（右侧） */
class UserBubble extends StatelessWidget {
  final ChatMsg m;
  const UserBubble(this.m, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: math.min(
                MediaQuery.sizeOf(context).width * 0.82, 620.0)),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: C.bubble,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomRight: Radius.circular(6),
              bottomLeft: Radius.circular(18),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (m.image.isNotEmpty) _BubbleImage(m.image),
              Text(m.text, style: ts(14.5, color: C.text, h: 1.6)),
            ],
          ),
        ),
      ),
    );
  }
}

class _BubbleImage extends StatelessWidget {
  final String image;
  const _BubbleImage(this.image);

  @override
  Widget build(BuildContext context) {
    final bytes = decodeDataUrl(image);
    if (bytes == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        button: true,
        label: '查看图片',
        child: GestureDetector(
          key: const ValueKey('chat-image'),
          behavior: HitTestBehavior.opaque,
          onTap: () => showImageViewer(context, image, tag: '图片'),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(bytes, fit: BoxFit.cover, width: 180),
          ),
        ),
      ),
    );
  }
}

/* AI 文本（无气泡），可选函数图像与失败附注 */
class AiTextBlock extends StatelessWidget {
  final ChatMsg m;
  final bool showPlot;
  final String? note;

  const AiTextBlock(this.m, {Key? key, this.showPlot = true, this.note}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    if (m.text.isNotEmpty) {
      final blank = m.pending && m.thinking && m.text == '正在思考…';
      if (blank) {
        children.add(Text(m.text, style: ts(14.5, color: C.body, h: 1.78)));
      } else {
        children.add(MdText(
          m.text,
          size: 14.5,
          color: C.body,
          height: 1.78,
          typing: m.typing,
        ));
      }
    }
    if (showPlot && m.plot != null && !m.typing) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 12),
        child: PlotCard(m.plot!),
      ));
    }
    if (note != null && note!.isNotEmpty && !m.typing) {
      // 常驻灰条：例如「本地示例回复（未配置 API）」，避免误当成真实 AI 结果
      children.add(Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: C.fill,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: C.lineSoft),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.info, size: 12, color: C.text3),
            const SizedBox(width: 5),
            Flexible(child: Text(note!, style: ts(11, color: C.text2, h: 1.5))),
          ],
        ),
      ));
    }
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
    final app = AppScope.of(context);
    if (!app.devMode) return body;
    return GestureDetector(
      key: ValueKey('ai-dev-${m.logId.isNotEmpty ? m.logId : m.text.hashCode}'),
      behavior: HitTestBehavior.translucent,
      onLongPress: () => app.openDevMessage(m),
      child: body,
    );
  }
}

/// 函数图像卡片：右上角角标展示图像信息，点击进入全屏查看（拖动 / 缩放）
class PlotCard extends StatelessWidget {
  final String kind;
  final Color? accent;
  const PlotCard(this.kind, {Key? key, this.accent}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accentHex = accent ?? AppScope.of(context).accent.hex;
    final info = plotInfo(kind);
    return Semantics(
      button: true,
      label: '查看函数图像，$info',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showPlotViewer(context, kind, accent: accentHex),
        child: Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: AspectRatio(
          aspectRatio: 360 / 264,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: PlotView(kind, accentColor: accentHex),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 216),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0x8C0A0A0C),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      info,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                        color: Colors.white,
                        height: 1.25,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
          ),
        ),
      ),
    );
  }
}
