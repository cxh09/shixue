import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../html_runner.dart';
import '../models.dart';
import '../responsive.dart';
import '../state.dart';
import '../theme.dart';
import '../widgets.dart';

/// 应用 Tab：批改入口（单题 / 整卷）与收藏的 HTML 交互演示。
class AppsTab extends StatelessWidget {
  const AppsTab({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // 依赖 AppScope：收藏 / 移除演示后自动刷新列表
    final app = AppScope.of(context);
    final favs = app.htmlFavs;
    final topPad = statusBarInset(context);
    // 内容铺满全屏（可滚动到状态栏背后），顶栏胶囊悬浮在状态栏下方；
    // 列表用上内边距让出状态栏 + 胶囊区。
    return MaxWidthFrame(
      maxWidth: kPageMaxWidth,
      child: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                16,
                topPad + kTabTopBarHeight + 4,
                16,
                20 + BottomBarSpace.of(context),
              ),
              children: [
                _section('批改', '上传题目与作答，获取分数、错因与讲题'),
                _entry(
                  key: const ValueKey('app-single'),
                  icon: LucideIcons.fileText,
                  colors: const [Color(0xFF8062FF), Color(0xFF5A3FE0)],
                  title: '单题批改',
                  sub: '分数 · 错因 · 相似题',
                  onTap: () => app.goCorrect('single'),
                ),
                _entry(
                  key: const ValueKey('app-exam'),
                  icon: LucideIcons.clipboardList,
                  colors: const [Color(0xFF538FFF), Color(0xFF2C63DB)],
                  title: '整卷批改',
                  sub: '总分 · 小题 · 错因一览',
                  onTap: () => app.goCorrect('exam'),
                ),
                const SizedBox(height: 10),
                _section('演示收藏', '${favs.length} 个 · 点击即可再次运行'),
                if (favs.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 22,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: C.fill,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        Icon(LucideIcons.star, size: 24, color: C.text3),
                        const SizedBox(height: 8),
                        Text(
                          '还没有收藏的演示\n运行 HTML 演示时点击右上角星标即可收藏',
                          textAlign: TextAlign.center,
                          style: ts(12.5, color: C.text3, h: 1.7),
                        ),
                      ],
                    ),
                  )
                else
                  for (final f in favs) _favTile(context, app, f),
              ],
            ),
          ),
          Positioned(
            top: topPad,
            left: 0,
            right: 0,
            child: const TabTopBar(key: ValueKey('apps-top-bar'), title: '应用'),
          ),
        ],
      ),
    );
  }

  Widget _section(String title, String sub) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            title,
            style: ts(15, w: FontWeight.w700, color: C.strong),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ts(11.5, color: C.text3),
            ),
          ),
        ],
      ),
    );
  }

  Widget _entry({
    required Key key,
    required IconData icon,
    required List<Color> colors,
    required String title,
    required String sub,
    required VoidCallback onTap,
  }) {
    return RippleTap(
      key: key,
      onTap: onTap,
      margin: const EdgeInsets.only(bottom: 10),
      borderRadius: BorderRadius.circular(18),
      color: C.card,
      side: BorderSide(color: C.lineSoft),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
            ),
            child: Icon(icon, size: 22, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: ts(15.5, w: FontWeight.w600, color: C.text),
                ),
                const SizedBox(height: 3),
                Text(sub, style: ts(12, color: C.text2)),
              ],
            ),
          ),
          Icon(LucideIcons.chevronRight, size: 18, color: C.text3),
        ],
      ),
    );
  }

  Widget _favTile(BuildContext context, AppState app, HtmlFavorite f) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        key: ValueKey('app-fav-${f.id}'),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: BoxDecoration(
          color: C.fill,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: C.lineSoft),
        ),
        child: Row(
          children: [
            Expanded(
              child: RippleTap(
                key: ValueKey('app-fav-run-${f.id}'),
                onTap: () =>
                    showHtmlRunner(context, f.html, title: f.title, app: app),
                borderRadius: BorderRadius.circular(12),
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF14D7A1), Color(0xFF079E78)],
                        ),
                      ),
                      child: const Icon(
                        LucideIcons.globe,
                        size: 17,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            f.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ts(14, w: FontWeight.w600, color: C.text),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '收藏于 ${app.fmtTime(f.createdAt)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ts(11, color: C.text2),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Semantics(
              button: true,
              label: '移除收藏 ${f.title}',
              child: GestureDetector(
                key: ValueKey('app-fav-del-${f.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  final ok = await showAppConfirm(
                    context,
                    title: '移除收藏？',
                    message: '「${f.title}」将从演示收藏中移除，之后需要重新生成才能再次收藏。',
                    confirmLabel: '移除',
                  );
                  if (ok) app.removeHtmlFav(f.id);
                },
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Icon(LucideIcons.trash2, size: 17, color: C.text3),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
