import 'dart:convert';
import 'safe_log.dart';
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

const List<String> kQuickAsks = [
  '第 1 步为什么这么想？',
  '解题中途遇到困难',
  '请再出一道同类变式题',
  '这道题的母题模型是什么？',
];

class AskSuggest {
  final String text;
  final String tag;
  const AskSuggest(this.text, this.tag);
}

const List<AskSuggest> kAskSuggests = [
  AskSuggest('用导数判断单调性的步骤是什么？', '导数 · 图像对照'),
  AskSuggest('如何绘制二次函数 y=x²-2x-3 的图像？', '函数图像 · 图像对照'),
  AskSuggest('洛必达法则的适用条件是什么？', '易错点辨析'),
  AskSuggest('如何记忆细胞呼吸的三个阶段？', '生物 · 记忆框架'),
];

const String kWarmWelcome =
    '我是拾学 AI。\n遇到不理解的知识点或错题思路，可直接提问，支持文字、图片与文档（PDF / Word / PPT 等）；也可从下方推荐问题开始。';

const String kIntroText = '上传题目与作答，AI 将给出评分、错因分析、相似题与讲解；也可在下方输入框直接输入题目。';

final SingleForm kSampleSingle = SingleForm(
  question: '已知函数 f(x) = x³ − 3x² + 1，求 f(x) 的单调区间。',
  answer:
      "解：f'(x) = 3x² − 6x = 3x(x − 2)。\n令 f'(x) > 0，得 0 < x < 2；\n令 f'(x) < 0，得 x < 0 或 x > 2。\n所以 f(x) 的单调递增区间为 (0, 2)，单调递减区间为 (−∞, 0)∪(2, +∞)。",
  rubric:
      "满分 12 分：正确求导 3 分；正确解出 f'(x)>0 与 f'(x)<0 各 2 分；正确写出单调区间 4 分；区间书写规范（不用并集、端点开闭正确）1 分。",
);

final ExamForm kSampleExam = ExamForm(
  answers:
      "1. B\n2. C\n3. y = 2x + 1\n4. 解：f'(x)=3x²−3a，讨论 a>0、a=0 两种情况……\n5. 解：f'(x)=3x²−6x，单调递增区间 (−∞,0)∪(2,+∞)，单调递减区间 (0,2)。",
  rubric: '1–2 单选各 5 分；3 填空 5 分；4–5 解答各 15 分，按步骤给分（求导 4 分、讨论/符号判断 5 分、结论 6 分）。',
);

