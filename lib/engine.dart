import 'dart:convert';
import 'models.dart';

/* ============================================================
 * 拾学 AI · 本地示例引擎 & 结果归一化
 * ============================================================ */

/// AI 明确反馈「上传内容有问题、无法识别」时抛出。
/// 与网络/格式错误不同，这类错误不应回退为本地示例结果（那等于硬编），
/// 而应把 AI 的说明原样呈现给用户并引导重新上传。
class InvalidInputException implements Exception {
  final String message;
  InvalidInputException(this.message);
  @override
  String toString() => message;
}

/// 从模型返回的 map 中提取「上传异常」说明。error 字段非空即视为无法识别。
String? invalidInputMessage(dynamic o) {
  if (o is! Map) return null;
  final m = Map<String, dynamic>.from(o);
  String? raw;
  for (final k in const ['error', 'inputError', 'invalidInput']) {
    if (m.containsKey(k) && m[k] != null) {
      raw = m[k].toString().trim();
      break;
    }
  }
  if (raw == null || raw.isEmpty) return null;
  // 模型偶尔会把 error 写成对象/数组，扁平化避免展示 [object Object]
  if (m['error'] is Map) {
    final e = Map<String, dynamic>.from(m['error'] as Map);
    raw = (e['message'] ?? e['msg'] ?? e['detail'] ?? raw).toString().trim();
  }
  return raw.isEmpty ? null : raw;
}

const List<String> kQuickAsks = ['第 1 步为什么这么想？', '解题中途遇到困难', '请再出一道同类变式题', '这道题的母题模型是什么？'];

class AskSuggest {
  final String text;
  final String tag;
  const AskSuggest(this.text, this.tag);
}

const List<AskSuggest> kAskSuggests = [
  AskSuggest('用导数判断单调性的步骤是什么？', '导数 · 图像对照'),
  AskSuggest('如何绘制二次函数 y=x²-2x-3 的图像？', '函数图像 · Python 作图'),
  AskSuggest('洛必达法则的适用条件是什么？', '易错点辨析'),
  AskSuggest('如何记忆细胞呼吸的三个阶段？', '生物 · 记忆框架'),
];

const String kWarmWelcome = '你好，我是拾学 AI。\n如有不理解的知识点或错题思路，可直接向我提问——支持文字和图片。也可点击下方问题快速开始。';

const String kIntroText =
    '把不会的题，变成会做的题。\n上传题目与你的作答，AI 会给出分数、错因分析、相似题和讲题；也可直接在下方输入框输入题目。';

const String kContractText = '''[输入 inputs]
question   题目文本
answer     作答文本
rubric     评分细则（可空）

[输出 outputs.result]  JSON 字符串
{
  "score": 6,
  "fullScore": 12,
  "isEstimate": false,
  "comment": "总评",
  "knowledge": ["知识点"],
  "errors": [{"title": "", "detail": ""}],
  "similar": [{"stem": "", "kp": "", "level": ""}],
  "tips": ["建议"]
}''';

final SingleForm kSampleSingle = SingleForm(
  question: '已知函数 f(x) = x³ − 3x² + 1，求 f(x) 的单调区间。',
  answer: "解：f'(x) = 3x² − 6x = 3x(x − 2)。\n令 f'(x) > 0，得 0 < x < 2；\n令 f'(x) < 0，得 x < 0 或 x > 2。\n所以 f(x) 的单调递增区间为 (0, 2)，单调递减区间为 (−∞, 0)∪(2, +∞)。",
  rubric: "满分 12 分：正确求导 3 分；正确解出 f'(x)>0 与 f'(x)<0 各 2 分；正确写出单调区间 4 分；区间书写规范（不用并集、端点开闭正确）1 分。",
);

