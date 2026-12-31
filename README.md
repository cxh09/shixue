# 拾学 AI（shixue_ai）

面向高中生的学习助手 App（Flutter，主要发布 Android）。围绕「批改 → 记忆 → 推荐 → 练习 → 答疑」做学习闭环：
拍照 / 文字提交题目与作答，AI 给出评分、错因、相似题与讲解；答疑页支持文字、图片、文档（PDF / Word / PPT）与函数图像、网页演示卡片；内置拼音输入法、错题本、手机联动（扫码把手机上的图片/文件/文字同步到电脑端）。

## 功能概览

| 模块 | 说明 |
| --- | --- |
| 批改 | 单题批改 / 整卷批改；拍照或文字输入；支持多轮追问（AI 讲题） |
| 答疑 | 多会话、流式输出、深度思考过程展示、图片与文档附件、富内容工具（卡片 / 函数图像 / 交互演示 / 批改报告 / 提问 / 上传卡片） |
| 每日一题 | 依据薄弱点记忆与学科轮转生成 3 题，可换一批 |
| 记忆 | 个人描述（用户自设）+ 薄弱点掌握度模型，AI 通过 Memory 工具维护 |
| 我的 | 个人资料（头像可换）、输入法、外观模式、数据备份与导出导入、保留上限 |
| 应用内演示 | AI 输出的 HTML 交互演示在 WebView 中运行，可收藏、局域网扫码分享 |
| 手机联动 | 电脑模式下弹二维码，手机同 WiFi 扫码后即可查看对话、切换会话、上传图片/文件/文字 |
| 开发者选项 | 关于软件页短按版本号 7 次解锁：请求日志、消息调试、设备检测、性能浮窗、演示模式、电脑模式等 |

## 技术栈

- Flutter / Dart（SDK `>=3.8.0 <4.0.0`），Material + 自建设计组件（`lib/widgets.dart`），TDesign 主题仅作 Token 映射
- 状态：`AppState extends ChangeNotifier`，通过 `AppScope`（`InheritedNotifier`）下发
- 网络：`http` 直连 OpenAI 兼容接口（`{base}/chat/completions`、`{base}/files`），支持流式 SSE 与工具调用
- 存储：本地单文件 JSON 快照（Android 应用私有目录原子写入；Web 端 localStorage）
- 原生能力：`MethodChannel('shixue/native')`（选图、相机权限、文件导入导出、分享、设备信息、HTML 转图、保活通知等），实现见 `android/app/src/main/kotlin/com/cxh09/shixue/MainActivity.kt`

## 目录结构

```
lib/
  main.dart            应用入口、主题与 AppScope
  state.dart           AppState：业务状态、持久化、AI 调用编排（最大文件）
  models.dart          数据模型、Settings、版本号 kAppVersion
  llm.dart             OpenAI 兼容客户端、工具调用与提示词
  engine.dart          本地题库、推荐与离线示例
  widgets.dart         公共组件（MHead / CardBox / CtaBtn / SectionTitle / ProfileAvatar 等）
  overlays.dart        抽屉、设置页、弹层与 Toast
  shell.dart           底部导航与页面骨架
  tabs/                答疑 / 每日 / 应用 / 我的 四个首页
  ime/                 内置拼音输入法引擎与键盘
  html_runner.dart     AI 网页卡片与全屏运行、局域网分享
  phone_sync_*.dart    手机联动（本机 HTTP 服务 + 手机端 H5）
  store*.dart          跨平台存储与文件能力门面
  native.dart          原生能力桥
android/               Android 工程（签名配置在 android/key.properties，不入库）
windows/ web/          桌面与 Web 工程（原生能力目前仅 Android 完整实现）
test/                  单元 / Widget 测试（flutter test）
tool/                  辅助脚本（包括版本号递增 bump_version.dart）
UI_DESIGN.md           界面设计规范与组件库说明
OPTIMIZATION_PLAN.md   学习闭环优化方案（历史规划文档）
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

脚本会把 `z` 递增 1（如 `1.6.21 → 1.6.22`）并把构建号 `+1`，同时更新两处。`test/version_sync_test.dart` 会校验两处同步，防止只改一处。

## 测试

- `flutter test` 全量（当前 430+ 项，覆盖模型、状态、网络层、手机联动协议、界面组件与主要页面）
- 关键分组：`state_test` / `llm_test` / `phone_sync_test` / `phone_sync_state_test` / `limits_test` / `card_tool_test` / `version_sync_test` 等

## 隐私与安全说明

- API Key 仅保存在本机，导出备份不含 Key，导入备份保留本机已填写的 Key。
- 本机数据（头像、对话、批改记录）以明文 JSON 保存在应用私有目录，可在「我的 → 数据备份」一键清空。
- 网络仅允许 https；系统仅对本机回环地址（localhost / 127.0.0.1 / 10.0.2.2）放行明文 HTTP（见 `android/app/src/main/res/xml/network_security_config.xml`）。
- 手机联动的 token 通过扫码地址的 `#` 片段传给页面，接口请求统一用 `x-sync-token` 请求头校验，不出现在 URL 路径与访问日志中；关闭弹层即停服务。

## 相关资料

- 界面规范：[`UI_DESIGN.md`](UI_DESIGN.md)
- 学习闭环优化规划：[`OPTIMIZATION_PLAN.md`](OPTIMIZATION_PLAN.md)
