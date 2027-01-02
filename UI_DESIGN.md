# 拾学 AI · UI 设计（以当前代码为准）

> 最后核对版本：`1.6.36`（`lib/models.dart` 的 `kAppVersion`）。
> 本文描述现行实现；若与代码不符，以代码为准并同步修订本文。

## 一、视觉体系

### 1.1 主题与配色

| 项目 | 设计 |
| --- | --- |
| 主题模式 | 深色 / 浅色 / 跟随系统，三档切换 |
| 主题色 | 固定青绿（`#04D99A`，浅色 `#05A97E`），不提供其它颜色切换 |
| 字体 | 全局 `sans-serif`；可选内置 HarmonyOS Sans SC（6 个字重）；头像单字与「拾」图标使用 `serif` |
| 圆角 | 卡片 16~18，输入框 12~14，胶囊按钮 26，玻璃顶栏胶囊，底部面板顶部圆角 20 |
| 材质 | 卡片 `C.card` + 1px `C.lineSoft` 描边；顶栏/底栏使用 `GlassVeil` + `GlassCapsule` 磨砂玻璃带 |
| 图标 | Lucide Icons（`lucide_icons_flutter`），编译期裁剪未使用字形 |

语义色 Token（`lib/theme.dart` 中 `C.xxx`）：`bg` / `card` / `card2` / `elev` / `fill` / `fill2` / `field` / `composer` / `bubble` / `sheetBg` / `drawerBg` / `toastBg` / `round` / `ink` / `hero` / `line` / `lineSoft` / `hairline` / `line2` / `codeText` / `text` / `strong` / `body` / `soft` / `text2` / `text3` / `text4` / `faint` / `blue` / `purple` / `amber` / `amberSoft` / `red` / `redSoft`。

TDesign 通过 `applyTDesignTheme()` 注入 `ThemeExtension`，仅映射 Token，不改 Material 基础主题。
Toast 使用 TDesign `TMessage`（`lib/overlays.dart` 的 `ToastOverlay` 为桥接层）。

### 1.2 排版与字阶

| 场景 | 字号 / 字重 |
| --- | --- |
| 顶栏标题（悬浮胶囊居中） | 18 / w700 |
| 卡片大标题、区块标题 | 15~16 / w700 |
| 正文、Markdown 文本 | 14.5 / 行高 1.6~1.78 |
| 列表项标题 | 15.5 / w500~w600 |
| 次级说明、标签 | 11~12.5 |
| 页脚声明 | 11 / `C.faint` |
| 成绩大数字 | 42 / w800（整卷报告）或 26 / w700（分数环） |

字体大小四档（小 1.0 / 标准 1.1 / 大 1.2 / 特大 1.35），只缩放文字不缩放容器。

### 1.3 通用组件库（`lib/widgets.dart`）

| 组件 | 说明 |
| --- | --- |
| `AppScope` / `ActiveScope` | `InheritedNotifier<AppState>` 下发全局状态；`ActiveScope` 标记当前激活 Tab |
| `TabTopBar` | 四个主 Tab 共用的悬浮毛玻璃胶囊顶栏（高 `kTabTopBarHeight`=66，胶囊距状态栏 6；默认半透明磨砂 + 高斯模糊，答疑页因 WebView 用不透明实色底） |
| `MHead` / `SimpleHead` | 二级页面顶栏（高 56，左返回 + 居中标题 + 右按钮 / 仅标题） |
| `RoundBtn` / `TextBtn` | 圆形图标按钮 / 青绿文字按钮（含禁用态） |
| `CardBox` / `RippleTap` | 通用卡片容器（圆角 18、内边距 16、渐变与点击）/ 水波纹点击 |
| `CtaBtn` | 主按钮：青绿胶囊，高 50 / 圆角 26；`ghost` 模式高 40 / 圆角 20 描边 |
| `BadgeTag` / `ChipTag` | 小徽标（green / amber）/ 知识点标签（默认灰、琥珀、青绿） |
| `FieldLabel` / `HintText` / `SectionTitle` | 表单字段标题、辅助说明、分区标题 |
| `MInput` / `MTextArea` / `PlainInput` | 单行 / 多行 / 无边框自适应输入（配合 `ImeTextController`） |
| `ListRow` / `Divider1` / `ToggleSwitch` / `RadioDot` | 设置列表行、分割线、开关、单选圆点 |
| `ScoreRing` / `VerdictRing` | 92×92 分数环 / 判定环 |
| `ChoicePill` / `ButtonStrip` / `showChoiceSheet` | 选择入口 / 分段按钮条 / 底部选择面板 |
| `ProfileAvatar` / `CatBotArt` / `SetupBanner` / `InputErrorNote` | 头像 / 空状态插画 / 未配置引导条 / 错误提示卡 |
| `PlotView` / `PlotFormula` | 自绘函数图像与公式标注 |
| `GlassVeil` / `GlassCapsule` / `GlassBlur` / `GlassHalo` / `TopGlassVeil` | 磨砂玻璃底与光晕 |
| `BottomBarSpace` / `TabBarInset` | 底部导航占位与内边距 |

