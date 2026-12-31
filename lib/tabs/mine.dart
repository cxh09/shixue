import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models.dart';
import '../responsive.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

String _themeLabel(String theme) => theme == 'light'
    ? '浅色'
    : theme == 'system'
    ? '跟随系统'
    : '深色';

class MineTab extends StatelessWidget {
  final AppState app;
  const MineTab(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // 订阅全局状态：位于当前激活 Tab 时随设置变化（输入法、主题等）刷新
    final app = AppScope.of(context);
    final p = app.profile;

    final profileCard = CardBox(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      onTap: () => app.openSheet('profile'),
      ripple: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            ProfileAvatar(avatar: p.avatar, initial: p.avatarChar, size: 46),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                p.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ts(18, w: FontWeight.w700, color: C.strong),
              ),
            ),
            Icon(LucideIcons.chevronRight, size: 20, color: C.text3),
          ],
        ),
      ),
    );

    final memoryCard = CardBox(
      padding: EdgeInsets.zero,
      child: ListRow(
        icon: LucideIcons.brain,
        title: '记忆',
        trailing: LucideIcons.chevronRight,
        ripple: true,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        rippleRadius: BorderRadius.circular(18),
        key: const ValueKey('memory-entry-row'),
        onTap: () => app.openSheet('memory'),
      ),
    );

    final settingsCard = CardBox(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          ListRow(
            key: const ValueKey('model-entry-row'),
            icon: LucideIcons.keyRound,
            title: '模型接入',
            value: app.settings.statusLabel,
            trailing: LucideIcons.chevronRight,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            rippleRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            onTap: () => app.openSheet('settings'),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Divider1(),
          ),
          ListRow(
            icon: LucideIcons.keyboard,
            title: '输入法',
            value: app.settings.imeEnabled ? '内置输入法' : '系统键盘',
            trailing: LucideIcons.chevronRight,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            key: const ValueKey('ime-source-row'),
            onTap: () => app.openSheet('ime'),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Divider1(),
          ),
          ListRow(
            key: const ValueKey('appearance-row'),
            icon: LucideIcons.palette,
            title: '外观选项',
            value:
                '${_themeLabel(app.settings.theme)} · ${fontScaleLabel(app.settings.fontScale)}',
            trailing: LucideIcons.chevronRight,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            onTap: app.openAppearance,
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Divider1(),
          ),
          ListRow(
            icon: LucideIcons.hardDrive,
            title: '数据备份',
            trailing: LucideIcons.chevronRight,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            rippleRadius: const BorderRadius.vertical(
              bottom: Radius.circular(18),
            ),
            onTap: () => app.openSheet('data'),
          ),
        ],
      ),
    );

    final aboutCard = CardBox(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          ListRow(
            key: const ValueKey('help-feedback-entry-row'),
            icon: LucideIcons.lifeBuoy,
            title: '帮助与反馈',
            trailing: LucideIcons.chevronRight,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            rippleRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            onTap: () => app.openSheet('help'),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Divider1(),
          ),
          ListRow(
            icon: LucideIcons.info,
            title: '关于软件',
            trailing: LucideIcons.chevronRight,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            rippleRadius: const BorderRadius.vertical(
              bottom: Radius.circular(18),
            ),
            onTap: () => app.openSheet('about'),
          ),
        ],
      ),
    );

    final footer = Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Text(
        '拾学 AI v$kAppVersion\n内容由 AI 生成，仅供学习参考',
        textAlign: TextAlign.center,
        style: ts(11, color: C.faint, h: 1.85),
      ),
    );

    // 内容列宽与「个人资料」等设置页一致（kSheetMaxWidth = 720），左右留白对称
    return MaxWidthFrame(
      maxWidth: kSheetMaxWidth,
      child: Column(
        children: [
          const SimpleHead('我的'),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                4,
                16,
                8 + BottomBarSpace.of(context),
              ),
              children: [
                if (app.needsSetup) SetupBanner(app),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    profileCard,
                    memoryCard,
                    settingsCard,
                    aboutCard,
                    footer,
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