const List<Map<String, String>> kDailyPoolRaw = [
  {
    'id': 'q1',
    'subject': '数学',
    'kp': '导数与单调性',
    'stem': '已知函数 f(x) = x³ − 3x，求 f(x) 的单调区间与极值。',
    'level': '★★★☆☆',
    'time': '6 分钟',
    'answer':
        "f'(x)=3x²−3=3(x−1)(x+1)。递增区间 (−∞,−1) 与 (1,+∞)，递减区间 (−1,1)；极大值 f(−1)=2，极小值 f(1)=−2。",
    'analysis': '先求导并因式分解，再由导数符号判断单调性，注意区间之间用「，」并列而非并集。',
  },
  {
    'id': 'q2',
    'subject': '数学',
    'kp': '复合函数求导',
    'stem': '求函数 y = ln(2x + 1) 的导数，并求曲线在 x = 0 处的切线方程。',
    'level': '★★☆☆☆',
    'time': '5 分钟',
    'answer': "y'=2/(2x+1)，y'(0)=2，y(0)=0，切线为 y=2x。",
    'analysis': '复合函数求导需乘内层导数；切线方程用点斜式 y−y₀=k(x−x₀)。',
  },
  {
    'id': 'q3',
    'subject': '数学',
    'kp': '数列·错位相减',
    'stem': '已知数列 {aₙ} 满足 aₙ = (2n − 1)·2ⁿ，求其前 n 项和 Sₙ。',
    'level': '★★★★☆',
    'time': '8 分钟',
    'answer': 'Sₙ = (2n − 3)·2ⁿ⁺¹ + 6。',
    'analysis': '错位相减：写出 Sₙ 与 2Sₙ 两式，作差后中间部分是 n−1 项等比数列，最后代 n=1 检验。',
  },
  {
    'id': 'q4',
    'subject': '数学',
    'kp': '立体几何·线面角',
    'stem': '在正方体 ABCD-A₁B₁C₁D₁ 中，求直线 A₁C 与平面 ABCD 所成角的正弦值。',
    'level': '★★★☆☆',
    'time': '6 分钟',
    'answer': '设棱长 1，A₁C 在底面投影为 AC，sinθ = AA₁/A₁C = 1/√3 = √3/3。',
    'analysis': '找线在平面内的射影，构造直角三角形，注意求的是正弦还是余弦。',
  },
  {
    'id': 'q5',
    'subject': '数学',
    'kp': '解三角形',
    'stem': '在 △ABC 中，a = 2，b = √3，B = 60°，求角 A 与边 c。',
    'level': '★★☆☆☆',
    'time': '5 分钟',
    'answer':
        '由正弦定理 sinA = a·sinB/b = 2·(√3/2)/√3 = 1，故 A=90°；c = √(a²−b²) = 1。',
    'analysis': '正弦定理可求角，注意判断解的个数；本题 sinA=1 只有一解。',
  },
  {
    'id': 'q6',
    'subject': '数学',
    'kp': '含参分类讨论',
    'stem': '讨论函数 f(x) = x³ − 3ax + 1（a∈R）在 R 上的单调性。',
    'level': '★★★★☆',
    'time': '9 分钟',
    'answer':
        "f'(x)=3(x²−a)。a≤0 时 f'≥0，R 上递增；a>0 时递增区间 (−∞,−√a)、(√a,+∞)，递减区间 (−√a,√a)。",
    'analysis': '含参问题先讨论最高次项与参数符号，a≤0 与 a>0 情形不同，别漏 a=0。',
  },
  {
    'id': 'q7',
    'subject': '数学',
    'kp': '三角恒等变换',
    'stem': '已知 sinα = 3/5，α∈(π/2,π)，求 sin2α 与 cos2α。',
    'level': '★★☆☆☆',
    'time': '5 分钟',
    'answer':
        'cosα = −4/5；sin2α = 2sinαcosα = −24/25；cos2α = cos²α−sin²α = 7/25。',
    'analysis': '先由象限定 cosα 符号，再套二倍角公式。',
  },
  {
    'id': 'q8',
    'subject': '数学',
    'kp': '圆锥曲线·离心率',
    'stem': '椭圆 x²/25 + y²/9 = 1 的离心率是多少？',
    'level': '★★☆☆☆',
    'time': '4 分钟',
    'answer': 'a=5，b=3，c=√(25−9)=4，e=c/a=4/5。',
    'analysis': '先确定 a 是长半轴，再用 c²=a²−b² 求 c。',
  },
  {
    'id': 'q9',
    'subject': '数学',
    'kp': '概率·条件概率',
    'stem': '袋中 3 红 2 白，不放回取两次，已知第一次取红，求第二次也取红的概率。',
    'level': '★★★☆☆',
    'time': '6 分钟',
    'answer': '第一次取红后剩 2 红 2 白，故 P = 2/4 = 1/2。',
    'analysis': '条件概率可直接缩减样本空间，不必套公式。',
  },
  {
    'id': 'q10',
    'subject': '数学',
    'kp': '不等式·基本不等式',
    'stem': '当 x>0 时，求 y = x + 4/x 的最小值。',
    'level': '★★☆☆☆',
    'time': '4 分钟',
    'answer': 'y ≥ 2√(x·4/x) = 4，当 x=2 时取等号，最小值 4。',
    'analysis': '基本不等式要求「一正二定三相等」，需验证等号成立条件。',
  },
  {
    'id': 'q11',
    'subject': '物理',
    'kp': '牛顿第二定律',
    'stem': '质量 2kg 的物体在水平面上受 10N 水平拉力，摩擦力 2N，求加速度。',
    'level': '★★☆☆☆',
    'time': '4 分钟',
    'answer': '合力 F=10−2=8N，a=F/m=4 m/s²。',
    'analysis': '先画受力图求合外力，再套 F=ma，注意摩擦力方向与单位。',
  },
  {
    'id': 'q12',
    'subject': '物理',
    'kp': '匀变速直线运动',
    'stem': '汽车以 20m/s 行驶，刹车加速度大小 5m/s²，求刹车距离。',
    'level': '★★★☆☆',
    'time': '5 分钟',
    'answer': '由 v²−v₀²=2as，0−400=2(−5)s，得 s=40m。',
    'analysis': '刹车问题先求停止时间，避免公式套用超出运动阶段。',
  },
  {
    'id': 'q13',
    'subject': '物理',
    'kp': '电场强度',
    'stem': '点电荷 Q=2×10⁻⁶C，求距其 0.3m 处的电场强度（k=9×10⁹）。',
    'level': '★★☆☆☆',
    'time': '4 分钟',
    'answer': 'E=kQ/r²=9×10⁹×2×10⁻⁶/0.09=2×10⁵ N/C。',
    'analysis': '注意 r 要平方、单位统一为国际单位。',
  },
  {
    'id': 'q14',
    'subject': '物理',
    'kp': '机械能守恒',
    'stem': '质量 1kg 小球从 5m 高处自由下落，落地时动能是多少？（g=10）',
    'level': '★★☆☆☆',
    'time': '4 分钟',
    'answer': 'mgh=1×10×5=50J，落地动能 50J。',
    'analysis': '自由落体只有重力做功，机械能守恒，可直接用 mgh 求动能。',
  },
  {
    'id': 'q15',
    'subject': '化学',
    'kp': '物质的量',
    'stem': '标准状况下 11.2L CO₂ 的物质的量是多少？',
    'level': '★☆☆☆☆',
    'time': '3 分钟',
    'answer': 'n=V/Vm=11.2/22.4=0.5 mol。',
    'analysis': '标准状况气体摩尔体积 22.4 L/mol，注意适用条件。',
  },
  {
    'id': 'q16',
    'subject': '化学',
    'kp': '氧化还原反应',
    'stem': '配平：Fe²⁺ + MnO₄⁻ + H⁺ → Fe³⁺ + Mn²⁺ + H₂O',
    'level': '★★★☆☆',
    'time': '6 分钟',
    'answer': '5Fe²⁺ + MnO₄⁻ + 8H⁺ → 5Fe³⁺ + Mn²⁺ + 4H₂O。',
    'analysis': '先标化合价变化，得失电子守恒，再配电荷与氢氧。',
  },
  {
    'id': 'q17',
    'subject': '化学',
    'kp': '化学平衡',
    'stem': 'N₂+3H₂⇌2NH₃ 达平衡后增大压强，平衡向哪移动？',
    'level': '★★☆☆☆',
    'time': '4 分钟',
    'answer': '向正反应方向（气体分子数减少方向）移动。',
    'analysis': '勒夏特列原理：增大压强平衡向气体分子数减少方向移动。',
  },
  {
    'id': 'q18',
    'subject': '生物',
    'kp': '细胞呼吸',
    'stem': '有氧呼吸三个阶段分别发生在细胞的什么部位？',
    'level': '★★☆☆☆',
    'time': '4 分钟',
    'answer': '糖酵解在细胞质基质，三羧酸循环在线粒体基质，氧化磷酸化在线粒体内膜。',
    'analysis': '按「质—基—膜」顺序记忆三阶段场所。',
  },
  {
    'id': 'q19',
    'subject': '生物',
    'kp': '遗传·分离定律',
    'stem': 'Aa×Aa 杂交，子代中显性性状个体所占比例是多少？',
    'level': '★☆☆☆☆',
    'time': '3 分钟',
    'answer': '基因型比 1AA:2Aa:1aa，显性性状占 3/4。',
    'analysis': '画棋盘格，注意题目问的是表现型还是基因型。',
  },
  {
    'id': 'q20',
    'subject': '生物',
    'kp': '光合作用',
    'stem': '光合作用光反应为暗反应提供哪两种物质？',
    'level': '★☆☆☆☆',
    'time': '3 分钟',
    'answer': 'ATP 和 [H]（NADPH）。',
    'analysis': '光反应产 ATP 与还原氢，供暗反应固定 CO₂ 使用。',
  },
  {
    'id': 'q21',
    'subject': '英语',
    'kp': '虚拟语气',
    'stem': 'If I ___ (be) you, I would take the chance. 填空。',
    'level': '★★☆☆☆',
    'time': '3 分钟',
    'answer': 'were',
    'analysis': '与现在事实相反的虚拟语气，be 动词一律用 were。',
  },
  {
    'id': 'q22',
    'subject': '英语',
    'kp': '非谓语动词',
    'stem': 'The book ___ (write) by Lu Xun is still popular. 填空。',
    'level': '★★☆☆☆',
    'time': '3 分钟',
    'answer': 'written',
    'analysis': 'book 与 write 是被动关系，用过去分词作后置定语。',
  },
  {
    'id': 'q23',
    'subject': '语文',
    'kp': '文言实词',
    'stem': '解释「故木受绳则直，金就砺则利」中「就」的意思。',
    'level': '★★☆☆☆',
    'time': '3 分钟',
    'answer': '靠近、接近（引申为「磨砺」）。',
    'analysis': '「就」常见义有靠近、完成、就职，需结合语境判断。',
  },
  {
    'id': 'q24',
    'subject': '语文',
    'kp': '古诗词鉴赏',
    'stem': '「大江东去，浪淘尽，千古风流人物」出自哪位词人哪部作品？',
    'level': '★☆☆☆☆',
    'time': '3 分钟',
    'answer': '苏轼《念奴娇·赤壁怀古》。',
    'analysis': '豪放派代表作，注意作者与词牌名对应。',
  },
];

