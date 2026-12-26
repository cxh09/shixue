import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models.dart';
import '../responsive.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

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
            Container(
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration:
                  BoxDecoration(color: app.accent.hex, shape: BoxShape.circle),
              child: Text(
                p.avatarChar,
                style: ts(19, w: FontWeight.w700, color: Colors.white)
                    .copyWith(fontFamily: 'serif'),
              ),
            ),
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

    final settingsCard = CardBox(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          ListRow(
            icon: LucideIcons.keyboard,
            title: '输入法',
            value: app.settings.imeEnabled ? '内置输入法' : '系统键盘',
            trailing: LucideIcons.chevronsUpDown,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            rippleRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            key: const ValueKey('ime-source-row'),
            onTap: () async {
              final cur = app.settings.imeEnabled ? 'builtin' : 'system';
              final v = await showChoiceSheet(
                context,
                title: '输入法',
                subtitle: '选择系统键盘或内置输入法',
                options: const [
                  MapEntry('系统键盘', 'system'),
                  MapEntry('内置输入法', 'builtin'),
                ],
                value: cur,
                iconOf: (v) => v == 'system'
                    ? LucideIcons.smartphone
                    : LucideIcons.keyboard,
              );
              if (v == null || v == cur) return;
              app.setImeEnabled(v == 'builtin');
            },
          ),
          // 系统键盘模式下不显示「输入模式」，仅使用内置输入法时才出现
          if (app.settings.imeEnabled) ...[
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Divider1(),
            ),
            ListRow(
              icon: app.settings.imeLayout == 't9'
                  ? LucideIcons.grid3x3
                  : LucideIcons.keyboard,
              title: '输入模式',
              value: app.settings.imeLayout == 't9' ? '九键' : '全拼',
              trailing: LucideIcons.chevronsUpDown,
              ripple: true,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              key: const ValueKey('ime-mode-row'),
              onTap: () async {
                final cur = app.settings.imeLayout == 't9' ? 't9' : 'qwerty';
                final v = await showChoiceSheet(
                  context,
                  title: '输入模式',
                  subtitle: '选择内置输入法的键位布局',
                  options: const [
                    MapEntry('全拼', 'qwerty'),
                    MapEntry('九键', 't9'),
                  ],
                  value: cur,
                  iconOf: (v) => v == 't9'
                      ? LucideIcons.grid3x3
                      : LucideIcons.keyboard,
                );
                if (v == null || v == cur) return;
                app.setImeLayout(v);
              },
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Divider1(),
          ),
          ListRow(
            icon: app.settings.theme == 'light'
                ? LucideIcons.sun
                : app.settings.theme == 'system'
                    ? LucideIcons.monitor
                    : LucideIcons.moon,
            title: '外观模式',
            value: app.settings.theme == 'light'
                ? '浅色'
                : app.settings.theme == 'system'
                    ? '跟随系统'
                    : '深色',
            trailing: LucideIcons.chevronsUpDown,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            onTap: () async {
              final v = await showChoiceSheet(
                context,
                title: '外观模式',
                previewOf: (v) => ThemePreview(v, accent: app.accent),
                options: const [
                  MapEntry('跟随系统', 'system'),
                  MapEntry('浅色', 'light'),
                  MapEntry('深色', 'dark'),
                ],
                value: app.settings.theme,
                iconOf: (v) => v == 'dark'
                    ? LucideIcons.moon
                    : v == 'system'
                        ? LucideIcons.monitor
                        : LucideIcons.sun,
              );
              if (v != null) app.setTheme(v);
            },
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Divider1(),
          ),
          ListRow(
            icon: LucideIcons.slidersHorizontal,
            title: '模型接入',
            trailing: LucideIcons.chevronRight,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            onTap: app.openSettings,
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
            rippleRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
            onTap: () => app.openSheet('data'),
          ),
        ],
      ),
    );

    final aboutCard = CardBox(
      padding: EdgeInsets.zero,
      child: ListRow(
        icon: LucideIcons.info,
        title: '关于软件',
        trailing: LucideIcons.chevronRight,
        ripple: true,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        rippleRadius: BorderRadius.circular(18),
        onTap: () => app.openSheet('about'),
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
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              children: [
                if (app.needsSetup) SetupBanner(app),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    profileCard,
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
