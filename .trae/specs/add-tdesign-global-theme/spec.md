# 引入 TDesign 全局主题 Spec

## Why
项目目前使用自建的 `C` / `Accent` 主题 token 与 Material 组件，缺少统一的三方 UI 设计库。引入 TDesign Flutter 作为 UI 设计库，并通过全局自定义主题把 TDesign 的 token 对齐到现有青绿主题与深浅色配色，可在不改变现有界面观感的前提下，为后续使用 TDesign 组件打好基础。

## What Changes
- `pubspec.yaml`：新增依赖 `tdesign_flutter: ^1.1.2`（1.x 要求 Flutter ≥ 3.32 / Dart ≥ 3.8，当前环境 Flutter 3.44.2 / Dart 3.12.2 满足），并将 `environment.sdk` 调整为 `>=3.8.0 <4.0.0` 与之匹配。
- `lib/theme.dart`：新增 TDesign 全局主题构造逻辑。通过官方 `TThemeData.fromJson('shixue', json, darkName: 'shixueDark')` 配置浅色与深色两套 token，颜色映射到现有 `C` 与 `Accent`（青绿）；字体、圆角、间距沿用 TDesign 默认 token，不做覆盖。
- `lib/theme.dart`：提供将 TDesign 主题扩展合并进现有 `ThemeData` 的方法（如 `ThemeData applyTDesignTheme(ThemeData base, {required bool dark})`）。只通过 `ThemeExtension` 写入 `TThemeData`，不使用 `TThemeBuilder.light/dark` 直接替换 `MaterialApp.theme`，避免 TDesign 的 Material 映射覆盖现有背景、字体、按钮、输入框、转场等默认样式。
- `lib/main.dart`：保留现有 `ThemeData(...)` 构造作为基线，将合并后的结果传给 `MaterialApp.theme`；其余参数、`ValueKey(dark)` 重建机制、`C.setDark`、`app.isDark` 切换逻辑全部不变。
- 不迁移任何现有 Material 组件到 TDesign 组件，不改动 `lib/tabs/**`、`lib/shell.dart`、`C`、`Accent`、`kAccents`、`ts()` 及现有布局、间距、动效、交互。
- 新增 `test/tdesign_theme_test.dart`，覆盖 token 映射、现有主题字段不变、深浅模式同步以及 TDesign 组件可正常读取主题。

## Impact
- Affected specs: 全局主题、外观模式（深色 / 浅色 / 跟随系统）
- Affected code:
  - `pubspec.yaml`
  - `lib/theme.dart`
  - `lib/main.dart`
  - `test/tdesign_theme_test.dart`（新增）
- 不受影响：现有页面与组件代码、`C` / `Accent` 色值表、页面转场、布局与动效。

## ADDED Requirements

### Requirement: TDesign 依赖接入
系统 SHALL 通过 `pubspec.yaml` 引入 `tdesign_flutter` 1.x，并保证 `flutter pub get` 在现有依赖（`flutter_slidable`、`record`、`lucide_icons_flutter` 等）下解析成功且无冲突。

#### Scenario: 依赖解析成功
- **WHEN** 开发者在项目根目录执行 `flutter pub get`
- **THEN** `tdesign_flutter` 安装成功，无版本冲突，且现有依赖版本与功能不受影响

### Requirement: TDesign 全局主题 Token 映射
系统 SHALL 提供一套全局 `TThemeData`，同时包含浅色 `shixue` 与深色 `shixueDark` 两套 token，并将其关键颜色映射到现有主题：

| TDesign Token | 深色取值 | 浅色取值 |
|---|---|---|
| `brandColor` | `Accent` 深色主色 `#04D99A` | `Accent` 浅色主色 `#05A97E` |
| `brandColorLight` | 品牌色低透明度 / `C.hero` | 品牌色低透明度 / `C.hero` |
| `brandColorFocus` / `brandColorActive` | `Accent.hover` / `Accent.active` | `Accent.hover` / `Accent.active` |
| `brandColorDisabled` | 品牌色弱化 | 品牌色弱化 |
| `bgColorPage` | `C.bg` | `C.bg` |
| `bgColorContainer` | `C.card` | `C.card` |
| `bgColorComponent` | `C.fill` | `C.fill` |
| `textColorPrimary` | `C.text` | `C.text` |
| `textColorSecondary` | `C.text2` | `C.text2` |
| `textColorAnti` | `Accent.ink` | `Accent.ink` |
| `componentBorder` | `C.line2` | `C.line2` |
| `componentStroke` | `C.line` | `C.line` |
| `errorColor` | `C.red` | `C.red` |
| `warningColor` | `C.amber` | `C.amber` |

