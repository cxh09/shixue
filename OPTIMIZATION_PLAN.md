# 拾学 AI · 学习闭环优化方案

> 目标：把「批改 → 记忆 → 推荐 → 练习」从断链改成真闭环。
> 原则：不动 `UI_DESIGN.md` 的硬约束；旧备份可导入；每组改动可独立验收、独立回滚。
> 行号以当前版本为准，改动后以符号名为准。建议版本 1.8.8 → 2.0.0。

---

## 阶段总览

| 阶段 | 主题 | 解决的问题 | 涉及文件 | 风险 |
| --- | --- | --- | --- | --- |
| P0-1 | 重写 Memory | 薄弱点是假清单、只进不出 | models.dart / state.dart / llm.dart / engine.dart | 中（序列化迁移） |
| P0-2 | 推荐引擎重做 | 6 题轮播、无答案、练不到薄弱点 | engine.dart / state.dart / daily.dart / llm.dart | 中 |
| P0-3 | 图片进上下文 | 拍照后讲题/相似题是瞎的 | state.dart / llm.dart | 低 |
| P0-4 | 示例与统计隔离 | 假分数污染统计和历史 | state.dart / models.dart / correct.dart | 低 |
| P1-1 | 整卷拍照 | 整卷只能手打 | models.dart / correct.dart / llm.dart / native 层 | 中 |
| P1-2 | 练习回写 | 练完不回写掌握度 | models.dart / state.dart / correct.dart | 中 |
| P1-3 | 能力门控 | Dify 静默降级 | state.dart / overlays.dart / mine.dart | 低 |
| P2 | 体验细节 | 反馈造假、返回丢栈、存储悄悄删图 | 多文件 | 低 |

---

## P0-1 重写 Memory：从字符串清单到掌握度模型

**现状**
- `models.dart:185` `Memory.weak` 是 `List<String>`，只存知识点名字。
- `state.dart:1263` 批改后 `report.knowledge.take(2)` 无条件写入；`:1368` 整卷同理；`:1565` 讲题结束再写一次。
- `state.dart:628 _addWeak` 只判空和去重，永无移除路径。

**改法**

1. 新增数据结构（`models.dart`）：

```dart
class WeakPoint {
  String kp;           // 知识点
  double mastery;      // 0..1，掌握度
  int seen;            // 被标记次数
  int solved;          // 练对次数
  String lastAt;       // ISO8601
  String? originId;    // 关联的历史记录 id

  WeakPoint({required this.kp, this.mastery = 0.4, this.seen = 1,
             this.solved = 0, this.lastAt = '', this.originId});

  bool get isWeak => mastery < 0.75;

  factory WeakPoint.fromJson(Map<String, dynamic> j) => WeakPoint(
    kp: _s(j['kp']),
    mastery: _d(j['mastery'], 0.4).clamp(0.0, 1.0),
    seen: _i(j['seen'], 1),
    solved: _i(j['solved']),
    lastAt: _s(j['lastAt']),
    originId: j['originId'] == null ? null : _s(j['originId']),
  );

  Map<String, dynamic> toJson() => {
    'kp': kp, 'mastery': mastery, 'seen': seen, 'solved': solved,
    'lastAt': lastAt, if (originId != null) 'originId': originId,
  };
}
```

2. `Memory` 加 `List<WeakPoint> points`，保留兼容 getter：

```dart
List<String> get weak =>
    points.where((p) => p.isWeak).map((p) => p.kp).toList();
```

`Memory.fromJson` 迁移逻辑：
- 若 `j['points']` 是 List → 正常解析；
- 否则若旧 `j['weak']` 是 `List<String>` → 每项转 `WeakPoint(kp: x, mastery: 0.4, seen: 1)`；
- `toJson` 同时写 `points`，旧 `weak` 字段保留写出（兼容旧版本读取）。

3. `state.dart` 替换 `_addWeak` 为三个语义明确的方法：

