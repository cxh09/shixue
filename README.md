# 拾学 AI（shixue_ai）

面向高中生的学习助手 App（Flutter，主要发布 Android）。围绕「批改 → 记忆 → 推荐 → 练习 → 答疑」做学习闭环：
拍照 / 文字提交题目与作答，AI 给出评分、错因、相似题与讲解；答疑页支持文字、图片、文档（PDF / Word / PPT）、函数图像与交互演示卡片；内置拼音输入法、错题本、手机联动（扫码把手机上的图片/文件/文字同步到电脑端）以及二维码 / 蓝牙备份传输。

## 功能概览

| 模块 | 说明 |
| --- | --- |
| 答疑 | 多会话、流式输出、深度思考过程展示、图片与文档附件、富内容工具（卡片 / 函数图像 / 交互演示 / 批改报告 / 提问 / 上传卡片）、Token 与费用估算 |
| 每日 | 依据薄弱点掌握度与学科轮转生成 3 题（含折叠参考答案与解析）、可换一批；薄弱点视图、个人描述 / 偏好记忆、错题本 |
| 应用 | 单题批改 / 整卷批改入口；AI 交互演示收藏夹（运行、再次打开、移除） |
| 批改 | 单题支持拍照 + 文字、整卷支持最多 9 张照片或文字；多轮追问（AI 讲题）、相似题、自评回写掌握度 |
| 我的 | 个人资料（头像可换）、记忆、输入法、外观模式、储存空间与数据备份、帮助与反馈、关于软件 |
| 应用内演示 | AI 输出的 HTML 交互演示在 WebView 中运行，可收藏、局域网扫码分享 |
| 手机联动 | 电脑模式下弹二维码，手机同 WiFi 扫码后即可查看对话、切换会话、上传图片/文件/文字 |
| 备份传输 | 文件导出 / 导入、局域网二维码 HTTPS 传输（每次现场生成自签证书 + 指纹校验）、安卓蓝牙传输 |
| 开发者选项 | 关于软件页短按版本号 7 次解锁：请求日志、消息调试、设备检测、性能浮窗、演示模式、电脑模式等 |

## 学习分析核心（learn_core）

在「批改 → 记忆 → 推荐 → 练习」之上加了一层知识点级能力模型：知识图先验 + MAP 能力估计（掌握度 + 区间 + 五态）+ 补漏排序 + 规则学情总结 + 错题 SM-2 间隔复习。单题批改与错题本写入知识点观测；每日一题优先用模型算出的薄弱点；记忆页展示「学情总结（算法）」并可「按薄弱点换一批题」；错题本支持「记住了 / 还不会」自评。观测日志随本机快照与备份（文件 / 二维码 / 蓝牙）保存与合并，并在启动/导入后用历史与错题本幂等回填。

算法与适配细节见 [`LEARN_CORE.md`](LEARN_CORE.md)；纯 Dart 自测：`dart tool/learn_core_selftest.dart`。

## 技术栈

- Flutter / Dart（SDK `>=3.8.0 <4.0.0`），Material + 自建设计组件（`lib/widgets.dart`），TDesign 主题仅作 Token 映射与 Toast 展示
- 状态：`AppState extends ChangeNotifier`，通过 `AppScope`（`InheritedNotifier`）下发；方法按职责拆到 `lib/state/*.dart` 扩展分片
- 网络：`http` 直连 OpenAI 兼容接口（`{base}/chat/completions`、`{base}/files`），支持流式 SSE 与工具调用
- 存储：本地单文件 JSON 快照（Android 应用私有目录原子写入；Web 端 localStorage），图片与备份分离编码；快照与备份包含 learn_core 观测日志
- 原生能力：`MethodChannel('shixue/native')`（选图、相机权限、文件导入导出、分享、设备信息、HTML 转图、保活通知、蓝牙、二维码识别等），实现见 `android/app/src/main/kotlin/com/cxh09/shixue/MainActivity.kt` 与 `BackupBluetooth.kt`

## 目录结构