### 1.4 交互与动效规范

| 交互 | 实现 |
| --- | --- |
| 页面转场 | 视差侧滑（`ParallaxBackPage`，`lib/transitions.dart`）：主页面 1:1 位移，底层 0.3× 视差 + 0.32 压暗，打开 420ms / 返回 400ms，左缘热区 36dp 跟手 |
| 底部 Tab 切换 | 淡出淡入 + 轻微缩放（0.97 → 1），300ms |
| 侧边抽屉 | 面板 84% 屏宽（上限 340），主页与面板 1:1 同速平移；打开 480ms / 关闭 280ms；拖动跟手，速度/位置吸附 |
| 抽屉蒙层 | 深色模式白色 12% 提亮，浅色模式黑色 10% 压暗 |

### 1.5 底部选择面板（Button Sheet）统一规范

- 结构自上而下：顶部小横条（38×4）→ 标题行 → 分段按钮条。
- 标题行：左上圆形「收起」按钮（`chevronDown`），居中标题，右上青绿「确认」按钮（`check`）。
- 点击分段按钮只切换选中态，不自动关闭；点「确认」提交并关闭，点「收起」/ 空白 / 返回键放弃修改。
- 面板默认不设说明副标题；仅性能浮层面板例外（「开启后，左上角会固定一个fps浮窗。」）。
- 平板端最大宽度 560 并带顶部 20 圆角。
- 例外：图片来源面板为纯动作网格，无确认按钮。

### 1.6 响应式与布局（`lib/responsive.dart`）

| 断点 / 规则 | 数值 |
| --- | --- |
| 平板判定 | 最短边 ≥ 600dp |
| 宽屏模式（侧边导航 `RootNavRail`） | 平板且宽度 ≥ 840dp（`kWideMinWidth`） |
| 聊天 / 讲题列宽 | 最大 900（`kChatMaxWidth`） |
| 内容页列宽 | 最大 1080（`kPageMaxWidth`） |
| 设置 / 我的 / 助教 / 答疑列宽 | 最大 720（`kSheetMaxWidth`） |
| 表单 / 选择面板宽 | 最大 560（`kFormMaxWidth`） |
| 手机方向 | 锁定竖屏；平板锁定横屏；Web 收敛为 430dp 居中手机画幅 |
| 侧边导航栏 | 宽屏左侧 88dp Rail：答疑 / 每日 / 应用 / 我的，电脑模式另加「手机联动」入口 |

**硬约束**：
- 所有 AI 对话聊天框底部固定展示统一文案：`此内容由AI生成。持续思考，明辨自持。`（`AiDisclaimer`）。
- 二级页面禁止侧滑打开侧边栏（`DrawerDragScope.enabled = !secondary`）。

## 二、应用外壳（`lib/shell.dart`）

- `Shell` 为根容器：`WillPopScope` + `Scaffold` + `Stack`，自下而上为导航内容、侧边抽屉、加载遮罩、语音浮层、Toast、FPS 浮层。
- 四个底部 Tab 顺序：**答疑 / 每日 / 应用 / 我的**（key：`ask` / `home` / `correct` / `mine`）。
- 顶部四个主 Tab 共用悬浮毛玻璃胶囊 `TabTopBar`（距状态栏 6、高 66；默认真毛玻璃跟随「外观效果」开关，答疑页不透明实色底）；手机/窄屏底部标签栏高 64 + 安全区，图标 24 + 文案 10.5，选中 `C.strong`，未选中 `C.text3`。
- 平板宽屏：左侧 `_NavRail` 替代底部栏。
- 路由栈：第 0 条为根 Tab 页；其上依次叠加批改子页面、设置类页面与全屏页（扫码 / 摸鱼小程序），支持多级返回栈。

