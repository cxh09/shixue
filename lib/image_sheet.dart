import 'state.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'responsive.dart';
import 'theme.dart';
import 'widgets.dart';

/// 加号面板里的一个功能项
class AddAction {
  final IconData icon;
  final String label;
  final String value;
  const AddAction(this.icon, this.label, this.value);
}

/// 微信式加号面板的手机端基线选项：相册、拍摄
const List<AddAction> kImageActions = [
  AddAction(LucideIcons.image, '相册', 'gallery'),
  AddAction(LucideIcons.camera, '拍摄', 'camera'),
];

/// 答疑页加号面板的手机端基线选项：相册、拍摄、文档（PDF / Word / PPT / 文本等）
const List<AddAction> kAskAddActions = [
  AddAction(LucideIcons.image, '相册', 'gallery'),
  AddAction(LucideIcons.camera, '拍摄', 'camera'),
  AddAction(LucideIcons.fileText, '文档', 'doc'),
];

const AddAction _kPhoneUploadAction =
    AddAction(LucideIcons.smartphone, '手机联动', 'phone');

/// 根据电脑模式生成图片来源面板选项。
/// 电脑模式没有摄像头，隐藏「拍摄」，改由专门的「手机联动」扫码同步。
List<AddAction> imageAddActions(bool pcActive) => pcActive
    ? const [
        AddAction(LucideIcons.image, '相册', 'gallery'),
        _kPhoneUploadAction,
      ]
    : kImageActions;

/// 根据电脑模式生成答疑加号面板选项：相册、文档、手机联动（电脑模式）。
List<AddAction> askAddActions(bool pcActive) => pcActive
    ? const [
        AddAction(LucideIcons.image, '相册', 'gallery'),
        AddAction(LucideIcons.fileText, '文档', 'doc'),
        _kPhoneUploadAction,
      ]
    : kAskAddActions;

/// 微信式加号网格面板：每行 4 格，格子是圆角方块 + 居中图标 + 下方文字。
/// 既可以作为输入栏下方的内联面板使用，也可以放进底部弹层。
class AddGridPanel extends StatelessWidget {
  final List<AddAction> actions;
  final ValueChanged<String> onPick;
  final EdgeInsetsGeometry padding;
  final bool roundedTop;

  /// 底部弹层中的标题与副标题（内联面板不传，保持紧凑）
  final String? title;
  final String? subtitle;

  const AddGridPanel({
    Key? key,
    this.actions = kImageActions,
    required this.onPick,
    this.padding = const EdgeInsets.fromLTRB(12, 16, 12, 16),
    this.roundedTop = false,
    this.title,
    this.subtitle,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final dark = C.dark;
    final panelBg = dark ? const Color(0xFF1C1C1E) : const Color(0xFFF3F3F6);
    final cellBg = dark ? const Color(0xFF2C2C30) : const Color(0xFFFFFFFF);
    final cellBorder = dark ? null : Border.all(color: const Color(0x12000000));
    final iconColor = dark ? const Color(0xFFF4F4F6) : const Color(0xFF26262B);
    final labelColor = dark ? const Color(0xFFB3B3BB) : const Color(0xFF5B5B65);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: panelBg,
        borderRadius: roundedTop
            ? const BorderRadius.vertical(top: Radius.circular(18))
            : null,
      ),
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Text(
              title!,
              textAlign: TextAlign.center,
              style: ts(15, w: FontWeight.w700, color: iconColor),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: ts(12, color: labelColor, h: 1.4),
              ),
            ],
            const SizedBox(height: 16),
          ],
          LayoutBuilder(
            builder: (context, c) {
              final cellW = math.min(c.maxWidth / 4, 96.0);
              return Wrap(
                runSpacing: 16,
                children: [
                  for (final a in actions)
                    SizedBox(
                      width: cellW,
                      child: Semantics(
                        button: true,
                        label: a.label,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onPick(a.value),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 60,
                                height: 60,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: cellBg,
                                  borderRadius: BorderRadius.circular(16),
                                  border: cellBorder,
                                ),
                                child: Icon(a.icon, size: 27, color: iconColor),
                              ),
                              const SizedBox(height: 8),
                              Text(a.label, style: ts(12, color: labelColor)),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 以底部弹层形式展示微信式加号面板：返回 'camera' / 'gallery' / 'phone'，
/// 取消返回 null。手机端是「相册 / 拍摄」两格；电脑模式（开发者选项开启）
/// 隐藏「拍摄」，改为「相册 / 手机联动」，手机联动直接弹出二维码等待手机传图。
Future<String?> showImageSourceSheet(BuildContext context) {
  final wide = AppLayout.of(context).isWide;
  final app = AppScope.of(context);
  final actions = imageAddActions(app.pcActive);
  final title = app.pcActive ? '添加图片（电脑端）' : '添加图片';
  final subtitle = app.pcActive
      ? '手机联动扫码上传，或选择本地图片'
      : '选择拍摄或从相册上传';
  return trackModalRoute(
    Navigator.of(context, rootNavigator: true),
    showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x80000000),
      elevation: 0,
      isScrollControlled: true,
      constraints: wide ? const BoxConstraints(maxWidth: 480) : null,
      clipBehavior: wide ? Clip.antiAlias : null,
      // 底部弹层内部保持夹紧滚动，不使用全局的 iOS 回弹
      builder: (ctx) {
        final bottom = MediaQuery.of(ctx).padding.bottom;
        return ScrollConfiguration(
          behavior: const SheetScrollBehavior(),
          child: AddGridPanel(
            roundedTop: true,
            title: title,
            subtitle: subtitle,
            actions: actions,
            padding: EdgeInsets.fromLTRB(12, 22, 12, 18 + bottom),
            onPick: (v) => Navigator.of(ctx).pop(v),
          ),
        );
      },
    ),
  );
}

/// 弹出图片来源选择，选择后再执行 [onPicked]。
/// 电脑模式下选「手机联动」：直接弹出手机联动弹层，并把收到的图片回调给调用方。
Future<void> pickImageWithSheet(
  BuildContext context, {
  required Future<void> Function(String source) onPicked,
}) async {
  final source = await showImageSourceSheet(context);
  if (source == null) return;
  if (source == 'phone') {
    final app = AppScope.of(context);
    await app.openPhoneSync();
    return;
  }
  await onPicked(source);
}