final ExamForm kSampleExam = ExamForm(
  answers: "1. B\n2. C\n3. y = 2x + 1\n4. 解：f'(x)=3x²−3a，讨论 a>0、a=0 两种情况……\n5. 解：f'(x)=3x²−6x，单调递增区间 (−∞,0)∪(2,+∞)，单调递减区间 (0,2)。",
  rubric: '1–2 单选各 5 分；3 填空 5 分；4–5 解答各 15 分，按步骤给分（求导 4 分、讨论/符号判断 5 分、结论 6 分）。',
);

const List<Map<String, String>> kDailyPoolRaw = [
  {'id': 'q1', 'kp': '导数与单调性', 'stem': '已知函数 f(x) = x³ − 3x，求 f(x) 的单调区间与极值。', 'level': '★★★☆☆', 'time': '6 分钟'},
  {'id': 'q2', 'kp': '复合函数求导', 'stem': '求函数 y = ln(2x + 1) 的导数，并求曲线在 x = 0 处的切线方程。', 'level': '★★☆☆☆', 'time': '5 分钟'},
  {'id': 'q3', 'kp': '数列·错位相减', 'stem': '已知数列 {aₙ} 满足 aₙ = (2n − 1)·2ⁿ，求其前 n 项和 Sₙ。', 'level': '★★★★☆', 'time': '8 分钟'},
  {'id': 'q4', 'kp': '立体几何·线面角', 'stem': '在正方体 ABCD-A₁B₁C₁D₁ 中，求直线 A₁C 与平面 ABCD 所成角的正弦值。', 'level': '★★★☆☆', 'time': '6 分钟'},
  {'id': 'q5', 'kp': '解三角形', 'stem': '在 △ABC 中，a = 2，b = √3，B = 60°，求角 A 与边 c。', 'level': '★★☆☆☆', 'time': '5 分钟'},
  {'id': 'q6', 'kp': '含参分类讨论', 'stem': '讨论函数 f(x) = x³ − 3ax + 1（a∈R）在 R 上的单调性。', 'level': '★★★★☆', 'time': '9 分钟'},
];

List<DailyQuestion> dailyPool() =>
    kDailyPoolRaw.map((m) => DailyQuestion(id: m['id']!, kp: m['kp']!, stem: m['stem']!, level: m['level']!, time: m['time']!)).toList();

String shortStem(String? s, [int n = 24]) {
  final t = s ?? '';
  if (t.length <= n) return t;
  return '${t.substring(0, n)}…';
}

/* ---------------- 示例报告 ---------------- */
SingleReport derivativeReport(bool isEstimate) => SingleReport(
      topic: 'derivative',
      score: isEstimate ? 7 : 6,
      fullScore: 12,
      isEstimate: isEstimate,
      comment:
          '解题起点正确，导数计算准确。但「f\'(x) 的符号 → 单调性」的对应关系写反，导致增、减区间整体颠倒；此外单调区间之间不能使用并集符号，这是阅卷中的高频扣分点。',
      errors: [
        ReportError(
            title: '导数符号与单调性对应颠倒',
            detail:
                "f'(x) > 0 对应单调递增，f'(x) < 0 对应单调递减。所求 3x(x−2) > 0 的解集为 x < 0 或 x > 2，对应「增区间」，而非答案中所写的减区间。"),
        ReportError(
            title: '解一元二次不等式时结论取反',
            detail:
                "3x(x−2) > 0 属于「大于取两边」：x < 0 或 x > 2；3x(x−2) < 0 属于「小于取中间」：0 < x < 2。建议绘制导数符号表（穿根法）并复核。"),
        ReportError(
            title: '单调区间不能用并集符号连接',
            detail: '单调区间之间应用逗号或「和」并列，写成 (−∞, 0)∪(2, +∞) 会被判不规范（并集表示集合，不表示单调性）。'),
      ],
      knowledge: ['导数与单调性', '一元二次不等式', '单调区间规范书写'],
      tips: [
        "在两个区间之间标出导数符号：f'(x) 在 x<0 时为正，在 0<x<2 时为负，在 x>2 时为正，依据符号表书写区间即可避免写反。",
        '可记忆口诀：「导数正，原函数增；导数负，原函数减」，书写结论前请核对。',
        '单调区间之间用「，」并列，如「递增区间为 (−∞, 0) 和 (2, +∞)」，避免使用 ∪。',
      ],
      similar: [
        SimilarQuestion(stem: '求函数 f(x) = x³ − 3x 的单调区间与极值。', kp: '导数与单调性', level: '基础 · 同型'),
        SimilarQuestion(stem: '求函数 f(x) = 2x³ − 6x² + 7 的单调递减区间。', kp: '三次函数求导', level: '基础 · 同型'),
        SimilarQuestion(stem: '讨论函数 f(x) = x³ − 3ax + 1（a∈R）的单调性。', kp: '含参分类讨论', level: '提升 · 变式'),
      ],
    );