```dart
void _markWeak(String kp, {double ratio = 0, String? originId}) {
  if (kp.trim().isEmpty) return;
  final i = memory.points.indexWhere((p) => p.kp == kp);
  if (i < 0) {
    memory.points.insert(0, WeakPoint(
      kp: kp, mastery: (1 - ratio).clamp(0.2, 0.7), originId: originId,
      lastAt: DateTime.now().toIso8601String()));
  } else {
    final p = memory.points[i];
    p.mastery = (p.mastery - (ratio >= 0.85 ? 0.05 : 0.2)).clamp(0.0, 1.0);
    p.seen += 1;
    p.lastAt = DateTime.now().toIso8601String();
    memory.points.removeAt(i);
    memory.points.insert(0, p);
  }
  if (memory.points.length > 12) memory.points.removeLast();
  _saveAll();
}

void _markProgress(String kp, {double delta = 0.3}) {
  final p = memory.points.where((x) => x.kp == kp).firstOrNull;
  if (p == null) return;
  p.mastery = (p.mastery + delta).clamp(0.0, 1.0);
  p.solved += 1;
  p.lastAt = DateTime.now().toIso8601String();
  _saveAll();
}
```

4. **关键语义修正**：不再把 `report.knowledge`（"考查了什么"）当薄弱点。
   - `llm.dart:503` 单题批改 prompt 的 JSON 结构新增字段 `weakPoints: ["本次作答暴露的薄弱知识点，没有则空数组"]`，并强调"只填学生做错Step相关的知识点，不要填纯考查点"。
   - `engine.dart normalizeReport` 解析 `weakPoints` 到 `SingleReport.weakPoints`（新字段，旧报告为空）。
   - `state.dart runSingle` 改为：`for (final k in report.weakPoints.take(2)) _markWeak(k, ratio: report.ratio);`。
   - 若模型未返回 `weakPoints`（旧模型/旧历史），回退到 `errors.first.title` 与 `knowledge` 的交集；仍无则不标记——**宁可不标，不可乱标**。
   - `runExam` 同理用 `report.causes.take(2).map((c) => c.name)`，但只在 `c.lose > 0` 时标。
   - `endSession` 删除 `_addWeak(r.knowledge[0])`，改为读 `sum.level`：含"已基本掌握"→对首个知识点 `_markProgress`；含"需巩固"→`_markWeak`。

**验收**
- 全对的题批改后：`weak` 不增加。
- 同一知识点连续做对 3 次后：从薄弱页消失（mastery >= 0.75）。
- v1.8.8 备份导入后：不崩溃，旧 `weak` 转为 mastery=0.4 的点。
- 测试：新建 `test/memory_mastery_test.dart`，覆盖迁移、升降级、上限裁剪。

---

## P0-2 推荐引擎重做

**现状**
- `engine.dart:86 kDailyPoolRaw` 只有 6 道数学题；`state.dart:190 dailyList` 按 `offset % 6` 取连续 3 道，`nextDaily` 每次 +3 → 只有两组轮换。
- `state.dart:1625 practiceWeak` 在 6 题池里按 `q.kp == w` 精确匹配，几乎必然失败。
- 题卡只有题干，没有答案/解析；练完无法自查。

**改法**

1. 扩充题库（`engine.dart`）：把 `kDailyPoolRaw` 扩到 20~24 题，字段增加 `subject`、`answer`、`analysis`。建议配比：数学 10、物理 4、化学 3、生物 3、英语 2、语文 2。用 AI 批量生成后人工校对，固化为常量（不要运行时依赖 API）。
   - `DailyQuestion` 同步加 `subject / answer / analysis` 三个字段及 JSON 读写。

2. 新增纯函数选算法（`engine.dart`，便于单测）：

```dart
List<DailyQuestion> pickDaily({
  required List<DailyQuestion> pool,
  required Memory memory,
  required Set<String> recentStems,
  int count = 3,
}) {
  final rand = Random();
  final out = <DailyQuestion>[];
  final weakKps = memory.points.where((p) => p.isWeak)
      .map((p) => p.kp).toList();

  // 1) 每个薄弱知识点优先取 1 题，按 mastery 从低到高
  for (final kp in weakKps.take(2)) {
    final c = pool.where((q) => q.kp.contains(kp) || kp.contains(q.kp))
        .where((q) => !out.any((o) => o.stem == q.stem))
        .where((q) => !recentStems.contains(q.stem.substring(0, 12)))
        .toList();
    if (c.isNotEmpty) out.add(c.first);
  }
  // 2) 学科轮转补齐，避免清一色数学
  final subjects = pool.map((q) => q.subject).toSet().toList()..shuffle(rand);
  for (final s in subjects) {
    if (out.length >= count) break;
    final c = pool.where((q) => q.subject == s)
        .where((q) => !out.any((o) => o.stem == q.stem))
        .where((q) => !recentStems.contains(q.stem.substring(0, 12)))
        .toList();
    if (c.isNotEmpty) out.add(c.first);
  }
  // 3) 仍不足则全池补齐
  for (final q in pool..shuffle(rand)) {
    if (out.length >= count) break;
    if (!out.any((o) => o.stem == q.stem)) out.add(q);
  }
  return out.take(count).toList();
}
```