List<DailyQuestion> dailyPool() => kDailyPoolRaw
    .map(
      (m) => DailyQuestion(
        id: m['id']!,
        kp: m['kp']!,
        stem: m['stem']!,
        level: m['level']!,
        time: m['time']!,
        subject: m['subject'] ?? '数学',
        answer: m['answer'] ?? '',
        analysis: m['analysis'] ?? '',
      ),
    )
    .toList();

/// 根据掌握度挑题：薄弱知识点优先 + 学科轮转 + 排除近期做过的题。
List<DailyQuestion> pickDaily({
  required List<DailyQuestion> pool,
  required List<WeakPoint> points,
  required Set<String> recentStems,
  int count = 3,
}) {
  final weak = points.where((p) => p.isWeak).toList()
    ..sort((a, b) => a.mastery.compareTo(b.mastery));
  final out = <DailyQuestion>[];
  bool fresh(DailyQuestion q) =>
      !out.any((o) => o.stem == q.stem) &&
      !recentStems.contains(q.stem.substring(0, q.stem.length.clamp(0, 12)));

  // 没有薄弱点时保持题库顺序（前 3 题），保证新手起点稳定
  if (weak.isEmpty) {
    for (final q in pool) {
      if (out.length >= count) break;
      if (fresh(q)) out.add(q);
    }
    return out;
  }

  for (final p in weak.take(2)) {
    final c = pool
        .where((q) => (q.kp.contains(p.kp) || p.kp.contains(q.kp)) && fresh(q))
        .toList();
    if (c.isNotEmpty) out.add(c.first);
  }
  // 保持题库出现顺序（数学优先），换批由调用方排除集驱动
  final subjects = pool.map((q) => q.subject).toSet().toList();
  for (final s in subjects) {
    if (out.length >= count) break;
    final c = pool.where((q) => q.subject == s && fresh(q)).toList();
    if (c.isNotEmpty) out.add(c.first);
  }
  if (out.length < count) {
    final rest = pool.where(fresh).toList()..shuffle();
    out.addAll(rest.take(count - out.length));
  }
  return out.take(count).toList();
}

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
          "f'(x) > 0 对应单调递增，f'(x) < 0 对应单调递减。所求 3x(x−2) > 0 的解集为 x < 0 或 x > 2，对应「增区间」，而非答案中所写的减区间。",
    ),
    ReportError(
      title: '解一元二次不等式时结论取反',
      detail:
          "3x(x−2) > 0 属于「大于取两边」：x < 0 或 x > 2；3x(x−2) < 0 属于「小于取中间」：0 < x < 2。建议绘制导数符号表（穿根法）并复核。",
    ),
    ReportError(
      title: '单调区间不能用并集符号连接',
      detail: '单调区间之间应用逗号或「和」并列，写成 (−∞, 0)∪(2, +∞) 会被判不规范（并集表示集合，不表示单调性）。',
    ),
  ],
  knowledge: ['导数与单调性', '一元二次不等式', '单调区间规范书写'],
  tips: [
    "在两个区间之间标出导数符号：f'(x) 在 x<0 时为正，在 0<x<2 时为负，在 x>2 时为正，依据符号表书写区间即可避免写反。",
    '可记忆口诀：「导数正，原函数增；导数负，原函数减」，书写结论前请核对。',
    '单调区间之间用「，」并列，如「递增区间为 (−∞, 0) 和 (2, +∞)」，避免使用 ∪。',
  ],
  similar: [
    SimilarQuestion(
      stem: '求函数 f(x) = x³ − 3x 的单调区间与极值。',
      kp: '导数与单调性',
      level: '基础 · 同型',
    ),
    SimilarQuestion(
      stem: '求函数 f(x) = 2x³ − 6x² + 7 的单调递减区间。',
      kp: '三次函数求导',
      level: '基础 · 同型',
    ),
    SimilarQuestion(
      stem: '讨论函数 f(x) = x³ − 3ax + 1（a∈R）的单调性。',
      kp: '含参分类讨论',
      level: '提升 · 变式',
    ),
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
      detail:
          '写成 2Sₙ − Sₙ 时，中间项为「n−1 项」的等比数列，需用等比求和公式 (1−qⁿ⁻¹)/(1−q) 一次化简，不能逐项展开导致错位。',
    ),
    ReportError(
      title: '符号变化未交代',
      detail: '两式相减时第二行每一项均需变号，建议将「Sₙ」与「2Sₙ」完整写出后再作差，避免心算。',
    ),
    ReportError(
      title: '结论没有化简',
      detail: '结果应整理成 Sₙ = (2n − 3)·2ⁿ⁺¹ + 6 这类最简形式，并注明 n 的取值范围。',
    ),
  ],
  knowledge: ['错位相减法', '等比数列求和', '数列求和规范'],
  tips: [
    '错位相减先写两行，再作差：第一行保持不变，第二行每一项均变号，并用竖式对齐。',
    '中间等比部分先数项数：从 2¹ 到 2ⁿ⁻¹ 共 n−1 项。',
    '最后检查 n = 1 时是否成立。',
  ],
  similar: [
    SimilarQuestion(
      stem: '已知 aₙ = n·2ⁿ，求数列 {aₙ} 的前 n 项和 Sₙ。',
      kp: '错位相减法',
      level: '基础 · 同型',
    ),
    SimilarQuestion(
      stem: '已知 aₙ = (2n + 1)·3ⁿ，求 Sₙ。',
      kp: '错位相减法',
      level: '基础 · 同型',
    ),
    SimilarQuestion(
      stem: '已知 aₙ = n·xⁿ（x≠1），求 Sₙ 并讨论 x 的取值。',
      kp: '含参错位相减',
      level: '提升 · 变式',
    ),
  ],
);