- 实现时以 `tdesign_flutter` 1.1.2 默认主题支持的 token 键名为准，JSON 未识别字段由解析器忽略。
- 字体、圆角、间距、字号等非颜色 token SHALL 沿用 TDesign 默认值，不写入覆盖项。
- 若 `fromJson` 返回空，回退到 `TThemeData.defaultData()`，但正常情况下必须命中自定义配置。

#### Scenario: 深色模式 token 正确
- **WHEN** 应用处于深色模式并读取 `Theme.of(context).extension<TThemeData>()`
- **THEN** `brandColor` 为 `#04D99A`，`bgColorPage` 为 `C.bg`，`bgColorContainer` 为 `C.card`，`textColorPrimary` 为 `C.text`

#### Scenario: 浅色模式 token 正确
- **WHEN** 应用处于浅色模式并读取 `Theme.of(context).extension<TThemeData>()`
- **THEN** `brandColor` 为 `#05A97E`，`bgColorPage` 为 `C.bg`，`bgColorContainer` 为 `C.card`，`textColorPrimary` 为 `C.text`

### Requirement: 现有 UI 零回归
系统 SHALL 仅以 `ThemeExtension` 方式向现有 `ThemeData` 附加 TDesign 主题，不得替换或改写现有 Material 主题配置，确保引入 TDesign 后界面观感尽量无变化。

- `MaterialApp.theme` 仍由现有 `ThemeData(...)` 构造结果（`brightness`、`scaffoldBackgroundColor`、`canvasColor`、`primaryColor`、`colorScheme`、`textSelectionTheme`、`splashColor`、`highlightColor`、`materialTapTargetSize`、`pageTransitionsTheme`）决定。
- 不使用 `TThemeBuilder.light(tokens)` / `TThemeBuilder.dark(tokens)` 作为 `MaterialApp.theme` 的完整替代。
- 现有 `C` / `Accent` / `kAccents` / `ts()` 定义与取值不变。
- 现有页面 widget 不做任何样式或组件替换。

#### Scenario: 主题基线字段保持不变
- **WHEN** 应用启动（深色或浅色）
- **THEN** `Theme.of(context)` 中 `scaffoldBackgroundColor`、`colorScheme`、`textSelectionTheme`、`splashColor`、`highlightColor`、`materialTapTargetSize`、`pageTransitionsTheme` 与改造前完全一致，同时 `extensions` 中存在 `TThemeData`

#### Scenario: 现有测试全部通过
- **WHEN** 开发者运行 `flutter test`
- **THEN** 现有全部测试通过，界面文案、结构、交互断言不发生变化

### Requirement: 深浅模式同步
系统 SHALL 在现有外观模式切换（深色 / 浅色 / 跟随系统）触发 `MaterialApp` 重建时，同步注入对应模式的 `TThemeData`。

#### Scenario: 切换浅色模式
- **WHEN** 用户把外观模式从深色切换为浅色（`app.setTheme('light')`）
- **THEN** 重建后的 `ThemeData` 中 `TThemeData` 为浅色 token（`brandColor` 为 `#05A97E`），现有 `C.setDark` 逻辑与界面其余部分不变

#### Scenario: 跟随系统
- **WHEN** 外观模式为跟随系统且系统亮度变化导致 `app.isDark` 改变
- **THEN** `MaterialApp` 重建后 `TThemeData` 与 `app.isDark` 对应，且与现有 Material 主题明暗一致

### Requirement: TDesign 组件全局可用
系统 SHALL 使 TDesign 组件在任意页面通过 `context.tTheme` 自动读取全局自定义主题，无需在每个页面单独包裹主题组件。

#### Scenario: TDesign 组件渲染
- **WHEN** 在应用任意子树中放置 TDesign 组件（如 `TButton`）
- **THEN** 组件正常渲染无异常，其品牌色/背景色来自注入的 `TThemeData`，且不需要额外的 `TDTheme` 包裹

## MODIFIED Requirements

### Requirement: MaterialApp 全局主题构建
现有 `lib/main.dart` 中的 `MaterialApp.theme` 构建 SHALL 改为“现有 `ThemeData` 基线 + 合并 TDesign 主题扩展”的结果；其余参数（`title`、`debugShowCheckedModeBanner`、`home` 等）保持不变。

## REMOVED Requirements
无。
