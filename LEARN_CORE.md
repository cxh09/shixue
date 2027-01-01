# 学习分析核心（learn_core）

在「批改 → 记忆 → 推荐 → 练习 → 答疑」闭环里，补上**知识点级能力估计 + 学习总结 + 错题间隔复习**这一层。
算法来自「学习情况分析」项目（learn.2gck.xyz），这里移植为纯 Dart，无额外依赖。

## 它解决什么

| 原来 | 现在（learn_core） |
|---|---|
| AI 自由文本给「薄弱点」，掌握度按固定幅度加减（`stMarkWeak`） | 知识图先验 + MAP 能力估计：每个知识点一个掌握度 + 区间 + 五态（不会/半会/不熟/待巩固/掌握） |
| 每日一题直接用 `memory.weak` 名字 | 用模型算出的薄弱点（含补漏顺序）作为出题目标 |
| 错题本只有「重练次数」 | SM-2 简化间隔复习：待复习 / N 分钟后复习 / 隔 N 天 / 已稳定；「记住了 / 还不会」自评 |
| 没有「学情总结」 | 规则生成的中文总结 + 结构化数据 + 可直接交给现有 LLM 的提示词 |
| 错题只能靠 AI 举一反三 | 模型可输出「下一步练什么」，并支持按知识点从题库挑练习 |

## 目录

```
lib/learn_core/                 纯 Dart 核心（无 Flutter 依赖，可单独测试）
  learn_math.dart               数学/统计小工具
  learn_graph.dart              知识图（DAG）与图先验
  learn_model.dart              作答模型、Fisher scoring MAP 拟合、δ 校准、后验方差、区间
  learn_select.dart             信息量贪心选题
  learn_diagnose.dart           状态判定、分支汇总、补漏排序、失分归因
  learn_summary.dart            学习总结（文本 + 结构化 + LLM 提示词）、跨会话对比
  learn_mistakes.dart           SM-2 简化间隔复习调度
  learn_core.dart               统一入口：加载数据、匹配知识点、观测日志重放/合并、报告/总结/练习
lib/learn_core_adapter.dart    适配层（纯 Dart）：报告/错题 → 观测；跨学科推断；合并总结/薄弱点/练习计划
lib/learn_core_service.dart    Flutter 壳：从 assets 加载、持久化恢复、供 AppState 调用
lib/state/learn_core.dart      AppState 扩展：模型查询 getter、历史/错题幂等回填
assets/learn_core/             高中四科（数学/物理/化学/生物）知识图 137 点 + 示例题库 148 题
test/learn_core_checks.dart    纯 Dart 自测（62 项断言）
test/learn_core_test.dart      flutter test 入口（转调上者）
test/learn_core_integration_test.dart  AppState 接线测试（错题→总结/练习、SM-2、备份恢复/合并/回填）
tool/learn_core_selftest.dart  独立运行自测（不需要 pub get）
```

## 数据流