## 三、四个主页面

### 3.1 答疑页（`lib/tabs/ask.dart`）

- **顶栏**：`TabTopBar` 标题「答疑」，左「任务列表」菜单按钮，右「新对话」加号（电脑模式另显示「手机联动」按钮）。
- **消息区**：未配置模型时顶部显示 `SetupBanner`；AI 消息无气泡（Markdown 渲染、流式打字），下方操作行复制 / 点赞 / 点踩 / 分享；用户消息右侧气泡，支持图片缩略图与文档附件；首条对话显示「试试这样问」推荐卡。
- **底部固定**：`AiDisclaimer`（矮屏隐藏）+ 胶囊输入栏（左侧 `HoldToTalk` 语音、中间 `PlainInput`、右侧「+」加号或青绿发送圆钮）；加号展开微信式 `AddGridPanel`（相册 / 拍摄 / 文档 / 手机联动等）。
- **滚动**：`_BottomAnchorController` 以底部为锚点，用户上滑阅读历史时停止自动跟随，出现「回到底部」按钮。
- 列宽最大 720 居中。

### 3.2 每日页（`lib/tabs/daily.dart`）

- **顶栏**：`TabTopBar` 标题「每日」，右侧「错题本」入口（带数量徽标）。
- **顶部视图**：「推荐」「薄弱点」分段切换 + 三格统计卡（连续学习天数 / 待复习 / 薄弱点数量）；「待复习」可点击跳到薄弱点视图。
- **推荐视图**：标题「今日推荐」+ 说明（AI 生成 / 依据记忆记录挑选）+「换一批」；题卡含知识点标签、序号、题干 Markdown、难度 / 建议用时、理由块、折叠参考答案与解析、右下「练习此题」。
- **薄弱点视图**：来自批改与讲题记录，卡片列出知识点与「去练 ›」；另含「个人描述」「偏好」记忆面板与「错题本」视图（按知识点筛选、回顾错因、重做、举一反三、删除）。
- 页脚声明：`AI 内容仅供学习参考，分数不代表实际考试成绩`。

### 3.3 应用页（`lib/tabs/apps.dart`）

- **顶栏**：`TabTopBar` 标题「应用」。
- **批改区**：「单题批改」「整卷批改」两张入口卡（渐变图标 + 标题 + 副标题），点击进入 `correct` 子页面。
- **演示收藏区**：列出收藏的 AI 交互演示（`htmlFavs`），支持再次运行与长按/点击移除；空态提示「还没有收藏的演示」。
- 顶栏胶囊悬浮在状态栏下方，列表滚动可延伸到状态栏背后。

### 3.4 我的页（`lib/tabs/mine.dart`）

- **顶栏**：`TabTopBar` 标题「我的」。
- **资料卡**：圆形头像（46×46，取昵称首字）+ 昵称 → 编辑资料。
- **记忆卡**：「记忆」入口。
- **设置卡**：模型接入 / 输入法 / 外观选项 / 储存空间。
- **关于卡**：帮助与反馈 / 关于软件。
- **页脚**：`拾学 AI v$kAppVersion` / `内容由 AI 生成，仅供学习参考`（`kAppVersion` 单一来源）。
- 列宽最大 720 居中。

## 四、助教（批改）子页面（`lib/tabs/correct.dart`）

| 页面 | 要点 |
| --- | --- |
| 批改输入页 `_InputView` | 头部 `MHead`（左返回、标题、右「填入示例」）；`ChoicePill` 切换单题 / 整卷。单题：两列上传瓦片（题目照片 / 作答照片）+ 题目 / 你的作答 / 参考答案或评分细则。整卷：作答内容或最多 9 张整卷照片 + 评分回执。底部 `CtaBtn('开始批改')`，顶部 `InputErrorNote` |
| 单题报告 `_SingleReportView` | `ScoreRing` + 评分来源徽标 + 知识点 + 评语（离线示例显示 `DemoBanner` / `OfflineNote`）；错因分析、相似题卡、Tips 卡；底部自评行「已掌握 / 还要练」回写掌握度，下方「举一反三」与「开始讲题」 |
| 整卷报告 `_ExamReportView` | 得分卡（大号总分、得分率进度条、四格统计）、错因一览、各小题分数、下一步建议；底部「去每日一题巩固薄弱点」 |
| AI 讲题 `_TutorView` | 当前题目条 + 对话消息 + 会话摘要卡（「已写入 Memory」）+ 横向快捷追问条 + 胶囊输入栏；底部 `AiDisclaimer` |