SingleReport sequenceReport(bool isEstimate) => SingleReport(
      topic: 'sequence',
      score: isEstimate ? 7 : 6,
      fullScore: 12,
      isEstimate: isEstimate,
      comment: '已掌握错位相减的基本框架，但求和过程中项数与符号未对齐，导致最终结果出现偏差；等比数列求和公式的使用条件也未说明。',
      errors: [
        ReportError(
            title: '错位相减后项数没有对齐',
            detail: '写成 2Sₙ − Sₙ 时，中间项为「n−1 项」的等比数列，需用等比求和公式 (1−qⁿ⁻¹)/(1−q) 一次化简，不能逐项展开导致错位。'),
        ReportError(title: '符号变化未交代', detail: '两式相减时第二行每一项均需变号，建议将「Sₙ」与「2Sₙ」完整写出后再作差，避免心算。'),
        ReportError(title: '结论没有化简', detail: '结果应整理成 Sₙ = (2n − 3)·2ⁿ⁺¹ + 6 这类最简形式，并注明 n 的取值范围。'),
      ],
      knowledge: ['错位相减法', '等比数列求和', '数列求和规范'],
      tips: [
        '错位相减先写两行，再作差：第一行保持不变，第二行每一项均变号，并用竖式对齐。',
        '中间等比部分先数项数：从 2¹ 到 2ⁿ⁻¹ 共 n−1 项。',
        '最后检查 n = 1 时是否成立。',
      ],
      similar: [
        SimilarQuestion(stem: '已知 aₙ = n·2ⁿ，求数列 {aₙ} 的前 n 项和 Sₙ。', kp: '错位相减法', level: '基础 · 同型'),
        SimilarQuestion(stem: '已知 aₙ = (2n + 1)·3ⁿ，求 Sₙ。', kp: '错位相减法', level: '基础 · 同型'),
        SimilarQuestion(stem: '已知 aₙ = n·xⁿ（x≠1），求 Sₙ 并讨论 x 的取值。', kp: '含参错位相减', level: '提升 · 变式'),
      ],
    );

SingleReport genericReport(bool isEstimate) => SingleReport(
      topic: 'generic',
      score: isEstimate ? 8 : 7,
      fullScore: 12,
      isEstimate: isEstimate,
      comment: '能看出基本方向，但关键步骤缺少依据、结论表述不够完整。当前为本地示例结果，题目的具体诊断需要配置大模型 API 后由模型完成；下面展示报告结构。',
      errors: [
        ReportError(title: '关键步骤缺少依据', detail: '从作答看，结论前缺少必要的推导或计算过程，阅卷时难以判断思路是否正确。'),
        ReportError(title: '条件使用不完整', detail: '题目给出的条件未全部使用，或使用时未写明「因为……所以……」。'),
        ReportError(title: '结论表述不规范', detail: '最终结论建议单独成行，写明对象与范围（例如区间、取值范围或定义域）。'),
      ],
      knowledge: ['解题步骤完整性', '条件转化', '结果表述规范'],
      tips: [
        '作答前先圈出所有已知条件，完成后逐条核对是否均已使用。',
        '每一步关键变形旁注明依据（定理、公式或题目条件）。',
        '结论应单独成行，完整写明「对谁、在什么范围内、等于什么」。',
      ],
      similar: [
        SimilarQuestion(stem: '将本题的一个已知条件稍作替换，按相同思路完整书写一遍。', kp: '同型训练（示例）', level: '基础'),
        SimilarQuestion(stem: '将本题的设问改为「求取值范围」，比较解法差异。', kp: '变式训练（示例）', level: '提升'),
      ],
    );