```
单题批改完成（lib/state/correct.dart）
   ├─ 旧逻辑：stApplyWeakPoints → memory.points（保留，供 AI 上下文/旧 UI）
   └─ 新逻辑：pushHistory 之后 learnCore.ingestReport(knowledge, weakPoints, ratio, id: 'hist:<historyId>')
                → 用知识点名字匹配图谱（精确/包含）
                → 每个知识点一条观测（≥0.85 对；0.6–0.85 薄弱点错；<0.6 全错）
                → 追加到观测日志（幂等；itemId = report:hist:<historyId>）
                → 重放日志：fit → δ → 后验方差 → 状态 → 补漏 → 总结

存入错题本（lib/state/ui_settings.dart saveMistake）
   └─ learnCore.ingestMistake(knowledge, weakPoint, ...) → 涉及知识点记“错”（itemId = mistake:<id>）
   └─ 批量存入（saveMistakesBatch）逐题走 saveMistake，同样入库

错题本复习
   └─ “记住了 / 还不会” → markMistakeReview → SM-2 更新 dueAt/interval/ease/correctStreak

记忆页（lib/tabs/daily.dart MemoryPane）
   └─ 学情总结（算法）：总结文本（含建议）+ 薄弱点 chip + 今日到期错题数
   └─ 「按薄弱点换一批题」：关闭记忆页 → 切到每日页 → nextDaily()（内部用模型薄弱点）

每日一题（lib/state.dart dailyList / lib/state/ui_settings.dart nextDaily）
   └─ learnCore.dailyWeak() 优先，无数据时退回 memory.weak；并用于 q.weak 标记（精确/包含匹配）

持久化
   └─ 观测日志写入 stSnapshot() 的 learnCore 字段；启动时 stLoad → progressFromJson 恢复，加载资产后重放
   └─ 备份统一走 buildBackupJson / importBackupText（文件导出导入、二维码、蓝牙、自动备份共用）：
        · 导出：有日志时带 learnCore
        · 整体导入（新机 / replace）：清空本机模型日志后从备份恢复
        · 合并导入（本机已有数据）：本机观测保留，按 itemId 合并备份里的观测
   └─ 以上路径都不含图片，learnCore 只增加很小的观测日志

回填（lib/state/learn_core.dart stBackfillLearnCore）
   └─ 启动时、导入后调用；用单题批改历史（kind=single）与错题本补全缺失观测
   └─ 与实时写入共用 itemId 方案：历史 = report:hist:<historyId>，错题 = mistake:<id>
   └─ 按 itemId 去重、按学科聚合后只重算一次；重复启动/重复回填不会重复记
   └─ 旧备份没有 learnCore 时：整体导入清空后由导入的错题/历史回填；合并导入时只补新增记录
```

## 在 App 里的落点

| 位置 | 改动 |
|---|---|
| `lib/models.dart` `MistakeEntry` | 新增 `dueAt / interval / ease / correctStreak` 与 `isDue / isSteady`（旧数据缺字段时自动视为立即到期） |
| `lib/state.dart` | `learnCore` 服务字段；`init()` 加载资产并回填；`progressFromJson` 恢复；`stSnapshot` 持久化；`dailyList` 用模型薄弱点标记；import/export 扩展分片；新增 `state/learn_core.dart` 的 import/export |
| `lib/state/learn_core.dart`（新增） | `dueMistakeCount / learnSummaryText / learnWeakKps / learnPracticePlan / learnPractice`；`stBackfillLearnCore` 历史+错题幂等回填 |
| `lib/state/correct.dart` | 单题批改写入观测（`hist:<historyId>`），随后再保存 |
| `lib/state/ui_settings.dart` | `nextDaily` 优先用模型薄弱点；`saveMistake` 记观测并初始化到期时间；`markMistakeReview` 做 SM-2 调度 |
| `lib/state/storage.dart` | `buildBackupJson` 带 `learnCore`；`importBackupText` 解析/整体恢复/合并、导入后回填；`clearAllData` 清模型；`stHasLocalUserData` 计入模型日志 |
| `lib/tabs/daily.dart` `MemoryPane` | 新增「学情总结（算法）」区：总结文本、薄弱点、到期错题提示、「按薄弱点换一批题」按钮 |
| `lib/tabs/daily.dart` `_MistakeBook` | 错题卡显示「待复习 / N 分钟后复习 / 隔 N 天 / 已稳定」（到期优先），新增「记住了 / 还不会」自评；头部显示今日待复习数 |
| `pubspec.yaml` | 逐个注册 `assets/learn_core/` 下 9 个数据文件（subjects + 4 知识图 + 4 题库） |
| `lib/learn_core_service.dart` | 资产加载失败时静默降级；提供 `observationCount / merge` 等 |
| `lib/learn_core/learn_core.dart` | 新增 `ingestMany`（批量写入只重算一次）与 `merge`（合并备份快照） |

## 数据替换