3. `state.dart`：
   - `dailyList` 在无 AI 结果时改调 `pickDaily`，`recentStems` 从 `history` 最近 7 天的 `form` 提取题干前 12 字。
   - `nextDaily`：不再 `offset + 3`，改为重新 `pickDaily` 并保证与当前三题不重复；`offset` 字段保留但仅作兼容。
   - `Llm.daily(settings, memory.points, dailyPool())` 改为传完整点列表（含 mastery），prompt 要求返回 `subject / answer / analysis`，`normalizeDailyList` 解析。
   - `practiceWeak`：包含匹配 + 学科匹配；匹配不到时若有 API 则调 `Llm.daily(..., focus: w)` 现场生成 1 题并直接填入表单；无 API 时用模糊匹配兜底，提示文案说明"本地题库无精确匹配，已用相近题目"。

4. `daily.dart` 题卡增加折叠答案：沿用 `CardBox`，加一个"查看参考答案"文字按钮，点击后展开 `MdText(q.answer)` + `MdText(q.analysis)`。默认收起，避免一进来就看到答案。弱题卡保持青绿描边。

5. 统计三格改为「连续天数 / 待复习 / 薄弱点」，其中"待复习" = `points` 中 `lastAt` 超过 7 天且 `isWeak` 的数量。点它跳到薄弱页并按 `lastAt` 排序。

**验收**
- 连续点 5 次「换一批」，三题组合不重复（除题库不足时）。
- 薄弱点里的知识点，在本地题库有覆盖时 100% 能「去练习」。
- 题卡答案默认不可见；展开后可见解析。

---

## P0-3 图片进入讲题与相似题上下文

**现状**
- `state.dart:1412 buildTutorContext()` 只读 `question / answer / rubric` 三个文本字段，纯图片时写死"（图片题目，文字未提供）"。
- `llm.dart:625 tutor` 接 `String context`；`:557 similar` 也不传图。

**改法**

1. `state.dart`：把 `buildTutorContext()` 拆成两部分：
   - `buildTutorText()`：保留现有文本拼接与 `cut()` 裁剪逻辑。
   - `buildTutorParts()`：返回 `List<Map<String, dynamic>>`，结构同 `Llm.single` 里的 parts：
     - 第 0 项：`{'type':'text','text': buildTutorText()}`
     - 若 `qImg` 非空：加 `{'type':'image_url','image_url':{'url': qImg}}`，前面另插一条 text part 标注"这是题目照片"
     - 若 `aImg` 非空：同理标注"这是手写作答照片"

2. `llm.dart`：
   - `tutor(Settings s, List<Map<String,dynamic>> contextParts, List<ChatMsg> chatMsgs, String text, ...)`：把 `contextParts` 作为一条 user content 插入 msgs 最前（在历史对话之前），历史消息里的学生图片沿用 `Llm.ask` 的多模态写法。
   - `similar(Settings s, SingleReport r, SingleForm f, ...)`：若 `f.qImg` 非空，user content 改为 parts 数组，text 里写"题干以图片为准"，并追加 image_url。
   - prompt 补一句"题目以图片为准，不要编造图片中不存在的条件"。

3. 保留文本兜底：无图片时 parts 退化为纯文本，行为不变。

**验收**
- 只上传图片、三个文本框全空 → 走完批改 → 讲题首轮回复能提到题目里的具体函数/条件（人工抽检 10 题）。
- 相似题与题干知识点一致，不出现"按知识点猜题"的空泛表述。
- 既有文本流程的测试（`test/llm_test.dart`、`test/input_error_test.dart`）不回归。

---

## P0-4 示例结果与真实统计隔离

**现状**
- `state.dart:1237` 未配置 API 或调用失败 → `mockSingleReport`；仍执行 `memory.checked += 1`、`_touchStudy()`、`_addWeak`、`pushHistory`。
- `:1355` 整卷用 `defaultExamReport()`，同样计入历史与统计。
- 报告页只有灰色小字 `OfflineNote`，大号分数视觉压制提示。