ExamReport defaultExamReport() => ExamReport(
      title: '高三数学周测 · 函数与导数',
      score: 27,
      fullScore: 45,
      rate: 60,
      count: 5,
      lost: 18,
      weakModule: '导数应用',
      maxLose: 7,
      rows: [
        ExamRow(no: '1', type: '单选', full: 5, got: 5, reason: '—'),
        ExamRow(no: '2', type: '单选', full: 5, got: 0, reason: '复合函数求导漏乘内层导数'),
        ExamRow(no: '3', type: '填空', full: 5, got: 5, reason: '—'),
        ExamRow(no: '4', type: '解答', full: 15, got: 9, reason: '分类讨论遗漏 a = 0 的情形（−6）'),
        ExamRow(no: '5', type: '解答', full: 15, got: 8, reason: '单调区间写成并集、端点开闭错误（−7）'),
      ],
      causes: [
        ExamCause(name: '区间书写不规范', lose: 7, tone: 'danger', desc: '单调区间写成并集、端点开闭判断错误 —— 见第 5 题。'),
        ExamCause(name: '分类讨论遗漏', lose: 6, tone: 'danger', desc: '含参问题未讨论 a = 0 的情形 —— 见第 4 题。'),
        ExamCause(name: '复合函数求导', lose: 5, tone: 'warning', desc: '求导时漏乘内层导数 —— 见第 2 题。'),
      ],
      advices: [
        '先订正第 5 题：单调区间用「，」并列，不使用并集符号，端点是否可取需代回检验。',
        '第 4 题应补充「分类讨论清单」：含参问题先确认最高次项系数是否为 0。',
        '复合函数求导统一写成「外层导数 × 内层导数」，写出后再化简，避免跳步失分。',
      ],
    );

String classifyQuestion(String text) {
  final reDeriv = RegExp(r"导数|单调|极值|切线|f'|x³|x\^3");
  if (reDeriv.hasMatch(text)) return 'derivative';
  if (RegExp(r'数列|等差|等比|aₙ|a_n|前n项').hasMatch(text)) return 'sequence';
  return 'generic';
}

SingleReport mockSingleReport(SingleForm f) {
  final q = f.question.trim();
  final a = f.answer.trim();
  final isEstimate = f.rubric.trim().isEmpty;
  final topic = classifyQuestion('$q $a');
  final r = topic == 'derivative'
      ? derivativeReport(isEstimate)
      : topic == 'sequence'
          ? sequenceReport(isEstimate)
          : genericReport(isEstimate);
  // 相似题改为点击底部「举一反三」后按需生成
  r.similar = [];
  return r;
}

/// 本地示例相似题（未配置 API 或调用失败时兜底）
List<SimilarQuestion> mockSimilarList(SingleReport r) {
  final base = r.topic == 'derivative'
      ? derivativeReport(r.isEstimate)
      : r.topic == 'sequence'
          ? sequenceReport(r.isEstimate)
          : genericReport(r.isEstimate);
  return base.similar;
}