## 五、侧边任务抽屉（`lib/overlays.dart`）

- 宽 `min(340, 屏宽×84%)`，`C.drawerBg` 底，右侧 50px 模糊阴影；顶部搜索栏 + 圆形新建会话按钮。
- 内容随所在 Tab 切换：答疑页显示「对话记录」（置顶 / 最近分区，长按弹操作面板），批改页显示「批改记录」；搜索占位随之切换为「搜索会话」/「搜索任务或题目」。
- 底部固定用户条：头像 + 昵称 + 深浅色切换 + 扫码入口。
- 打开后列表收起时自动清空搜索词。

## 六、设置类页面（`SheetPage`，`lib/overlays.dart` / `lib/dev.dart` 等）

统一骨架：`MHead` + 单列滚动，列宽最大 720 居中。

| sheet key | 页面 | 内容要点 |
| --- | --- | --- |
| `settings` | 模型接入 `_SettingsSheet` | 仅大模型 API（无 Dify 分支）；API Base URL / Key / 文本模型 / 视觉模型 / 深度思考 / 联网搜索 /「测试连接并拉取模型」/「保存设置」，编辑期写草稿 |
| `products` | 全部产物 `_ProductsSheet` | 最近批改记录、左滑删除 |
| `appearance` | 外观选项 `_AppearanceSheet` | 显示模式三卡 / 字号四档 / 内置字体两档 |
| `data` | 储存空间 `_DataSheet` | 占用与统计、保留上限、备份导出/导入、蓝牙与二维码传输、清空数据 |
| `ime` | 输入法 `_ImeSheet` | 内置拼音输入法 / 系统键盘、词库设置 |
| `memory` | 记忆（`lib/tabs/daily.dart`） | 个人描述、偏好、薄弱点掌握度 |
| `profile` | 个人资料 `_ProfileSheet` | 头像（可换/移除）+ 昵称 ≤16，保存才生效 |
| `help` / `feedback` | 帮助与反馈 / 反馈页 | 使用说明与问题反馈 |
| `device` / `deviceType` | 设备检测 / 设备类型 | 平台能力检测与 UA |
| `about` / `dev` / `devLogs` / `devLog` / `devMsg` | 关于软件与开发者选项（`lib/dev.dart`） | 版本号短按 7 次解锁开发者选项；请求日志、消息调试、FPS 浮层、演示模式、电脑模式 |
| `msgCost` / `tokenPrice` | 本次消耗 / Token 单价 | 输入/输出/缓存命中 token 与预估费用 |
| `scan` / `moyuIntro` / `moyu` | 全屏页 | 扫码页 /「摸鱼一刻」小程序详情与网页 |

## 七、扫码页（`lib/scan.dart`）

全屏 `MobileScanner` 后置摄像头；取景框居中正方形（边长 `min(屏宽×66%, 屏高×62%)`），四角青绿角标；顶部「扫一扫」；结果卡 `ScanResultPanel` 支持复制、打开链接、带去答疑。

## 八、浮层与全屏查看器

| 浮层 | 实现 |
| --- | --- |
| 加载遮罩 `LoadingOverlay` | 半透明黑 60%，256 宽卡片：加载圈 + 阶段说明 + 骨架屏 +「取消」 |
| Toast `ToastOverlay` | 通过 TDesign `TMessage.show` 展示，桥接 `app.toast` 序列 |
| 语音浮层 `VoiceOverlay`（`lib/voice_overlay.dart`） | 全屏黑 87% 遮罩 + 底部弧形面板 + 呼吸光点 +「取消 / 完成」双选项，按松手落点判定 |
| 图片查看器 `showImageViewer` | 全屏黑底，`InteractiveViewer` 缩放 1~6 倍、拖动平移、双击放大 |
| 函数图像查看器 `showPlotViewer` | 与图片查看器共用缩放舞台 |
| 选择面板 `showChoiceSheet` | 见 1.5 |
| FPS 浮层 `DevFpsOverlay` | 仅开发者选项开启且手动打开时显示 |

## 九、AI 内容展示规范

