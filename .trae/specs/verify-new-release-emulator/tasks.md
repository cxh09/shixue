# Tasks
- [x] Task 1: 在模拟器上安装并启动新版本
  - [x] SubTask 1.1: 记录测试环境：模拟器型号 2201123C、Android 12 (API 32)、1080x1920 @280dpi、ABI 列表 `x86_64,arm64-v8a,x86,armeabi-v7a,armeabi`、原已装版本 1.8.8+49（15:41 更新）
  - [x] SubTask 1.2: `adb install -r` 安装 `app-release.apk`（36.2MB，MD5 AD6F66E5…，17:04 构建）成功；模拟器经原生桥接选择 `primaryCpuAbi=arm64-v8a`，无需额外构建 x86_64 测试包
  - [x] SubTask 1.3: 启动 `com.cxh09.shixue/.MainActivity` 成功进入主界面（平板横屏布局），`logcat` 无 `FATAL EXCEPTION` 与 Flutter 异常，仅见一条 `BLASTBufferQueue` 横竖屏缓冲尺寸不匹配警告
- [x] Task 2: 核心功能与交互回归测试
  - [x] SubTask 2.1: 四个主 Tab（答疑 / 每日 / 助教 / 我的）首屏渲染与切换正常（截图 nr_01/02/03/05）
  - [x] SubTask 2.2: 每日页分段控件可切换，但发现 P1 缺陷：灰条拉伸整行、指示条错位至最右、遮挡「拾学 AI」入口，手机/平板均复现（nr_03/04/45/46，已记入报告）
  - [x] SubTask 2.3: 侧边栏点击/右滑拉出、点击遮罩关闭、任务历史跳转整卷报告正常（nr_10/11/37）
  - [x] SubTask 2.4: 语音遮罩按压录音、移动到取消/完成高亮、「松手 取消」关闭、「松手 完成」进入识别并收起均正常；模拟器无有效麦克风输入，文本回填待真机复测（nr_21/23/24/26）
  - [x] SubTask 2.5: 我的页单列布局、外观模式/模型接入/数据备份/关于软件、全部产物、单题与整卷批改流程均正常（nr_05/12/14/15/28/31/32/36/38/39/40）
- [x] Task 3: 主题与布局适配验证
  - [x] SubTask 3.1: 深色 / 浅色 / 跟随系统（含系统深色切换 `cmd uimode night`）均正确同步，无残留颜色（nr_07/08/41/42）
  - [x] SubTask 3.2: 平板横屏各页面双栏/限宽/左侧导航正常无溢出；手机竖屏临时模拟主要页面正常，发现 P1 与 P2（刷新 FAB 遮挡）与平板一致（nr_44~47）
  - [x] SubTask 3.3: 已留存关键界面截图至 `.screenshots/new_release/`（nr_01~nr_51）
- [x] Task 4: 性能与资源评估
  - [x] SubTask 4.1: 冷启动 TotalTime 1201ms；内存 TOTAL PSS 170MB / RSS 266MB；Release APK 36.2MB（其中无效 ABI 插件 so 约 8MB、dex 9.7MB）
  - [x] SubTask 4.2: 界面实测无卡顿，gfxinfo 对 Impeller 统计不完整；logcat 发现偶发 `Reported frame time older ... clamping` 与一次 `BLASTBufferQueue` 缓冲尺寸警告，已记入观察项
- [x] Task 5: 汇总问题与优化建议报告
  - [x] SubTask 5.1: 问题清单 P1（每日页分段控件/入口遮挡）、P2（刷新 FAB 遮挡）、P3（2 项过时测试）及观察项，附复现步骤与证据
  - [x] SubTask 5.2: 优化建议 7 项（分段控件修复、ABI 裁剪、dex/R8、FAB 避让、测试门禁与 lint、主题演进、性能观测）
  - [x] SubTask 5.3: 报告已写入 `.trae/documents/新版本模拟器测试报告.md`

- [x] Task 6:（用户确认「修复」后实施）修复实测发现的缺陷并回归
  - [x] SubTask 6.1: 修复 P1：`lib/tabs/daily.dart` `_subSwitch()` 固定宽度 168，顶部用 `LayoutBuilder` 宽屏居中/窄屏靠右，新增 `daily-sub-switch` / `daily-ai-entry` key，恢复「拾学 AI」入口可见可点与指示条对齐
  - [x] SubTask 6.2: 更新 P3 两项过时测试（`test/choice_sheet_test.dart`、`test/tablet_layout_test.dart`），新增分段控件宽度=168、与入口不重叠、入口可打开侧边栏等断言；`flutter test` 96 项全通过
  - [x] SubTask 6.3: 修复 P2：移除右下悬浮刷新按钮，在「今日推荐」标题行右侧新增「换一批」按钮（`daily-refresh`），不再遮挡题卡「去练这道」
  - [x] SubTask 6.4: `flutter build apk --release --target-platform android-arm64` 重新构建（34.5MB，MD5 A0F292D1…），`adb install -r` 后在模拟器平板横屏与手机竖屏复测每日页通过（fix_01~fix_07），无错误日志，已还原显示设置

# Task Dependencies
- Task 2 depends on Task 1
- Task 3 depends on Task 1
- Task 4 depends on Task 1
- Task 5 depends on Task 2, Task 3, Task 4
- Task 6 depends on Task 5（且需用户确认后实施）