String mockTutorReply(String q, SingleReport? r) {
  final topic = r?.topic ?? 'generic';
  if (topic == 'derivative') {
    if (RegExp(r'为什么|第\s*1\s*步|怎么想').hasMatch(q)) {
      return "第 1 步先求导，是因为题目要求「单调区间」，而单调性由导数符号决定：f'(x) > 0 ⇒ 递增，f'(x) < 0 ⇒ 递减。\n遇到三次函数先求导是常规思路，可将图像问题转化为不等式问题。\n本步 f'(x) = 3x² − 6x 计算准确，问题出在下一步的符号判断。";
    }
    if (RegExp(r'卡住|一半|不会').hasMatch(q)) {
      return "常见卡点通常有两个，可逐一核对：\n1）因式分解后，3x(x−2) = 0 的两根为 0 和 2，先将两根标注在数轴上；\n2）从数轴右侧向左侧判断符号：x > 2 时两个因式均为正 ⇒ f'(x) > 0；0 < x < 2 ⇒ f'(x) < 0；x < 0 ⇒ f'(x) > 0。\n将符号标注在数轴上，再依据「正增负减」判断，即可避免写反。";
    }
    if (RegExp(r'变式|同类|再来|相似').hasMatch(q)) {
      return "以下为一道同型变式题（请先独立作答）：\n求 f(x) = x³ − 3x 的单调区间与极值。\n提示：f'(x) = 3(x+1)(x−1)，先求两根 −1 和 1，再绘制符号表。\n完成后可再次上传，我将按相同评分细则批改。";
    }
    if (RegExp(r'母题|模型').hasMatch(q)) {
      return "这类题的母题模型是「用导数研究三次函数」：\n① 求导并因式分解 → ② 解 f'(x) = 0 求临界点 → ③ 列表 / 画数轴判断 f'(x) 符号 → ④ 写单调区间、极值。\n将 ②③ 两步作为固定步骤，三次函数的单调性问题基本不会失分。";
    }
    return "结合你的报告，本题应重点关注「f'(x) 符号 → 单调性」的对应关系。\n请对照错因第 1 条再次检查：f'(x) = 3x(x−2)，在 (−∞, 0) 上为正 ⇒ 增；在 (0, 2) 上为负 ⇒ 减；在 (2, +∞) 上为正 ⇒ 增。\n如仍有疑问，可将对应步骤发送给我。";
  }
  if (topic == 'sequence') {
    return "回到错位相减：先将 Sₙ 与 q·Sₙ 两式对齐书写（本题 q = 2），作差后中间部分为 n−1 项的等比数列。\n注意三点：作差时第二行整体变号；中间部分项数勿数错；最后代入 n = 1 检验。\n可将作差步骤发送给我，我将逐行检查。";
  }
  return "本题的关键是先梳理「已知条件 → 中间结论 → 目标」的逻辑链条，再检查每一步的依据是否完整。\n当前为本地示例回复；配置大模型 API 后，将由模型结合你的题目与报告作答。\n请说明你的思路，我将协助梳理。";
}

class MockReply {
  final String text;
  final String? plot;
  MockReply(this.text, this.plot);
}