`assets/learn_core/subjects.json` 沿用「学习情况分析」的学科注册表；`knowledge/*.json` 是知识图（节点 + 前置），`items/*.json` 是题库（每题 `cov[].kp` 挂知识点；单选有 `options/answer`，分步题有 `parts`）。
换成自己的知识图/题库时保持字段一致即可；`LearnCoreService._subjectIds` 里列出要加载的学科 id。
注意：新增学科时还要在 `pubspec.yaml` 的 `assets:` 下登记对应的知识图与题库文件（目前是显式逐个文件列出，不依赖目录递归）。

## 测试

```bash
# 不需要 pub get，直接跑纯 Dart 自测（62 项）
dart tool/learn_core_selftest.dart

# 装好依赖后接进 flutter test（当前锁要求 Flutter ≥3.44 / Dart ≥3.12）
flutter test test/learn_core_test.dart test/learn_core_integration_test.dart
```

自测覆盖：知识图先验、知识点匹配、批改/错题 → 观测、幂等去重、得分率规则、跨学科推断、报告/总结/补漏、练习推荐、日志序列化与重放、批量写入/合并快照、SM-2 调度、fit/选择/后验区间、适配层合并输出、薄弱点名称包含匹配。

`test/learn_core_integration_test.dart` 覆盖 Flutter 侧接线：从测试资产包加载四科数据、存错题后生成学情总结/薄弱点/练习计划、按知识点查练习、SM-2 三连对与答错重置、快照包含模型日志、备份整体恢复、导入「不含 learnCore 的旧备份」时从错题本回填、合并导入时保留双方观测、历史单题回填（含三档判定）与重复回填幂等。

## 已知限制

- **知识点匹配是字符串启发式**（精确/包含）。AI 写的知识点名如果与图谱叫法差别大，会匹配不上；未匹配名字记录在 `unmappedNames()`（最多 40 条），后续可加同义词表或让 AI 按图谱名输出。
- **观测来源有限**：单题批改（`SingleReport`）与错题本条目会进入模型；**整卷批改**只有失分原因、没有逐题知识点，暂不参与（后续可从 `ReportItem.knowledge/weakPoints` 补）。
- **同一道题可能记两次**：批改时按得分率记一次；之后存入错题本会再记一次“错”。语义上视为两次独立信号，若不想重复可在 `saveMistake` 里删掉 `ingestMistake`。
- **回填与历史固化**：观测日志按 itemId 幂等，重复启动/导入不会重复记；但删除错题或历史不会撤销已写入的观测（清空全部数据、整体导入替换或日志超出每科 400 条上限被裁剪时才会消失）。
- **一次批改只有 1–2 个知识点观测**：掌握度与区间要多条记录才稳定，刚接入时数字只供参考。
- **错题本复习依赖自评**（记住了/还不会），不是自动判分。
- **练习推荐用示例题库**（高中四科）；换成学校/自己的题库效果更好。拍照识别（`server/`）未接进本 App。
- **尚未做独立练习页**：`learnPracticePlan` / `learnPractice` 已暴露在 `AppState`，UI 目前只用了「按薄弱点换一批题」（走每日一题/现有题库）。
- **验证环境**：当前锁要求 `dart >=3.12.0`、`flutter >=3.44.0`；本机验证使用 Flutter 3.50.4 / Dart 3.14.4（装在 `E:\flutter-3.50.4`，不进仓库）。该 SDK 下 `flutter pub get` 会新增/升级 8 个与 Flutter SDK 匹配的传递依赖（clock / intl / listen / matcher / meta / stack_trace / test_api / vector_math）；为保持分支干净，本次提交未包含 `pubspec.lock` 改动，合入后请用项目实际使用的 Flutter 版本跑一遍。验证结果：改动/新增文件 `dart analyze` 为 **0 error / 0 warning / 0 新增 info**；`flutter test` 全量 **493 项通过**（含新增的 62 项纯 Dart 自测与 2 个 `AppState` 接线测试）。
