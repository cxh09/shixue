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
    final p = app.profile;
    final gradeLine = p.goal.isEmpty ? p.grade : '${p.grade} · ${p.goal}';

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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(18, w: FontWeight.w700, color: C.strong)),
                  const SizedBox(height: 3),
                  Text(gradeLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(12, color: C.text2)),
                ],
              ),
            ),
            Icon(LucideIcons.chevronRight, size: 20, color: C.text3),
          ],
        ),
      ),
    );

    final recordsCard = CardBox(
      padding: const EdgeInsets.all(16),
      onTap: () => app.openSheet('products'),
      ripple: true,
      child: Row(
        children: [
          Text('批改记录', style: ts(16, w: FontWeight.w600, color: C.text)),
          const SizedBox(width: 8),
          Text('${app.history.length} 条',
              style: ts(16, w: FontWeight.w700, color: C.strong)),
          const Spacer(),
          Icon(LucideIcons.chevronRight, size: 20, color: C.text3),
        ],
      ),
    );

    final settingsCard = CardBox(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          ListRow(
            icon: LucideIcons.keyboard,
            title: '输入法',
            value: app.settings.imeEnabled ? '内置 · 完整词库' : '系统键盘',
            trailing: LucideIcons.chevronsUpDown,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            rippleRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            key: const ValueKey('ime-source-row'),
            onTap: () async {
              final cur = app.settings.imeEnabled ? 'full' : 'system';
              final v = await showChoiceSheet(
                context,
                title: '输入法',
                options: const [
                  MapEntry('系统键盘', 'system'),
                  MapEntry('内置 · 完整词库', 'full'),
                ],
                value: cur,
                iconOf: (v) => v == 'system'
                    ? LucideIcons.smartphone
                    : LucideIcons.database,
              );
              if (v == null || v == cur) return;
              app.setImeEnabled(v == 'full');
            },
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Divider1(),
          ),
          ListRow(
            key: const ValueKey('ime-mode-row'),
            icon: LucideIcons.layoutGrid,
            title: '输入模式',
            value: app.settings.imeLayout == 't9' ? '九键' : '全拼',
            trailing: LucideIcons.chevronsUpDown,
            ripple: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            onTap: () async {
              final cur = app.settings.imeLayout == 't9' ? 't9' : 'qwerty';
              final v = await showChoiceSheet(
                context,
                title: '输入模式',
                options: const [
                  MapEntry('全拼', 'qwerty'),
                  MapEntry('九键', 't9'),
                ],
                value: cur,
                iconOf: (v) => v == 't9'
                    ? LucideIcons.grid3x3
                    : LucideIcons.layoutGrid,
              );
              if (v != null) app.setImeLayout(v);
            },
          ),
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

    // 内容列宽与「编辑资料」等设置页一致（kSheetMaxWidth = 720），左右留白对称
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
                    recordsCard,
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