MockReply mockAskReply(String text, bool hasImg) {
  if (text.isEmpty && hasImg) {
    return MockReply(
        '图片已收到。当前未配置可用的大模型，本地示例引擎无法解析图片内容；接入支持图片的大模型后即可识别题目与手写作答。\n目前也可直接输入题目文字进行提问。',
        null);
  }
  if (RegExp(r'导数|单调').hasMatch(text)) {
    return MockReply(
        "用导数判断单调性，可遵循以下四步：\n① 先看定义域（最易遗漏的一步）；\n② 求 f'(x) 并因式分解；\n③ 解 f'(x) > 0 与 f'(x) < 0，必要时绘制符号表；\n④ 下结论：f'(x) > 0 的区间递增，f'(x) < 0 的区间递减，区间之间用「，」并列。\n\n以 y = x³ − 3x² 为例：f'(x) = 3x(x − 2)，符号由正变负再变正，所以 (−∞, 0) 增、(0, 2) 减、(2, +∞) 增。下方为生成的函数图像，可对照查看。",
        'cubic');
  }
  if (RegExp(r'二次函数|抛物线|图像|图象').hasMatch(text)) {
    return MockReply(
        '绘制 y = x² − 2x − 3 的图像，需把握五个要素：\n① 开口：二次项系数 1 > 0，开口向上；\n② 对称轴：x = −b/2a = 1；\n③ 顶点：代入得 (1, −4)；\n④ 与 x 轴交点：令 y = 0，因式分解 (x−3)(x+1)=0，得 (−1, 0)、(3, 0)；\n⑤ 与 y 轴交点：(0, −3)。\n先标注顶点与两个零点，再平滑连线。下方为生成的图像，可对照检查。',
        'quad');
  }
  if (RegExp(r'洛必达').hasMatch(text)) {
    return MockReply(
        '洛必达法则并非对所有分式都适用，使用前需满足三项条件：\n① 必须是 0/0 或 ∞/∞ 型未定式（直接代入判断）；\n② 分子分母在去心邻域内可导，且分母导数不为 0；\n③ 求导后的极限要存在（或为 ∞）。\n\n常见错误：\n· 对非未定式直接使用（如 x→0 时的 sin x / x² 拆开后并非每一步都适用）；\n· 对数列极限直接求导（应改用函数极限）；\n· 每次使用后未重新判断类型，导致循环求导。',
        null);
  }
  if (RegExp(r'细胞呼吸|呼吸作用').hasMatch(text)) {
    return MockReply(
        '细胞呼吸分为三个阶段，可按「场所—反应物—产物—ATP」记忆：\n① 糖酵解（细胞质基质）：葡萄糖 → 2 丙酮酸 + 少量 [H] + 少量 ATP；\n② 三羧酸循环（线粒体基质）：丙酮酸 + H₂O → CO₂ + 大量 [H] + 少量 ATP；\n③ 氧化磷酸化（线粒体内膜）：[H] + O₂ → H₂O + 大量 ATP。\n记忆要点：「质—基—膜」分别对应「糖酵解—TCA—电子传递链」，产物按「丙酮酸 → CO₂ → H₂O」串联记忆。',
        null);
  }
  return MockReply(
      '关于「${shortStem(text)}」，可按以下框架分析：\n① 所属知识点是什么？先回顾课本定义或公式；\n② 由已知条件可推出什么中间量？\n③ 目标与已知之间还缺少哪一步？\n写出以上三点的答案，思路基本清晰。\n\n（本地示例回答；配置大模型 API 后将由模型结合你的知识库作答。）',
      null);
}

/* ---------------- JSON 解析与归一化 ---------------- */
dynamic parseJsonLoose(dynamic raw) {
  var s = (raw == null ? '' : raw.toString()).trim();
  if (s.isEmpty) throw const FormatException('模型返回为空');
  s = s.replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '');
  s = s.replaceFirst(RegExp(r'```\s*$'), '').trim();
  final attempts = <String>[s];
  final a = s.indexOf('{'), b = s.lastIndexOf('}');
  if (a >= 0 && b > a) attempts.add(s.substring(a, b + 1));
  final la = s.indexOf('['), lb = s.lastIndexOf(']');
  if (la >= 0 && lb > la) attempts.add(s.substring(la, lb + 1));
  for (final t in attempts) {
    try {
      return jsonDecode(t);
    } catch (_) {}
    try {
      return jsonDecode(t.replaceAllMapped(RegExp(r',\s*([}\]])'), (m) => m.group(1)!));
    } catch (_) {}
  }
  throw const FormatException('模型返回的不是合法 JSON');
}

double _num(dynamic v, double d) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim()) ?? d;
  return d;
}