SingleReport genericReport(bool isEstimate) => SingleReport(
  topic: 'generic',
  score: isEstimate ? 8 : 7,
  fullScore: 12,
  isEstimate: isEstimate,
  comment:
      '能看出基本方向，但关键步骤缺少依据、结论表述不够完整。当前为本地示例结果，题目的具体诊断需要配置大模型 API 后由模型完成；下面展示报告结构。',
  errors: [
    ReportError(
      title: '关键步骤缺少依据',
      detail: '从作答看，结论前缺少必要的推导或计算过程，阅卷时难以判断思路是否正确。',
    ),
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
    SimilarQuestion(
      stem: '将本题的一个已知条件稍作替换，按相同思路完整书写一遍。',
      kp: '同型训练（示例）',
      level: '基础',
    ),
    SimilarQuestion(
      stem: '将本题的设问改为「求取值范围」，比较解法差异。',
      kp: '变式训练（示例）',
      level: '提升',
    ),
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
    ExamRow(
      no: '4',
      type: '解答',
      full: 15,
      got: 9,
      reason: '分类讨论遗漏 a = 0 的情形（−6）',
    ),
    ExamRow(
      no: '5',
      type: '解答',
      full: 15,
      got: 8,
      reason: '单调区间写成并集、端点开闭错误（−7）',
    ),
  ],
  causes: [
    ExamCause(
      name: '区间书写不规范',
      lose: 7,
      tone: 'danger',
      desc: '单调区间写成并集、端点开闭判断错误 —— 见第 5 题。',
    ),
    ExamCause(
      name: '分类讨论遗漏',
      lose: 6,
      tone: 'danger',
      desc: '含参问题未讨论 a = 0 的情形 —— 见第 4 题。',
    ),
    ExamCause(
      name: '复合函数求导',
      lose: 5,
      tone: 'warning',
      desc: '求导时漏乘内层导数 —— 见第 2 题。',
    ),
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
  // AI 通过 render_html 工具生成的交互演示
  final String html;
  final String htmlTitle;
  // AI 通过 render_card 工具插入正文的网页小卡片
  final List<HtmlCard> cards;
  // AI 通过 ask_user 工具向用户提出的问题与可选项
  final String askQuestion;
  final List<String> askOptions;
  final List<AskItem> askItems;

  /// show_report 批改报告卡（整卷模式下的多题合并结果；单题 ShowReport 由回调实时展示）
  final ReportToolArgs? report;
  final UploadRequest? uploadRequest;
  MockReply(
    this.text,
    this.plot, {
    this.html = '',
    this.htmlTitle = '',
    this.cards = const <HtmlCard>[],
    this.askQuestion = '',
    this.askOptions = const <String>[],
    this.askItems = const <AskItem>[],
    this.report,
    this.uploadRequest,
  });
}

MockReply mockAskReply(String text, bool hasImg) {
  if (text.isEmpty && hasImg) {
    return MockReply(
      '图片已收到。当前未配置可用的大模型，本地示例引擎无法解析图片内容；接入支持图片的大模型后即可识别题目与手写作答。\n目前也可直接输入题目文字进行提问。',
      null,
    );
  }
  if (RegExp(r'导数|单调').hasMatch(text)) {
    return MockReply(
      "用导数判断单调性，可遵循以下四步：\n① 先看定义域（最易遗漏的一步）；\n② 求 f'(x) 并因式分解；\n③ 解 f'(x) > 0 与 f'(x) < 0，必要时绘制符号表；\n④ 下结论：f'(x) > 0 的区间递增，f'(x) < 0 的区间递减，区间之间用「，」并列。\n\n以 y = x³ − 3x² 为例：f'(x) = 3x(x − 2)，符号由正变负再变正，所以 (−∞, 0) 增、(0, 2) 减、(2, +∞) 增。下方为生成的函数图像，可对照查看。",
      'cubic',
    );
  }
  if (RegExp(r'二次函数|抛物线|图像|图象').hasMatch(text)) {
    return MockReply(
      '绘制 y = x² − 2x − 3 的图像，需把握五个要素：\n① 开口：二次项系数 1 > 0，开口向上；\n② 对称轴：x = −b/2a = 1；\n③ 顶点：代入得 (1, −4)；\n④ 与 x 轴交点：令 y = 0，因式分解 (x−3)(x+1)=0，得 (−1, 0)、(3, 0)；\n⑤ 与 y 轴交点：(0, −3)。\n先标注顶点与两个零点，再平滑连线。下方为生成的图像，可对照检查。',
      'quad',
    );
  }
  if (RegExp(r'洛必达').hasMatch(text)) {
    return MockReply(
      '洛必达法则并非对所有分式都适用，使用前需满足三项条件：\n① 必须是 0/0 或 ∞/∞ 型未定式（直接代入判断）；\n② 分子分母在去心邻域内可导，且分母导数不为 0；\n③ 求导后的极限要存在（或为 ∞）。\n\n常见错误：\n· 对非未定式直接使用（如 x→0 时的 sin x / x² 拆开后并非每一步都适用）；\n· 对数列极限直接求导（应改用函数极限）；\n· 每次使用后未重新判断类型，导致循环求导。',
      null,
    );
  }
  if (RegExp(r'细胞呼吸|呼吸作用').hasMatch(text)) {
    return MockReply(
      '细胞呼吸分为三个阶段，可按「场所—反应物—产物—ATP」记忆：\n① 糖酵解（细胞质基质）：葡萄糖 → 2 丙酮酸 + 少量 [H] + 少量 ATP；\n② 三羧酸循环（线粒体基质）：丙酮酸 + H₂O → CO₂ + 大量 [H] + 少量 ATP；\n③ 氧化磷酸化（线粒体内膜）：[H] + O₂ → H₂O + 大量 ATP。\n记忆要点：「质—基—膜」分别对应「糖酵解—TCA—电子传递链」，产物按「丙酮酸 → CO₂ → H₂O」串联记忆。',
      null,
    );
  }
  return MockReply(
    '关于「${shortStem(text)}」，可按以下框架分析：\n① 所属知识点是什么？先回顾课本定义或公式；\n② 由已知条件可推出什么中间量？\n③ 目标与已知之间还缺少哪一步？\n写出以上三点的答案，思路基本清晰。\n\n（本地示例回答；配置大模型 API 后将由模型结合你的知识库作答。）',
    null,
  );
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
    } catch (e) { logIgnored(e); }
    try {
      return jsonDecode(
        t.replaceAllMapped(RegExp(r',\s*([}\]])'), (m) => m.group(1)!),
      );
    } catch (e) { logIgnored(e); }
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
  final verdict = normalizeVerdict(
    '${m['verdict'] ?? m['grade'] ?? m['judge'] ?? m['result'] ?? ''}'.trim(),
  );
  final scoreRaw = m['score'];
  final fullRaw = m['fullScore'] ?? m['full_score'] ?? 10;
  var score = _num(scoreRaw, double.nan);
  var fullScore = _num(fullRaw, double.nan);
  // 无评分细则：模型只给三档判定（score/fullScore 可省略），内部归一到 1 / 0.5 / 0
  if (verdict.isNotEmpty && (score.isNaN || fullScore.isNaN || fullScore <= 0)) {
    fullScore = 1;
    score = verdictRatio(verdict);
  }
  if (score.isNaN || fullScore.isNaN || fullScore <= 0) {
    throw const FormatException('score/fullScore 无效');
  }
  final estRaw = m.containsKey('isEstimate')
      ? m['isEstimate']
      : (m.containsKey('estimate') ? m['estimate'] : m['is_estimate']);
  final isEstimate = verdict.isNotEmpty || estRaw == true || estRaw == 'true';
  final errors = <ReportError>[];
  if (m['errors'] is List) {
    for (final e in (m['errors'] as List)) {
      if (e is Map) {
        errors.add(
          ReportError(
            title: (e['title'] ?? e['name'] ?? '问题').toString(),
            detail: (e['detail'] ?? e['desc'] ?? '').toString(),
          ),
        );
      }
    }
  }
  final similar = <SimilarQuestion>[];
  final simRaw = m['similar'] ?? m['similarQuestions'];
  if (simRaw is List) {
    for (final s in simRaw) {
      if (s is Map) {
        similar.add(
          SimilarQuestion(
            stem: (s['stem'] ?? s['question'] ?? '').toString(),
            kp: (s['kp'] ?? '').toString(),
            level: (s['level'] ?? '').toString(),
          ),
        );
      }
    }
  }
  final knowledge = <String>[];
  if (m['knowledge'] is List) {
    for (final k in (m['knowledge'] as List)) {
      if (k != null) knowledge.add(k.toString());
    }
  }
  final weakPoints = <String>[];
  if (m['weakPoints'] is List) {
    for (final k in (m['weakPoints'] as List)) {
      if (k != null && k.toString().trim().isNotEmpty) {
        weakPoints.add(k.toString().trim());
      }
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
    verdict: verdict,
    comment: (m['comment'] ?? '').toString(),
    knowledge: knowledge,
    weakPoints: weakPoints,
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
        rows.add(
          ExamRow(
            no: (r['no'] ?? idx).toString(),
            type: (r['type'] ?? '题目').toString(),
            full: full,
            got: got,
            reason: reason.isEmpty ? '—' : reason,
          ),
        );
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
        causes.add(
          ExamCause(
            name: (c['name'] ?? c['title'] ?? '失分原因').toString(),
            lose: lose,
            tone: 'danger',
            desc: (c['desc'] ?? c['detail'] ?? '').toString(),
          ),
        );
      }
    }
  }
  var maxLose = 0.0;
  for (final c in causes) {
    if (c.lose > maxLose) maxLose = c.lose;
  }
  if (maxLose <= 0) maxLose = 1;
  for (var i = 0; i < causes.length; i++) {
    causes[i].tone = (i < 2 || causes[i].lose >= maxLose * 0.85)
        ? 'danger'
        : 'warning';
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
    lost: ((fullScore - score) * 10).round() / 10 < 0
        ? 0
        : ((fullScore - score) * 10).round() / 10,
    weakModule: causes.isNotEmpty
        ? causes[0].name
        : (m['weakModule'] ?? '—').toString(),
    maxLose: maxLose,
    rows: rows,
    causes: causes,
    advices: advices,
  );
}