**改法**

1. 复用已有的 `report.offline` 字段作为"示例"判据，不需要新字段。

2. `runSingle` / `runExam` 中 `offline == true` 时：
   - 跳过 `memory.checked += 1`、`_touchStudy()`、任何 `_markWeak`。
   - 不 `pushHistory()`（避免假数据进历史），`currentId` 保持空。
   - 仍展示报告，但报告页顶部插入醒目提示卡（复用 `InputErrorNote` 样式但改琥珀色）：
     `"示例结果 · 未接入 AI，本次分数与诊断均为演示内容，不计入学习统计"` + 右侧「去接入」按钮跳 `openSettings()`。
   - `OfflineNote` 保留在评语下方作为补充说明。

3. `daily.dart` 统计三格：当 `memory.checked == 0 && history.isEmpty` 时显示 0，副标题写"接入 AI 后开始累计"。

4. `overlays.dart _ProductsSheet` 若历史为空，空态文案改为"还没有真实批改记录（示例结果不会保存）"。

**验收**
- 未配 API 连续批改 3 次：连续天数 = 0、已批改 = 0、薄弱点 = 0、历史页为空。
- 配好 API 后批改一次：三项统计正常 +1。
- 调用失败回退示例时：有 toast + 报告页醒目卡，双重提示。

---

## P1-1 整卷批改支持拍照

**现状**：`ExamForm` 只有 `answers / rubric`；`correct.dart:315` hint 明写"整卷批改目前仅支持文字"。

**改法**

1. `models.dart ExamForm` 增加 `List<String> pageImages`，JSON 读写。建议最多 9 张。

2. `correct.dart _InputView` 整卷分支增加横向图片网格（复用 `_UploadTile` 的点击拍照/相册逻辑，改为可添加多张、每张可删）；`examAnswersField` 改为非必选，hint 改"可拍照上传整卷，或按题号粘贴作答"。

3. `state.dart`：
   - 新增 `pickExamImages({required String source})`；
   - `runExam` 校验改为 `answers.trim().isEmpty && exam.form.pageImages.isEmpty` 才拦截；
   - Dify 模式下有图时提前拦截（沿用单题的提示逻辑）。

4. `llm.dart exam`：有图时把 text + 每张 image_url 组成 parts，`model: s.imageModel`；prompt 增加"逐页识别试卷照片上的题目与手写作答，结合评分回执给分"。

5. 存储：`state.dart _saveAll` 超限剥离逻辑扩展到 `pageImages`；`exportData` 的 `includeImages=false` 分支同样剥离。

6. `Native.pickImage` 增加压缩参数（长边 1600、quality 80），在 `native.dart` 与平台侧同步；避免 9 张原图瞬间撑爆 1.8MB 上限。若平台改动成本高，可先在 Dart 侧用 `ui` 解码重编码（注意 Web 端兼容，走条件分支）。

**验收**
- 拍 3 页卷子、不填文字可完成批改并得到逐题分数。
- 保存后 `statsKb` 不超 1.8MB；超限时 toast 明确告知"旧记录图片已清理"。

---

## P1-2 练习闭环回写

**现状**：`practiceSimilar / practiceDaily` 走 `_fillSingleWithStem` → `resetSingle()`、`currentId = ''`，练完与来源题无任何关联。

**改法**

1. `models.dart SingleForm` 增加 `String? originId`、`String? originKind`（`similar` / `daily` / `weak`）；JSON 读写。

2. `state.dart _fillSingleWithStem(String stem, String tip, {String? originId, String? originKind})`：填入时带上来源，不再清空已存在的 `currentId` 关联（新记录由 `runSingle` 生成）。

3. `runSingle` 写入 `HistoryEntry` 时带上 `originId / originKind`；完成后：
   - 若 `originId != null`，对来源关联的知识点调 `_markProgress(kp, delta: report.ratio >= 0.85 ? 0.35 : 0.1)`；
   - 若 `report.ratio >= 0.85` 且 `report.weakPoints` 为空，对 `originKind == 'weak'` 的点直接 `_markProgress`。

4. 报告页（`correct.dart _SingleReportView`）底部固定栏上方加一行"这次真的掌握了吗？"两个按钮：「已掌握」「还要练」：
   - 已掌握 → `_markProgress(首个知识点, delta: 0.3)`；
   - 还要练 → `_markWeak(首个知识点, ratio: report.ratio)` 并提示"已提高该知识点在每日推荐中的优先级"。
   - 用户自评优先于 AI 的 `summary.level`。