SingleReport normalizeReport(dynamic o) {
  if (o is! Map) throw const FormatException('报告格式异常');
  final invalid = invalidInputMessage(o);
  if (invalid != null) throw InvalidInputException(invalid);
  final m = Map<String, dynamic>.from(o);
  final scoreRaw = m['score'];
  final fullRaw = m['fullScore'] ?? m['full_score'] ?? 10;
  final score = _num(scoreRaw, double.nan);
  final fullScore = _num(fullRaw, double.nan);
  if (score.isNaN || fullScore.isNaN || fullScore <= 0) {
    throw const FormatException('score/fullScore 无效');
  }
  final estRaw = m.containsKey('isEstimate') ? m['isEstimate'] : (m.containsKey('estimate') ? m['estimate'] : m['is_estimate']);
  final isEstimate = estRaw == true || estRaw == 'true';
  final errors = <ReportError>[];
  if (m['errors'] is List) {
    for (final e in (m['errors'] as List)) {
      if (e is Map) {
        errors.add(ReportError(
          title: (e['title'] ?? e['name'] ?? '问题').toString(),
          detail: (e['detail'] ?? e['desc'] ?? '').toString(),
        ));
      }
    }
  }
  final similar = <SimilarQuestion>[];
  final simRaw = m['similar'] ?? m['similarQuestions'];
  if (simRaw is List) {
    for (final s in simRaw) {
      if (s is Map) {
        similar.add(SimilarQuestion(
          stem: (s['stem'] ?? s['question'] ?? '').toString(),
          kp: (s['kp'] ?? '').toString(),
          level: (s['level'] ?? '').toString(),
        ));
      }
    }
  }
  final knowledge = <String>[];
  if (m['knowledge'] is List) {
    for (final k in (m['knowledge'] as List)) {
      if (k != null) knowledge.add(k.toString());
    }
  }
  final tips = <String>[];
  if (m['tips'] is List) {
    for (final t in (m['tips'] as List)) {
      if (t != null) tips.add(t.toString());
    }
  }
  return SingleReport(
    topic: 'generic',
    score: score,
    fullScore: fullScore,
    isEstimate: isEstimate,
    comment: (m['comment'] ?? '').toString(),
    knowledge: knowledge,
    errors: errors,
    similar: similar,
    tips: tips,
  );
}

ExamReport normalizeExamReport(dynamic o, [String fallbackTitle = '整卷批改报告']) {
  final invalid = invalidInputMessage(o);
  if (invalid != null) throw InvalidInputException(invalid);
  final m = o is Map ? Map<String, dynamic>.from(o) : <String, dynamic>{};
  final rawRows = m['rows'] ?? m['scores'] ?? m['questions'];
  final rows = <ExamRow>[];
  if (rawRows is List) {
    var idx = 0;
    for (final r in rawRows) {
      idx++;
      if (r is! Map) continue;
      final full = _num(r['full'] ?? r['fullScore'], 0);
      var got = _num(r['got'] ?? r['score'], 0);
      if (got < 0) got = 0;
      if (full > 0 && got > full) got = full;
      final reason = (r['reason'] ?? r['lose_reason'] ?? '').toString().trim();
      if (full > 0) {
        rows.add(ExamRow(
          no: (r['no'] ?? idx).toString(),
          type: (r['type'] ?? '题目').toString(),
          full: full,
          got: got,
          reason: reason.isEmpty ? '—' : reason,
        ));
      }
    }
  }
  if (rows.isEmpty) throw const FormatException('模型未返回小题得分');
  var fullScore = _num(m['fullScore'] ?? m['total_full'], 0);
  if (fullScore <= 0) fullScore = rows.fold(0.0, (a, r) => a + r.full);
  var score = _num(m['score'] ?? m['total'], 0);
  if (score > fullScore) score = fullScore;
  if (score < 0) score = 0;
  final causes = <ExamCause>[];
  final rawCauses = m['causes'] ?? m['errorCauses'] ?? m['errors'];
  if (rawCauses is List) {
    for (final c in rawCauses) {
      if (c is! Map) continue;
      final lose = _num(c['lose'] ?? c['lost'], 0);
      if (lose > 0) {
        causes.add(ExamCause(
          name: (c['name'] ?? c['title'] ?? '失分原因').toString(),
          lose: lose,
          tone: 'danger',
          desc: (c['desc'] ?? c['detail'] ?? '').toString(),
        ));
      }
    }
  }
  var maxLose = 0.0;
  for (final c in causes) {
    if (c.lose > maxLose) maxLose = c.lose;
  }
  if (maxLose <= 0) maxLose = 1;
  for (var i = 0; i < causes.length; i++) {
    causes[i].tone = (i < 2 || causes[i].lose >= maxLose * 0.85) ? 'danger' : 'warning';
  }
  final advices = <String>[];
  final advRaw = m['advices'] ?? m['tips'];
  if (advRaw is List) {
    for (final a in advRaw) {
      if (a != null && a.toString().isNotEmpty) advices.add(a.toString());
    }
  }
  final rate = fullScore > 0 ? (score / fullScore * 100).round() : 0;
  return ExamReport(
    title: (m['title'] ?? fallbackTitle).toString(),
    score: score,
    fullScore: fullScore,
    rate: rate,
    count: rows.length,
    lost: ((fullScore - score) * 10).round() / 10 < 0 ? 0 : ((fullScore - score) * 10).round() / 10,
    weakModule: causes.isNotEmpty ? causes[0].name : (m['weakModule'] ?? '—').toString(),
    maxLose: maxLose,
    rows: rows,
    causes: causes,
    advices: advices,
  );
}

