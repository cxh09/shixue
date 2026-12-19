# Tasks
- [x] Task 1: 添加 TDesign 依赖并完成解析
  - [x] SubTask 1.1: 在 `pubspec.yaml` 的 `dependencies` 中加入 `tdesign_flutter: ^1.1.2`，并将 `environment.sdk` 调整为 `">=3.8.0 <4.0.0"`
  - [x] SubTask 1.2: 执行 `flutter pub get`，确认依赖解析成功且无版本冲突
- [x] Task 2: 在 `lib/theme.dart` 中实现 TDesign 全局主题
  - [x] SubTask 2.1: 定义浅色 `shixue` 与深色 `shixueDark` 两套 JSON token 配置，颜色按 `spec.md` 映射表对齐 `C` 与 `Accent`（青绿）
  - [x] SubTask 2.2: 通过 `TThemeData.fromJson('shixue', ..., darkName: 'shixueDark')` 构造 token，解析失败时回退 `TThemeData.defaultData()`
  - [x] SubTask 2.3: 提供合并方法（如 `ThemeData applyTDesignTheme(ThemeData base, {required bool dark})`），仅以 `ThemeExtension` 附加当前模式的 `TThemeData`（`dark ? tokens.dark! : tokens.light`），不修改 `base` 的其余字段
- [x] Task 3: 在 `lib/main.dart` 接入全局主题
  - [x] SubTask 3.1: 保留现有 `ThemeData(...)` 构造作为基线，将结果经合并方法处理后传给 `MaterialApp.theme`
  - [x] SubTask 3.2: 确认 `MaterialApp` 其余参数、`ValueKey(dark)`、`C.setDark(dark)` 及页面转场逻辑均未改动
- [x] Task 4: 验证与回归测试
  - [x] SubTask 4.1: 新增 `test/tdesign_theme_test.dart`，验证深浅模式下 `TThemeData` 关键 token、现有 `ThemeData` 关键字段不变、模式切换同步、TDesign 组件可正常渲染
  - [x] SubTask 4.2: 运行 `flutter analyze` 与 `flutter test`，确认无新增错误；本次新增与主题相关测试全部通过（全量测试中 2 项失败为既有 `daily.dart` 字号断言失配，与本次改动无关）

# Task Dependencies
- Task 2 depends on Task 1
- Task 3 depends on Task 2
- Task 4 depends on Task 3
