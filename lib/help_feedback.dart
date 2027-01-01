import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'state.dart';
import 'theme.dart';
import 'widgets.dart';

/// 常见问题条目：分类展示，点击展开答案
class HelpFaq {
  final String q;
  final String a;
  const HelpFaq(this.q, this.a);
}

const List<String> kHelpCategories = ['猜你想问', '批改', '记忆', '模型', '分享'];

const Map<String, List<HelpFaq>> kHelpFaqs = {
  '猜你想问': [
    HelpFaq(
      '怎么接入 AI 模型？',
      '进入「我的 → 模型接入」，填写接口地址、API Key 与模型名称后保存即可。支持 OpenAI 兼容接口；未接入时答疑和批改无法发起请求。',
    ),
    HelpFaq(
      '没有评分细则时为什么只显示全对 / 半对 / 全错？',
      '没有评分细则时不做精确估分，只给「全对 / 半对 / 全错」三档判定；上传了评分细则或参考答案后，才会按细则逐项给分并显示得分率。',
    ),
    HelpFaq(
      '批改报告在哪里查看？',
      '聊天里生成的是批改摘要卡，点击卡片进入完整报告页，可查看错误标注、错因分析、提分建议，并把错题存入错题本。全对时不会生成错误标注与建议。',
    ),
    HelpFaq(
      '分享长图卡住了怎么办？',
      '多题海报需要逐张渲染网页卡片，题数多时请耐心等待「正在把网页卡片渲染进图片…」完成；建议更新到最新版本后重试。',
    ),
  ],
  '批改': [
    HelpFaq(
      '单题批改和整卷批改有什么区别？',
      '单题批改用于一道题的逐步骤诊断与追问辅导；整卷批改用于多题试卷，汇总总分、失分与逐题错因，支持整卷统计与批量存入错题本。',
    ),
    HelpFaq(
      '怎么把错题存入错题本？',
      '在完整批改报告页底部点「存入错题本」即可；已全部答对的题不显示该按钮。存入后可在「应用 → 错题本」查看和重做。',
    ),
    HelpFaq(
      '批改时提示「上传内容无法识别」？',
      '请重新拍摄或上传清晰、完整的题目，尽量保持光线充足、题干与选项都在画面内，避免缺角或严重倾斜后再次批改。',
    ),
    HelpFaq(
      '批改报告里没有错因分析，是出错了？',
      '不是。全部答对且无扣分时，错误标注、错因分析与提分建议会全部留空，只保留判定、评语和知识点，不会为了凑格式编造问题。',
    ),
  ],
  '记忆': [
    HelpFaq(
      'AI 为什么知道我的薄弱点？',
      '「记忆」中保存了你的个人描述、学习情况和 AI 记录的知识薄弱点，用作批改与答疑的背景；你可以在「我的 → 记忆」里查看与修改。',
    ),
    HelpFaq(
      '怎么让 AI 忘掉某些内容？',
      '进入「我的 → 记忆」，删除对应的记忆条目或个人描述即可；清空后后续对话不再引用这些内容。',
    ),
    HelpFaq(
      '记忆会自动修改吗？',
      'AI 在答疑和批改中可通过记忆工具补充、更新薄弱点与偏好，所有变动都会显示在「记忆」页，你可以随时编辑或删除。',
    ),
  ],
  '模型': [
    HelpFaq(
      '请求失败或一直转圈？',
      '先检查网络与「我的 → 模型接入」中的接口地址、API Key、模型名称是否正确；可在「关于软件 → 版本号」连点开启开发者选项后查看请求日志定位错误。',
    ),
    HelpFaq(
      '怎么查看 Token 单价？',
      '每条 AI 回复的操作栏右侧会显示预估费用：单价留空时按 DeepSeek 官方价与高峰/空闲时段自动估算，也可在「我的 → 模型接入 → Token 单价」填写自定义单价覆盖；仅用于本地估算。',
    ),
    HelpFaq(
      '换模型后之前的记录还在吗？',
      '在。历史对话、批改记录、错题本与记忆都保存在本机，切换模型不会清空数据；重要内容建议定期用「储存空间 → 数据备份」导出。',
    ),
  ],
  '分享': [
    HelpFaq(
      '怎么生成分享图片？',
      '在答疑或批改页点击分享，选择生成图片，即可把对话或报告导成长图保存到相册。',
    ),
    HelpFaq(
      '网页演示卡片渲染很慢？',
      '含交互网页的对话需要把每张卡片离屏渲染成图片，卡片多时需要等待一段时间；期间请勿立刻退出页面。',
    ),
    HelpFaq(
      '导出的图片被截断或模糊？',
      '长图会分片截取再拼接，避免超出手机纹理上限。若仍异常，请先清除缓存、重启应用后重试，并在反馈里附上机型与截图。',
    ),
  ],
};

/// 「帮助与反馈」页面：自助服务 + 搜索 / 分类常见问题 + 本地反馈记录
class HelpFeedbackSheet extends StatefulWidget {
  final AppState app;
  const HelpFeedbackSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<HelpFeedbackSheet> createState() => _HelpFeedbackSheetState();
}