/* 相似题归一化 */
List<SimilarQuestion> normalizeSimilarList(dynamic arr, {String kpFallback = '同型巩固'}) {
  dynamic raw = arr;
  if (raw is Map) {
    raw = raw['similar'] ?? raw['questions'] ?? raw['items'] ?? raw['data'] ?? raw['list'];
  }
  if (raw is! List) throw const FormatException('返回格式异常');
  final out = <SimilarQuestion>[];
  for (final q in raw) {
    if (q is! Map) continue;
    final stem = (q['stem'] ?? q['question'] ?? '').toString().trim();
    if (stem.isEmpty) continue;
    final kp = (q['kp'] ?? q['knowledge'] ?? '').toString().trim();
    final level = (q['level'] ?? '').toString().trim();
    out.add(SimilarQuestion(
      stem: stem,
      kp: kp.isEmpty ? kpFallback : kp,
      level: level.isEmpty ? '基础 · 同型' : level,
    ));
  }
  if (out.isEmpty) throw const FormatException('模型未返回相似题');
  return out.take(3).toList();
}

/* daily 列表归一化 */
List<DailyQuestion> normalizeDailyList(dynamic arr) {
  if (arr is Map) arr = arr['questions'] ?? arr['data'] ?? arr['list'] ?? [];
  if (arr is! List) throw const FormatException('返回格式异常');
  final out = <DailyQuestion>[];
  for (final q in arr) {
    if (q is Map && (q['stem'] ?? '').toString().trim().isNotEmpty) {
      out.add(DailyQuestion(
        id: 'ai-${DateTime.now().millisecondsSinceEpoch}-${out.length}',
        kp: (q['kp'] ?? '综合').toString(),
        stem: q['stem'].toString(),
        level: (q['level'] ?? '★★★☆☆').toString(),
        time: (q['time'] ?? '6 分钟').toString(),
        reason: (q['reason'] ?? 'AI 推荐').toString(),
      ));
    }
  }
  if (out.isEmpty) throw const FormatException('返回格式异常');
  return out.take(3).toList();
}

SessionSummary normalizeSummary(dynamic o) {
  if (o is! Map) throw const FormatException('摘要格式异常');
  String pick(dynamic v, String def) {
    final s = (v ?? '').toString();
    return s.isEmpty ? def : (s.length > 80 ? s.substring(0, 80) : s);
  }

  return SessionSummary(
    solved: pick(o['solved'] ?? o['summary'], '完成了本次错题的追问讲解'),
    level: pick(o['level'] ?? o['mastery'], '需结合变式题继续检验'),
    next: pick(o['next'] ?? o['nextStep'], '重做本题并完成一道同型题'),
  );
}
