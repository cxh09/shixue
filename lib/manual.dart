import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'state.dart';
import 'theme.dart';
import 'widgets.dart';

/// 说明书中的一小节
class ManualSection {
  final String title;
  final String body;
  final List<String> bullets;
  const ManualSection(this.title, this.body, {this.bullets = const []});
}

/// 说明书章节
class ManualChapter {
  final String id;
  final String title;
  final IconData icon;
  final List<ManualSection> sections;
  const ManualChapter({
    required this.id,
    required this.title,
    required this.icon,
    required this.sections,
  });
}

/// 拾学 AI 使用说明（按实际功能整理）
const List<ManualChapter> kManualChapters = [
  ManualChapter(
    id: 'start',
    title: '快速开始',
    icon: LucideIcons.play,
    sections: [
      ManualSection(
        '第一次使用：接入 AI 模型',
        '答疑、批改与每日三题都依赖大模型接口。打开「我的 → 模型接入」，填写 OpenAI 兼容接口后保存即可。',
        bullets: [
          '接口地址：如 https://api.deepseek.com/v1（需为 OpenAI 兼容格式）。',
          'API Key：仅保存在本机，导出备份时不会包含。',
          '模型名称 / 视觉模型：视觉模型用于看图讲题与批改，可留空使用主模型。',
          '保存前可点击测试连接确认配置无误；未接入时无法发起 AI 请求。',
          '如需离线体验，可在「我的 → 关于软件 → 版本号」连点开启开发者选项，再打开「演示模式」使用本地示例数据。',
        ],
      ),
      ManualSection(
        '界面导航',
        '应用底部有四个标签：答疑、每日、应用、我的；平板横屏会自动切换为左侧导航栏。',
        bullets: [
          '左上角按钮可打开侧边栏：管理历史会话、进入扫一扫、切换深浅色。',
          '「我的」集中管理个人资料、记忆、模型接入、输入法、外观选项、储存空间与帮助反馈。',
          '电脑模式下，侧边栏底部会额外出现「手机联动」入口。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'ask',
    title: '答疑',
    icon: LucideIcons.messageCircle,
    sections: [
      ManualSection(
        '提问与上传资料',
        '在答疑页输入框直接输入问题并发送；也可以点加号面板添加图片或文档，让 AI 结合资料讲解。',
        bullets: [
          '图片：手机端支持拍摄与相册；电脑模式改用「手机联动」扫码传图。',
          '文档：支持 PDF、Word、PPT、文本等常见格式，解析后作为本轮上下文。',
          '语音：设备支持语音识别时可点麦克风说话输入。',
          '回答流式输出中可随时点击停止；模型未回复时可检查网络与模型接入配置。',
        ],
      ),
      ManualSection(
        '多会话管理',
        '每次新提问会自动保存为独立会话，侧边栏可查看全部历史会话。',
        bullets: ['支持新建会话、切换会话、长按重命名与删除不需要的会话；历史会话全部保留，不自动清理。'],
      ),
      ManualSection(
        '讲题工具与交互演示',
        'AI 在回答中会按需调用工具：函数图像、HTML 交互演示、卡片等，帮助把抽象知识讲直观。',
        bullets: [
          '函数图像：讲解函数、方程、不等式与导数时自动绘制曲线与关键点。',
          '交互演示：点开可运行完整网页演示，右上角星标可收藏到「应用 → 演示收藏」，之后随时再次运行。',
          '局域网分享：在支持的页面可把演示挂到本机临时服务并展示二维码，同 WiFi 扫码即可在浏览器查看。',
          '批改报告卡：在回答中生成摘要卡，点击可进入完整批改报告。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'correct',
    title: '批改',
    icon: LucideIcons.clipboardList,
    sections: [
      ManualSection(
        '单题批改',
        '在「应用 → 单题批改」上传一道题与你的作答，获得分数、错因和针对性讲题。',
        bullets: [
          '支持拍照 / 相册 / 文档上传题目与作答，也可以直接输入文字。',
          '上传评分细则或参考答案：按细则逐项给分并显示得分率。',
          '没有评分细则时只给「全对 / 半对 / 全错」三档判定，不编造分数与失分。',
        ],
      ),
      ManualSection(
        '整卷批改',
        '在「应用 → 整卷批改」上传多题试卷，AI 汇总总分、失分与逐题错因。',
        bullets: [
          '提供整卷统计与逐题报告，可切换查看每道题。',
          '支持把错题批量存入错题本，方便后续复盘。',
          '全部答对的题不会生成错误标注、错因分析与建议。',
        ],
      ),
      ManualSection(
        '批改报告与讲题',
        '聊天中先显示批改摘要卡，点击进入完整报告页。',
        bullets: [
          '报告包含判定 / 分数、错误标注、错因分析、提分建议与相似题。',
          '报告底部可「存入错题本」，也可以继续追问让 AI 逐步讲题。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'daily',
    title: '每日与错题本',
    icon: LucideIcons.alarmClock,
    sections: [
      ManualSection(
        '每日三题',
        '「每日」页每天提供 3 道练习题：已接入模型时由 AI 生成，否则按记忆记录从本地题库挑选。',
        bullets: [
          '点「换一批」可刷新当前题目（会排除刚才出现过的题）。',
          '顶部展示连续学习天数与待复习数量，点击待复习可进入记忆。',
          '做错或标记掌握后，AI 会据此更新你的薄弱知识点。',
        ],
      ),
      ManualSection(
        '错题本',
        '「每日」页右上角的错题本入口显示已存错题数量，汇总各次批改中保存的错题。',
        bullets: ['可查看错题原文、错因分析与相关知识点，随时回顾或重做。', '长期不用的错题可在「储存空间 → 错题本」中单独清除。'],
      ),
    ],
  ),
  ManualChapter(
    id: 'memory',
    title: '记忆',
    icon: LucideIcons.brain,
    sections: [
      ManualSection(
        '查看与管理记忆',
        '进入「我的 → 记忆」，可以查看个人描述、学习概况与 AI 记录的长期记忆。',
        bullets: [
          '个人描述：你是什么样的人、希望 AI 怎样讲解，每次请求都会参考。',
          '薄弱点信息：AI 在答疑与讲题中自行补充的知识薄弱点、偏好与备注。',
          '所有条目都可以手动编辑或删除，删除后后续对话不再引用。',
        ],
      ),
      ManualSection(
        '记忆如何起作用',
        'AI 会在批改与答疑过程中通过记忆工具补充、更新薄弱点与偏好，并在每日出题时参考这些记录。',
        bullets: [
          '每次记忆变动都可在记忆页核对，不会悄悄修改不可见。',
          '清除「学习记忆」会同时清空薄弱点、AI 记忆笔记与个人描述，操作不可恢复。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'apps',
    title: '应用与演示收藏',
    icon: LucideIcons.layoutGrid,
    sections: [
      ManualSection(
        '应用页',
        '「应用」页顶部是批改入口（单题批改 / 整卷批改），下方是收藏的 HTML 交互演示。',
        bullets: [
          '点击「单题批改」或「整卷批改」直接进入对应输入页。',
          '演示收藏展示 AI 生成的交互演示，点击即可再次打开运行。',
          '可移除不再需要的收藏；收藏数量上限可在储存空间调整。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'ime',
    title: '输入法与外观',
    icon: LucideIcons.keyboard,
    sections: [
      ManualSection(
        '输入法',
        '进入「我的 → 输入法」可开启应用内置拼音键盘，关闭后恢复系统键盘。',
        bullets: [
          '支持 26 键与九键两种中文键位。',
          '内置词库随应用打包在本地，不联网即可输入。',
          '开启后全 App 输入框都会切换为内置输入法。',
        ],
      ),
      ManualSection(
        '外观选项',
        '「我的 → 外观选项」可调整主题、外观效果（纯透明遮罩 / 毛玻璃效果）、字号与字体等显示偏好。',
        bullets: [
          '主题支持浅色、深色与跟随系统。',
          '字号提供多档倍率，可放大阅读更轻松。',
          '可开关随应用打包的 HarmonyOS Sans SC 内置字体，关闭后使用系统字体。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'device',
    title: '设备类型与手机联动',
    icon: LucideIcons.monitorSmartphone,
    sections: [
      ManualSection(
        '设备类型（电脑模式）',
        '在「我的 → 帮助与反馈 → 设备类型」中打开「电脑模式」开关，应用会按电脑端方式运行。',
        bullets: [
          '开启后：加号面板隐藏「拍摄」，图片 / 文档改为本地文件选择，并提供「手机联动」扫码入口。',
          '开启电脑模式即默认开启手机联动服务，侧边栏底部会出现「手机联动」入口，方便用手机给电脑传文字、图片、文档。',
          '关闭后恢复手机端行为；该设置会被保留，下次启动继续生效。',
        ],
      ),
      ManualSection(
        '手机联动',
        '打开电脑模式后手机联动服务自动常驻开启，手机与电脑连接同一 WiFi，扫码打开网页即可直接传输内容。',
        bullets: [
          '手机端可直接输入文字、选择图片或文档，发送后立即同步到电脑端，无需再选择是否同步。',
          '关闭二维码窗口不会断开连接，手机端可继续发送；只有关闭电脑模式或退出应用时服务才会停止。',
          '多网卡环境下可在二维码弹层切换局域网地址，手机重新扫码即可。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'model',
    title: '模型与费用',
    icon: LucideIcons.keyRound,
    sections: [
      ManualSection(
        '模型接入设置',
        '「我的 → 模型接入」中可配置接口地址、API Key、模型名称、视觉模型与联网搜索等能力。',
        bullets: [
          '视觉模型用于识别图片题目；未单独填写时按主模型处理。',
          '深度思考开关：对支持的模型开启思考模式并展示思考过程。',
          '保存后会立即生效；编辑过程中返回不会改动原设置。',
        ],
      ),
      ManualSection(
        '费用估算与日志',
        '每条 AI 回复的操作栏会显示本次预估费用，仅用于本地估算，不产生实际扣费。',
        bullets: [
          'Token 单价留空时按 DeepSeek 官方价与时段自动估算，也可在模型接入页填写自定义单价。',
          '「我的 → 关于软件」中连点版本号可开启开发者选项，查看请求日志、消息调试、性能监控浮窗等。',
          '开发者选项中的「电脑模式」与「设备类型」页里的是同一个开关。',
          '开发者选项还提供「强制横屏」「强制竖屏」（默认关闭、跟随传感器旋转；两者互斥，开启任一项会自动关闭另一项，词典笔等设备可按需要锁定方向）与「性能模式」（默认开启，关闭毛玻璃高斯模糊等重特效，提升低端设备流畅度），均可随时开关并保留设置。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'storage',
    title: '储存空间与备份',
    icon: LucideIcons.hardDrive,
    sections: [
      ManualSection(
        '储存空间',
        '「我的 → 储存空间」展示应用在本机保存的全部数据及分区占用。',
        bullets: [
          '顶部显示总占用与「全部清除」按钮（需再点一次确认，不可恢复）。',
          '分区包含：批改记录、答疑会话、演示收藏、错题本、学习记忆、个人资料、设置与偏好、每日一题与其他。',
          '每个分区都有独立「清除」按钮（同样需要二次确认），只清该分区不影响其他数据。',
          '所有记录均不设条数上限，全部保留；仅在本地存储接近上限时才会清理最旧图片以腾出空间。',
        ],
      ),
      ManualSection(
        '数据备份',
        '换机或重装前建议先备份。备份包含头像、批改截图、会话图片与 HTML 演示源码，不包含 API Key。',
        bullets: [
          '二维码导出备份：本机展示二维码，另一台设备连接同一 WiFi 后扫码接收完整备份（传输时自动压缩）；对方扫码打不开可换一个网卡地址再扫。',
          '扫码导入备份：打开相机扫描对方的导出二维码，或从相册选择二维码图片识别（原图识别，不压缩）；也可粘贴对方显示的备份链接。',
          '蓝牙分享备份（Android）：两台手机先在系统蓝牙中配对；接收方点「接收备份」等待，发送方点「发送备份」并在已配对设备中选择对方即可互传完整备份。',
          '文件导入导出（备用）：导出前可选择是否包含图片、是否包含演示源码；导出为 zip 包（内含备份 JSON），导入兼容旧版 JSON。',
          '导入规则：新机（本机无数据）整体恢复；本机已有数据时默认「合并」——本机设置、资料、API Key 保持不变，只追加备份里新增的记录。需要整体覆盖时使用「覆盖恢复」（会自动先把本机数据另存一份自动备份）。',
          '自动备份：覆盖导入或「全部清除」前会自动把当前数据存到应用私有目录（最多 8 份）；本地数据损坏时启动会尝试自动恢复，也可在储存空间页手动立即备份 / 恢复最近自动备份。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'scan',
    title: '扫一扫与分享',
    icon: LucideIcons.scanLine,
    sections: [
      ManualSection(
        '扫一扫',
        '侧边栏顶部的扫码图标可进入扫一扫，识别网址、WiFi、名片与普通文本。',
        bullets: [
          '识别结果以卡片展示，可复制内容或直接打开网址链接。',
          '支持从相册选择图片识别二维码；最近 12 条识别记录会保留在本地。',
          '切换后台时会自动释放相机，返回后恢复。',
        ],
      ),
      ManualSection(
        '分享与长图',
        '答疑与批改页面支持把内容分享出去或生成分享长图。',
        bullets: [
          '可在分享面板选择生成图片，把对话或批改报告保存为长图。',
          '多题海报会逐张渲染网页卡片，题数多时请耐心等待完成，期间不要退出页面。',
        ],
      ),
    ],
  ),
  ManualChapter(
    id: 'help',
    title: '帮助与反馈',
    icon: LucideIcons.lifeBuoy,
    sections: [
      ManualSection(
        '帮助与反馈页',
        '「我的 → 帮助与反馈」聚合了常用设置入口、常见问题搜索与反馈建议。',
        bullets: [
          '自助服务：模型接入、记忆管理、储存空间、外观设置、输入法、设备类型、反馈与建议、使用说明。',
          '常见问题：支持搜索，分类包括猜你想问、批改、记忆、模型、分享；点击问题展开答案。',
        ],
      ),
      ManualSection(
        '反馈与建议',
        '点「反馈与建议」进入独立页面：选择快捷标签、填写文字描述、最多添加 6 张图片后提交。',
        bullets: ['提交后会展示感谢状态，可点「再写一条」继续反馈。', '如遇到问题，建议写明操作步骤与现象，并附上截图。'],
      ),
    ],
  ),
];

/// 「使用说明」页面：顶部章节导航 + 下方章节正文
class ManualSheet extends StatefulWidget {
  final AppState app;
  const ManualSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<ManualSheet> createState() => _ManualSheetState();
}

class _ManualSheetState extends State<ManualSheet> {
  final ScrollController _scroll = ScrollController();
  late final List<GlobalKey> _keys = List.generate(
    kManualChapters.length,
    (_) => GlobalKey(),
  );
  String _active = kManualChapters.first.id;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _jumpTo(int i) {
    setState(() => _active = kManualChapters[i].id);
    final ctx = _keys[i].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
        alignment: 0.0,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部章节跳转
        SizedBox(
          height: 46,
          child: ListView.separated(
            key: const ValueKey('manual-chapter-bar'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: kManualChapters.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final c = kManualChapters[i];
              final on = c.id == _active;
              return Center(
                child: GestureDetector(
                  key: ValueKey('manual-chapter-${c.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _jumpTo(i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: on ? accent.a(0.14) : C.fill,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: on
                            ? accent.hex.withOpacity(0.55)
                            : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          c.icon,
                          size: 14,
                          color: on ? accent.hex : C.text3,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          c.title,
                          style: ts(
                            12.5,
                            w: on ? FontWeight.w700 : FontWeight.w500,
                            color: on ? accent.hex : C.text2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Divider1(),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('manual-list'),
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < kManualChapters.length; i++)
                  Column(
                    key: _keys[i],
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(2, 10, 2, 10),
                        child: Row(
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: accent.a(0.12),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                kManualChapters[i].icon,
                                size: 16,
                                color: accent.hex,
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                '${i + 1}. ${kManualChapters[i].title}',
                                style: ts(
                                  16.5,
                                  w: FontWeight.w800,
                                  color: C.strong,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      for (final s in kManualChapters[i].sections)
                        CardBox(
                          padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.title,
                                style: ts(
                                  14,
                                  w: FontWeight.w700,
                                  color: C.body,
                                ),
                              ),
                              if (s.body.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  s.body,
                                  style: ts(12.5, color: C.text2, h: 1.65),
                                ),
                              ],
                              if (s.bullets.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                for (final b in s.bullets)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 6,
                                          ),
                                          child: Container(
                                            width: 4,
                                            height: 4,
                                            decoration: BoxDecoration(
                                              color: accent.hex,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            b,
                                            style: ts(
                                              12.5,
                                              color: C.text2,
                                              h: 1.65,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