/* 相似题归一化 */
List<SimilarQuestion> normalizeSimilarList(
  dynamic arr, {
  String kpFallback = '同型巩固',
}) {
  dynamic raw = arr;
  if (raw is Map) {
    raw =
        raw['similar'] ??
        raw['questions'] ??
        raw['items'] ??
        raw['data'] ??
        raw['list'];
  }
  if (raw is! List) throw const FormatException('返回格式异常');
  final out = <SimilarQuestion>[];
  for (final q in raw) {
    if (q is! Map) continue;
    final stem = (q['stem'] ?? q['question'] ?? '').toString().trim();
    if (stem.isEmpty) continue;
    final kp = (q['kp'] ?? q['knowledge'] ?? '').toString().trim();
    final level = (q['level'] ?? '').toString().trim();
    out.add(
      SimilarQuestion(
        stem: stem,
        kp: kp.isEmpty ? kpFallback : kp,
        level: level.isEmpty ? '基础 · 同型' : level,
      ),
    );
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
      out.add(
        DailyQuestion(
          id: 'ai-${DateTime.now().millisecondsSinceEpoch}-${out.length}',
          kp: (q['kp'] ?? '综合').toString(),
          stem: q['stem'].toString(),
          level: (q['level'] ?? '★★★☆☆').toString(),
          time: (q['time'] ?? '6 分钟').toString(),
          reason: (q['reason'] ?? 'AI 推荐').toString(),
          subject: (q['subject'] ?? '综合').toString(),
          answer: (q['answer'] ?? '').toString(),
          analysis: (q['analysis'] ?? '').toString(),
        ),
      );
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