- **Markdown 渲染**（`lib/md.dart`）：代码块（横向滚动、等宽字体、着色）、表格、列表；`StreamMdText` 冻结已完成段落、只更新末尾尾巴。
- **AI 文本块**（`lib/chat.dart`）：无气泡，正文 14.5 / 行高 1.78；可附函数图像卡片、灰色附注条；开发者模式下长按进入「消息调试」。
- **消息操作行**：复制、点赞、点踩、分享，18px 图标，默认 `C.text4`，点亮为青绿。
- **统一声明**：凡 AI 对话聊天框底部固定展示「此内容由AI生成。持续思考，明辨自持。」。

## 十、设计约束速查

1. 聊天气泡底部必须包含 `AiDisclaimer` 统一文案。
2. 二级页面禁止侧滑拉出侧边栏（`DrawerDragScope.enabled = !secondary`）。
3. 四个主 Tab 共用 `TabTopBar` 悬浮磨砂胶囊；顺序固定答疑 / 每日 / 应用 / 我的。
4. 所有通用选择面板：左上「收起」、右上「确认」，分段仅切选中态，不自动关闭；默认无副标题，仅性能浮层面板保留说明副标题。
5. 我的 / 助教 / 答疑使用 720dp 居中列，边距与编辑资料页一致。
6. 主题色固定青绿，不提供颜色切换。
7. 开发者选项仅在已开启时于关于软件页显示入口；版本号短按 7 次开启。
8. 模型接入仅支持 OpenAI 兼容大模型 API；编辑期写 `settingsDraft`，保存才生效。
9. 正式 APK 仅保留 arm64-v8a 架构。

## 十一、LLM 工具 v2 与 Token 统计

### 11.1 工具契约（`lib/llm.dart`）
- 主对话（答疑 / 讲题）工具集：render_plot、render_html、render_card、ask_user、Memory、Show、Modify、AskForUpload、ShowReport；批改管线 `_chatWithReportTools` 增加 ShowReport。
- 系统提示自动附带「上一条 AI 回复快照」（正文按 `[段 n]` 分段，卡片/函数图像/交互演示/批改报告/提问/上传请求按序号），供 Show / Modify 引用。
- Show：`params` 留空 = 原样再展示上一条回复全部内容；`text/texts/plot/html/cards/card:N/report/order/title` 可选择性组合再次展示，不重新生成。
- Modify：`fields` 就地修改上一条的 `text`（`replace: whole|append`）、`texts`、`html`、`title`、`plot`、`report`；未给出的字段保留。
- AskForUpload：`accept: [text|image|doc]`，请求用户补充上传，界面显示上传卡片，提交后作为下一条用户消息发送。
- ShowReport：单题 `items`/单题字段、多题多次调用或一次多元素、整卷 `rows/causes/advices`；同一条回复多次调用合并为一张可切换题目的报告卡。
- Show/Modify/AskForUpload/ShowReport 回合回填 tool 结果后结束本轮，不续写。

### 11.2 界面
- **报告卡**（`ReportToolCard`，`lib/new_tools.dart`）：分数环、评分来源徽标、知识点、评语、错误标注、错因分析、Tips；多题/整卷顶部分题号胶囊切换；每题含「存入错题本」按钮。
- **上传卡**（`UploadRequestCard`）：请求说明 + 类型徽标 + 按 `accept` 显示输入/图片/文档上传 +「上传并发送」。
- **Token 行与预估价格**（`TokenUsageLine` / `MsgCostChip`，`lib/pricing.dart`）：消息底部展示 `输入 x · 输出 y [· 思考 z] [· 缓存命中 k] | 预估 ¥费用 · 计价依据`；AI 操作栏右侧「预估 ¥…」胶囊进入「本次消耗」明细页。单价留空时按 DeepSeek 官方价与高峰/空闲时段自动估算，填写后按自定义单价计算；思考 token 已含在输出内不重复计费。
- **消息调试**：支持「整合内容 / 完整响应」切换并显示完整响应与 Tokens、工具调用列表（`ToolEventsCard`）。
- **错题本**：每日页右上角入口→错题本视图（按知识点筛选、展开回顾错因/Tips、重做→单题批改表单、举一反三→答疑新会话出同类题、删除）；数据存 `mistakes`，随备份导出。
- **思考过程**：结束后取消 220 高度上限，展开可见完整思考内容。
- 输入栏「+」在任意会话随时可用，用户直接输入的补充内容会被记录为上传卡/提问卡的回复。