class _HelpFeedbackSheetState extends State<HelpFeedbackSheet> {
  final TextEditingController _search = ImeTextController();
  String _category = kHelpCategories.first;
  int? _expanded;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<HelpFaq> get _faqs {
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      final all = <HelpFaq>[];
      for (final c in kHelpCategories) {
        for (final f in kHelpFaqs[c] ?? const <HelpFaq>[]) {
          if (f.q.toLowerCase().contains(q) || f.a.toLowerCase().contains(q)) {
            all.add(f);
          }
        }
      }
      return all;
    }
    return kHelpFaqs[_category] ?? const <HelpFaq>[];
  }

  void _onSelfAction(String key, AppState app) {
    switch (key) {
      case 'settings':
        app.openSheet('settings');
      case 'memory':
        app.openSheet('memory');
      case 'data':
        app.openSheet('data');
      case 'appearance':
        app.openAppearance();
      case 'ime':
        app.openSheet('ime');
      case 'deviceType':
        app.openSheet('deviceType');
      case 'feedback':
        app.openSheet('feedback');
      case 'manual':
        app.openSheet('manual');
    }
  }

  Widget _selfServices(AppState app) {
    final accent = app.accent;
    const actions = <MapEntry<String, String>>[
      MapEntry('settings', '模型接入'),
      MapEntry('memory', '记忆管理'),
      MapEntry('data', '储存空间'),
      MapEntry('appearance', '外观设置'),
      MapEntry('ime', '输入法'),
      MapEntry('deviceType', '设备类型'),
      MapEntry('feedback', '反馈与建议'),
      MapEntry('manual', '使用说明'),
    ];
    const icons = <String, IconData>{
      'settings': LucideIcons.settings2,
      'memory': LucideIcons.brain,
      'data': LucideIcons.hardDrive,
      'appearance': LucideIcons.palette,
      'ime': LucideIcons.keyboard,
      'deviceType': LucideIcons.monitorSmartphone,
      'feedback': LucideIcons.messageSquarePlus,
      'manual': LucideIcons.bookOpenText,
    };
    return CardBox(
      key: const ValueKey('help-self-services'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('自助服务', style: ts(16, w: FontWeight.w700, color: C.strong)),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, box) {
              // 宽屏（电脑端 / 平板横屏）一行放 8 项，窄屏 4 列两行；
              // 固定行高贴合图标+文字内容，避免原 childAspectRatio 随宽度拉高产生大片空白。
              final cols = box.maxWidth >= 560 ? 8 : 4;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: cols == 8 ? 0 : 10,
                  mainAxisExtent: 68,
                ),
                itemCount: actions.length,
                itemBuilder: (_, i) {
                  final a = actions[i];
                  return GestureDetector(
                    key: ValueKey('help-action-${a.key}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _onSelfAction(a.key, app),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: accent.a(0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(icons[a.key], size: 19, color: accent.hex),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          a.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ts(12, color: C.text, h: 1.2),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _faqCard(AppState app) {
    final accent = app.accent;
    final q = _search.text.trim();
    final list = _faqs;
    return CardBox(
      key: const ValueKey('help-faq-card'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MInput(
            key: const ValueKey('help-search'),
            controller: _search,
            hint: '搜索问题',
            onChanged: (_) => setState(() => _expanded = null),
            suffix: q.isEmpty
                ? Icon(LucideIcons.search, size: 18, color: C.text3)
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _search.clear();
                      setState(() => _expanded = null);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(
                        LucideIcons.x,
                        size: 16,
                        color: C.text3,
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 14),
          if (q.isEmpty)
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: kHelpCategories.length,
                separatorBuilder: (_, __) => const SizedBox(width: 22),
                itemBuilder: (_, i) {
                  final c = kHelpCategories[i];
                  final sel = c == _category;
                  return GestureDetector(
                    key: ValueKey('help-category-$i'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() {
                      _category = c;
                      _expanded = null;
                    }),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          c,
                          style: ts(
                            14.5,
                            w: sel ? FontWeight.w700 : FontWeight.w500,
                            color: sel ? C.strong : C.text3,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          width: 18,
                          height: 2.5,
                          decoration: BoxDecoration(
                            color: sel ? accent.hex : Colors.transparent,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '搜索结果 · ${list.length} 条',
                style: ts(12.5, color: C.text3),
              ),
            ),
          const SizedBox(height: 8),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  '没有找到相关问题，试试通过「反馈与建议」告诉我们',
                  style: ts(13, color: C.text3),
                ),
              ),
            )
          else
            ...List.generate(list.length, (i) {
              final f = list[i];
              final open = _expanded == i;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (i > 0) const Divider1(),
                  GestureDetector(
                    key: ValueKey('help-faq-$i'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () =>
                        setState(() => _expanded = open ? null : i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 22,
                            child: Text(
                              '${i + 1}',
                              style: ts(
                                14.5,
                                w: FontWeight.w700,
                                color: i < 3 ? accent.hex : C.text3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              f.q,
                              style: ts(14, color: C.text, h: 1.45),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            open
                                ? LucideIcons.chevronDown
                                : LucideIcons.chevronRight,
                            size: 16,
                            color: C.text3,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (open)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: C.fill,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        f.a,
                        style: ts(12.5, color: C.text2, h: 1.65),
                      ),
                    ),
                ],
              );
            }),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _selfServices(app),
        _faqCard(app),
      ],
    );
  }
}