```
lib/
  main.dart            应用入口、主题与 AppScope
  state.dart           AppState 类本体、字段、生命周期与快照
  state/               AppState 扩展分片（storage / correct / ui_settings / memory_actions / navigation / ask / ask_tools / attachments / learn_core）
  learn_core/          学习分析核心（纯 Dart）：知识图、能力估计、总结、SM-2、选题
  learn_core_adapter.dart / learn_core_service.dart   批改/错题/资产适配与 Flutter 壳
  models.dart          数据模型、Settings、版本号 kAppVersion
  llm.dart             OpenAI 兼容客户端、工具调用与提示词
  engine.dart          本地题库、推荐与离线示例
  widgets.dart         公共组件（TabTopBar / MHead / CardBox / CtaBtn / ButtonStrip 等）
  shell.dart           底部导航、侧边抽屉、路由栈与页面骨架
  overlays.dart        设置页、抽屉、选择面板与 Toast 桥接
  chat.dart / new_tools.dart / md.dart / plot.dart   消息渲染、工具卡片、Markdown、函数图像
  tabs/                答疑 / 每日 / 应用 / 我的 四个首页（ask / daily / apps / mine）
  correct.dart 相关     lib/tabs/correct.dart 批改输入、报告与 AI 讲题
  ime/                 内置拼音输入法引擎与键盘
  html_runner.dart     AI 网页卡片与全屏运行、局域网分享
  phone_sync_*.dart    手机联动（本机 HTTP 服务 + 手机端 H5）
  backup_qr_*.dart / backup_bt_*.dart   二维码 / 蓝牙备份传输
  store*.dart          跨平台存储与文件能力门面
  native.dart          原生能力桥
  dev.dart             关于软件、开发者选项与请求日志
android/               Android 工程（签名配置在 android/key.properties，不入库）
windows/ web/          桌面与 Web 工程（原生能力目前仅 Android 完整实现）
test/                  单元 / Widget 测试（flutter test，493 项）
tool/                  辅助脚本（版本号递增 bump_version.dart、输入法词库转换）
UI_DESIGN.md           界面设计规范与组件库说明
```

## 本地运行与构建

```bash
flutter pub get
flutter run                       # 连接 Android 设备 / 模拟器
flutter test                      # 运行全部测试
flutter analyze                   # 静态分析
flutter build apk --release       # 打包正式 APK → build/app/outputs/flutter-apk/app-release.apk
```

Release 构建要求本机存在 `android/key.properties` 与对应 keystore（`android/app/keystore.jks`），两者均在 `.gitignore` 中，**不会入库**；缺少时需按 `android/app/build.gradle` 中的 `signingConfigs.release` 自行配置。
当前 release 已开启 R8 代码混淆与资源裁剪（`android/app/proguard-rules.pro`）。

## 版本号规则

- 版本号展示为 `x.y.z`（`lib/models.dart` 的 `kAppVersion`）与构建号 `+b`（`pubspec.yaml` 的 `version`），两处必须一致。
- **每次改动运行一次**：

```bash
dart run tool/bump_version.dart
```

脚本会把 `z` 递增 1 并把构建号 `+1`，同时更新两处。`test/version_sync_test.dart` 会校验两处同步，防止只改一处。

## 测试

- `flutter test` 全量（493 项，覆盖模型、状态、网络层、手机联动协议、备份传输、界面组件与主要页面）
- 关键分组：`state_test` / `llm_test` / `llm_tools_v2_test` / `phone_sync_test` / `phone_sync_state_test` / `storage_backup_test` / `limits_test` / `card_tool_test` / `version_sync_test` / `learn_core_test` / `learn_core_integration_test` 等

## 隐私与安全说明

- API Key 仅保存在本机，导出备份不含 Key，导入备份保留本机已填写的 Key。
- 本机数据（头像、对话、批改记录）以明文 JSON 保存在应用私有目录，可在「我的 → 储存空间」一键清空。
- 网络仅允许 https；系统仅对本机回环地址（localhost / 127.0.0.1 / 10.0.2.2）放行明文 HTTP（见 `android/app/src/main/res/xml/network_security_config.xml`）。
- 手机联动的 token 通过扫码地址的 `#` 片段传给页面，接口请求统一用 `x-sync-token` 请求头校验，不出现在 URL 路径与访问日志中；电脑模式开启期间服务常驻，关闭二维码窗口不会断开连接。
- 二维码备份传输每次开启时在设备本机生成临时自签证书，证书指纹随二维码 `#` 片段传递，导入端只接受该次指纹；传输结束证书即销毁，仓库不预置任何私钥。

## 相关资料

- 界面规范：[`UI_DESIGN.md`](UI_DESIGN.md)
- 学习分析核心：[`LEARN_CORE.md`](LEARN_CORE.md)
