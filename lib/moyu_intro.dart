import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'html_view.dart';
import 'state.dart';

/// 小程序详情页（仿微信小程序名片落地页，支持浅色 / 深色模式）：
/// 点击 AI 回复中的「点击链接」先到这里，点「进入小程序」才打开云游二高三维校园。
///
/// 停留超过 [kMoyuPrewarmDelay] 后会在后台预加载小程序（用隐藏 WebView
/// 提前热身在线站点缓存），进入时明显更快；预加载全程静音且放在屏幕外，用户无感知。
class MoyuIntroPage extends StatefulWidget {
  final AppState app;
  const MoyuIntroPage(this.app, {Key? key}) : super(key: key);

  /// 停留多久后开始后台预加载
  static const Duration kMoyuPrewarmDelay = Duration(seconds: 3);

  @override
  State<MoyuIntroPage> createState() => _MoyuIntroPageState();
}

class _MoyuIntroPageState extends State<MoyuIntroPage> {
  Timer? _prewarmTimer;
  bool _prewarming = false;

  @override
  void initState() {
    super.initState();
    _prewarmTimer = Timer(MoyuIntroPage.kMoyuPrewarmDelay, _startPrewarm);
  }

  @override
  void dispose() {
    _prewarmTimer?.cancel();
    super.dispose();
  }

  /// 后台预加载：用隐藏 WebView 提前热身在线站点缓存
  void _startPrewarm() {
    if (!mounted || _prewarming) return;
    _prewarming = true;
    if (mounted) setState(() {});
    // 不等待：预加载失败也不影响用户手动进入
    prewarmMoyuView();
  }

  void _onPrewarmDone() {
    if (!mounted) return;
    setState(() => _prewarming = false);
  }

  void _enterMoyu() {
    // 进入前结束预热，避免与正式的小程序 WebView 同时占用大模型资源
    _prewarmTimer?.cancel();
    if (_prewarming) setState(() => _prewarming = false);
    widget.app.openSheet('moyu');
  }

  static const String _introText =
      '欢迎使用云游二高！本小程序基于深圳市第二高级中学南山本部打造三维校园漫游：'
      '从东校门刷闸机入校，漫步三实广场、采光大厅与图书馆，自由探索教学楼、创客中心、'
      '艺术基地、宿舍与食堂。支持触屏漫游、校园地标快速传送、地标实景照片查看、'
      '抢食堂大赛等丰富玩法，带你随时随地云游校园。';

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final dark = app.isDark;
    final bgColor = dark ? const Color(0xFF141415) : const Color(0xFFF7F7F8);
    final titleColor = dark ? Colors.white : const Color(0xFF111113);
    final devColor = dark ? const Color(0xFFA0A0A6) : const Color(0xFF77777F);
    final introColor = dark ? const Color(0xFFD8D8DE) : const Color(0xFF333338);

    return Material(
      key: const ValueKey('moyu-intro-page'),
      color: bgColor,
      child: SafeArea(
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 52,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: InkWell(
                      key: const ValueKey('moyu-intro-back'),
                      onTap: app.goBack,
                      child: SizedBox(
                        width: 52,
                        height: 52,
                        child: Icon(
                          LucideIcons.chevronLeft,
                          size: 30,
                          color: titleColor,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              width: 88,
                              height: 88,
                              padding: const EdgeInsets.all(9),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: dark
                                      ? Colors.transparent
                                      : const Color(0x14000000),
                                ),
                              ),
                              child: ClipOval(
                                child: Image.asset(
                                  'assets/moyu_emblem.png',
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => Container(
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF1455A8),
                                      shape: BoxShape.circle,
                                    ),
                                    alignment: Alignment.center,
                                    child: const Text(
                                      '云',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 30,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 18),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '云游二高',
                                    style: TextStyle(
                                      fontSize: 23,
                                      fontWeight: FontWeight.w600,
                                      color: titleColor,
                                      height: 1.25,
                                    ),
                                  ),
                                  const SizedBox(height: 9),
                                  Text(
                                    '汤镕彰@二高创客',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      color: devColor,
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 26),
                        Text(
                          _introText,
                          style: TextStyle(
                            fontSize: 15.5,
                            height: 1.62,
                            color: introColor,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        const SizedBox(height: 34),
                        Material(
                          color: const Color(0xFF07C160),
                          borderRadius: BorderRadius.circular(8),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const ValueKey('moyu-intro-enter'),
                            onTap: _enterMoyu,
                            child: const SizedBox(
                              height: 50,
                              child: Center(
                                child: Text(
                                  '进入小程序',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            // 预热用的隐藏 WebView：放在屏幕外加载小程序入口页，提前热身缓存，
            // 加载完成即自动卸载并移除，界面完全看不到。
            if (_prewarming)
              Positioned(
                left: -80,
                top: -80,
                width: 8,
                height: 8,
                child: buildMoyuPrewarmView(onDone: _onPrewarmDone),
              ),
          ],
        ),
      ),
    );
  }
}