5. `endSession` 的 `sum.level` 不再直接改 mastery，仅作为摘要文本展示。

**验收**
- 从薄弱点练一道题并自评"已掌握"：薄弱页数减少或 mastery 上升（开发者选项可查看日志验证）。
- 历史记录卡显示"练习自 XX"副标题。

---

## P1-3 Dify 能力门控

**现状**：Dify 只支持单题；整卷强制示例、答疑不支持图片、每日不支持 AI 出题、讲题走 mock，但入口都长得一样，点了才知道。

**改法**

1. `state.dart` 新增：

```dart
String capability(String feature) {
  // 返回 'ok' | 'llmOnly' | 'imageOnly' | 'setup'
  final ready = settings.ready;
  if (feature == 'single') return settings.mode == 'dify' ? (settings.difyReady ? 'noImage' : 'setup') : (settings.llmReady ? 'ok' : 'setup');
  if (feature == 'exam' || feature == 'tutor' || feature == 'daily' || feature == 'askImage') {
    return settings.mode == 'dify' ? 'llmOnly' : (settings.llmReady ? 'ok' : 'setup');
  }
  return 'ok';
}
```

2. `correct.dart / daily.dart / ask.dart`：入口和上传区根据 capability 显示灰色角标（"仅大模型 API" / "Dify 不支持图片"），点击弹统一说明并给「去模型接入」按钮。不再让用户走完流程才看到示例。

3. `overlays.dart _SettingsSheet` Dify 模式顶部加醒目说明卡："Dify 工作流目前仅接入单题批改；整卷、讲题、每日出题需切换大模型 API"。

4. `needsSetup` 拆成 `needsLlm`（整卷/讲题/每日/答疑图片用）与 `needsSetup`（单题用），`SetupBanner` 文案随之变化。

**验收**
- Dify 模式下整卷入口有明显灰标，点击不再静默出示例。
- 两种模式切换后各入口状态立即刷新。

---

## P2 体验细节（低风险、可穿插）

| 项 | 现状 | 改法 |
| --- | --- | --- |
| 反馈造假 | 点赞/点踩 toast "我们会继续改进"，无上报 | 文案改「已记录到本机」；或在设置里加「导出反馈」把反馈文本进备份 |
| 返回丢栈 | `switchTab` 清空 `navStack` | 改为 `Map<String, List<NavSnap>>` 按 tab 分栈；从报告去练习前若表单有未提交内容，弹确认 |
| 存储悄悄删图 | 超限直接剥离，用户不知情 | 剥离时 toast 明确告知；历史上限 20 改设置项（10/20/50） |
| 备份语义 | 导入保留本机 Key、导出不含 Key | 在 `_DataSheet` 对应按钮下写明，避免用户以为丢配置 |
| 语音 | 30 秒上限无提示 | 遮罩显示倒计时；答疑页语音识别后是否直接发送做成设置项 |
| 打字机 | 长答案固定 28ms×step，最长约 7 秒 | >600 字直接整段显示，不逐字；保留流式输出原样 |
| 草稿恢复 | 输入中途退出即丢失 | `SingleForm / ExamForm` 写入 `_snapshot`，启动恢复；注意体积与离线示例隔离 |

---

## 明确不建议做

- **不接云后端**：API Key 留在本机对个人项目最省事，也避免密钥托管风险。
- **不做服务端题库**：本地 JSON + 备份导出足够，高三场景下同步收益低。
- **不一次性重构 UI**：`UI_DESIGN.md` 的硬约束（720dp 列宽、分段控件、选择面板规范、AI 声明）继续遵守，本方案只加组件不改规范。
- **不追新模型特性**：Dify 能力缺口用门控解决，而不是硬塞 workflow。

---

## 验收命令

```bash
flutter analyze
flutter test
```

新增测试建议：
- `test/memory_mastery_test.dart` — 迁移、掌握度升降、裁剪
- `test/daily_pick_test.dart` — 去重、薄弱优先、学科轮转
- `test/offline_isolation_test.dart` — 示例不进统计/历史
- `test/exam_image_test.dart` — 整卷拍照输入与多模态请求构造
- `test/capability_test.dart` — Dify / LLM 能力门控

每完成一个 P0 项跑一次全量测试，避免迁移类改动叠加后难定位。
