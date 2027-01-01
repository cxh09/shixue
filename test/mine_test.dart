import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/tabs/mine.dart';
import 'package:shixue_ai/widgets.dart';

void main() {
  testWidgets('我的页：学习档案区块与各行右侧说明已删除，入口仍可用', (WidgetTester tester) async {
    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('我的').last);
    await tester.pump(const Duration(milliseconds: 300));

    final mine = find.byType(MineTab);
    expect(mine, findsOneWidget);
    Finder inMine(String text) =>
        find.descendant(of: mine, matching: find.text(text));
    Finder inMineContaining(String text) =>
        find.descendant(of: mine, matching: find.textContaining(text));

    // 学习档案整块（标题、连续天数说明、去批改按钮）已删除
    expect(inMine('学习档案'), findsNothing);
    expect(inMine('去批改'), findsNothing);
    expect(inMineContaining('连续 '), findsNothing);
    expect(inMineContaining('已批改'), findsNothing);

    // 批改记录入口已从「我的」页移除
    expect(inMineContaining('批改记录'), findsNothing);
    expect(inMineContaining(' 条'), findsNothing);

    // 设置落地页把原「外观模式」「软件设置」合并为「外观选项」；设备检测已移除
    expect(inMine('外观选项'), findsOneWidget);
    expect(inMine('外观模式'), findsNothing);
    expect(inMine('软件设置'), findsNothing);
    // 模型接入入口已补回「我的」页
    expect(inMine('模型接入'), findsOneWidget);
    expect(inMine('储存空间'), findsOneWidget);
    expect(inMine('设备检测'), findsNothing);
    expect(inMine('关于软件'), findsOneWidget);

    // 优化后的引导与页脚文案（页脚在列表底部，先滚动到可见区域）
    expect(inMine('尚未接入 AI 模型'), findsOneWidget);
    expect(inMine('去接入'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('内容由 AI 生成，仅供学习参考'),
      300,
      scrollable: find
          .descendant(of: mine, matching: find.byType(Scrollable))
          .first,
    );
    expect(inMineContaining('内容由 AI 生成，仅供学习参考'), findsOneWidget);
    expect(inMineContaining('错题助教'), findsNothing);

    // 各行右侧的说明文字（模式、占用、能力等）已删除
    expect(inMine('大模型 API'), findsNothing);
    expect(inMineContaining('项能力'), findsNothing);
    expect(inMineContaining('本地 '), findsNothing);
    expect(inMineContaining(' · 蓝'), findsNothing);
  });

  testWidgets('个人资料：账号仅保留用户名与头像，不展示年级与学习目标', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('我的').last);
    await tester.pump(const Duration(milliseconds: 300));

    // 「我的」页提供模型接入入口：不再显示当前状态文案，点击进入设置页
    expect(find.byKey(const ValueKey('model-entry-row')), findsOneWidget);
    expect(find.text('模型接入'), findsOneWidget);
    expect(find.text('未配置 API'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('model-entry-row')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.sheet, 'settings');
    expect(find.text('API Base URL（兼容 OpenAI）'), findsOneWidget);
    app.closeSheet();
    await tester.pump(const Duration(milliseconds: 450));

    // 资料卡只展示头像与用户名，副标题（年级 · 高考）已移除
    expect(find.text('高三学习者'), findsOneWidget);
    expect(find.text('高'), findsOneWidget);
    expect(find.textContaining('2027 届'), findsNothing);
    expect(find.textContaining('高考'), findsNothing);

    // 资料页只有「用户名」一个输入项
    app.openSheet('profile');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('个人资料'), findsOneWidget);
    expect(find.byType(MInput), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('年级 / 身份'), findsNothing);
    expect(find.text('学习目标（选填）'), findsNothing);

    await tester.enterText(find.byType(MInput), '林同学');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('保存'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.profile.name, '林同学');
    expect(app.profile.avatarChar, '林');
    expect(app.profile.toJson()['name'], '林同学');
    app.dispose();
  });

  testWidgets('个人资料：点头像从相册选图，保存后写入 profile 并可在资料页移除', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    // 1x1 透明 PNG
    const pngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
    final dataUrl = 'data:image/png;base64,$pngBase64';
    var picked = 0;
    AppStore.debugPickImage = (source) async {
      picked++;
      return dataUrl;
    };
    addTearDown(() => AppStore.debugPickImage = null);

    final app = AppState();
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 200));

    app.openSheet('profile');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.text('头像'), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-avatar')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('profile-avatar')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(picked, 1);
    // 选图后只写入草稿，尚未保存前不生效
    expect(app.profileDraft.avatar, dataUrl);
    expect(app.profile.avatar, isEmpty);
    expect(find.byType(Image), findsWidgets);
    expect(find.text('移除头像'), findsOneWidget);

    await tester.tap(find.text('保存'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.profile.avatar, dataUrl);
    expect(app.profile.toJson()['avatar'], dataUrl);

    app.openSheet('profile');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.tap(find.byKey(const ValueKey('profile-avatar-clear')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.profileDraft.avatar, isEmpty);
    expect(find.text('移除头像'), findsNothing);

    await tester.tap(find.text('保存'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 450));
    expect(app.profile.avatar, isEmpty);
    app.dispose();
  });
}
