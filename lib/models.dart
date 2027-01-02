import 'dart:convert';
import 'dart:typed_data';

import 'engine.dart' show normalizeExamReport;

/// 「摸鱼一刻」彩蛋对应的网页地址（云游二高在线版，应用内 WebView 直接访问）
const String kMoyuUrl = 'https://yy2g.cxhhh.cn/play/';

/* ============================================================
 * 拾学 AI · 数据模型
 * ============================================================ */

/// 应用版本号（与 pubspec.yaml 保持一致，展示在「我的」页与备份文件中）
const String kAppVersion = '1.6.40';

String _s(dynamic v, [String d = '']) {
  if (v == null) return d;
  final s = v.toString();
  return s.isEmpty ? d : s;
}

double _d(dynamic v, [double d = 0]) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim()) ?? d;
  return d;
}

int _i(dynamic v, [int d = 0]) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim()) ?? d;
  return d;
}

bool _b(dynamic v) => v == true || v == 'true';

List<String> _strList(dynamic v) {
  if (v is List)
    return v
        .map((e) => e == null ? '' : e.toString())
        .where((e) => e.isNotEmpty)
        .toList();
  return <String>[];
}

List<Map<String, dynamic>> _mapList(dynamic v) {
  if (v is List) {
    return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }
  return <Map<String, dynamic>>[];
}

String fmtScore(num v) {
  if (v == v.roundToDouble()) return v.round().toString();
  return v.toStringAsFixed(1);
}

/* ---------------- 设置 ---------------- */
class Settings {
  String llmBaseUrl;
  String llmKey;
  String llmModel;
  String llmVisionModel;
  bool llmWebSearch;

  /// 深度思考：开启后对支持的模型请求思考模式，并实时展示思考过程
  bool llmThinking;
  String accent;
  String theme;
  bool devMode;
  bool devFps;

  /// 性能监控浮窗紧凑模式：只显示精简两行指标与底部细内存条，大幅减少遮挡
  bool devPerfCompact;

  /// 开发者选项中的演示模式：开启后未接入模型时使用本地示例数据，默认关闭
  bool demoMode;

  /// 强制横屏：默认关闭跟随传感器旋转；词典笔等设备可在开发者选项中开启
  bool forceLandscape;

  /// 强制竖屏：开发者选项中开启，与强制横屏互斥
  bool forcePortrait;

  /// 性能模式：默认开启，跳过毛玻璃高斯模糊等重特效，降低低端设备渲染开销
  bool perfMode;

  /// 电脑模式（手动开关，开发者选项控制）：开启后启用电脑端行为
  /// （隐藏拍摄、提供「手机联动」扫码入口、侧边栏出现「手机联动」入口）。
  /// 不再按运行平台自动识别设备信息。
  bool pcMode;

  /// 内置输入法开关（「我的」页开启后，全 App 输入框改用自带拼音键盘）
  bool imeEnabled;

  /// 内置输入法中文键位：qwerty（26 键）| t9（九键）
  String imeLayout;

  /// 使用随应用打包的 HarmonyOS Sans SC 字体（关闭时使用系统字体）
  bool useBuiltinFont;

  /// 界面字号倍率（0.9~1.5），默认 1.1；合法档位见 theme.dart 的 kFontScaleOptions
  double fontScale;

  /// 自定义价格（元 / 百万 token），用于消息底部成本估算；0 表示未填写
  double priceIn;
  double priceOut;
  double priceCache;

  Settings({
    this.llmBaseUrl = 'https://api.deepseek.com/v1',
    this.llmKey = '',
    this.llmModel = 'deepseek-flash',
    this.llmVisionModel = '',
    this.llmWebSearch = false,
    this.llmThinking = true,
    this.accent = 'green',
    this.theme = 'system',
    this.devMode = false,
    this.devFps = false,
    this.devPerfCompact = false,
    this.demoMode = false,
    this.pcMode = false,
    this.forceLandscape = false,
    this.forcePortrait = false,
    this.perfMode = false,
    this.imeEnabled = false,
    this.imeLayout = 'qwerty',
    this.useBuiltinFont = false,
    this.fontScale = 1.1,
    this.priceIn = 0,
    this.priceOut = 0,
    this.priceCache = 0,
  });

  /// 按自定义单价估算一次用量的费用（元）
  double estimateCost(
    int prompt,
    int completion,
    int reasoning, {
    int cacheHit = 0,
  }) {
    final p = prompt < 0 ? 0 : prompt;
    final c = completion < 0 ? 0 : completion;
    // 输入价未填时：若填了输出价，按输出价折算输入
    final inPrice = priceIn > 0 ? priceIn : priceOut;
    final cachePrice = priceCache > 0 ? priceCache : inPrice;
    final hit = cacheHit < 0 ? 0 : (cacheHit > p ? p : cacheHit);
    return (hit * cachePrice + (p - hit) * inPrice + (c + reasoning) * priceOut) /
        1e6;
  }

  factory Settings.defaults() => Settings();

  factory Settings.fromJson(Map<String, dynamic> j) {
    // 旧版本可能存过演示模式 / Dify 接入（mode、baseUrl、workflowKey），
    // 现已统一为「大模型 API」，多余字段读取时直接忽略。
    final d = Settings();
    final fl = j.containsKey('forceLandscape') ? _b(j['forceLandscape']) : false;
    final fp = j.containsKey('forcePortrait') ? _b(j['forcePortrait']) : false;
    return Settings(
      llmBaseUrl: _s(j['llmBaseUrl'], d.llmBaseUrl),
      llmKey: _s(j['llmKey'], ''),
      llmModel: _s(j['llmModel'], d.llmModel),
      llmVisionModel: _s(j['llmVisionModel'], ''),
      llmWebSearch: _b(j['llmWebSearch']),
      llmThinking: j.containsKey('llmThinking') ? _b(j['llmThinking']) : true,
      accent: _s(j['accent'], d.accent),
      theme: _s(j['theme'], d.theme),
      devMode: _b(j['devMode']),
      devFps: _b(j['devFps']),
      devPerfCompact: _b(j['devPerfCompact']),
      demoMode: _b(j['demoMode']),
      pcMode: _b(j['pcMode']),
      forceLandscape: fl,
      forcePortrait: fl ? false : fp,
      perfMode: j.containsKey('perfMode') ? _b(j['perfMode']) : false,
      imeEnabled: _b(j['imeEnabled']),
      imeLayout: _s(j['imeLayout'], 'qwerty') == 't9' ? 't9' : 'qwerty',
      useBuiltinFont: _b(j['useBuiltinFont']),
      fontScale: _d(j['fontScale'], 1.1).clamp(0.9, 1.5).toDouble(),
      priceIn: _d(j['priceIn']),
      priceOut: _d(j['priceOut']),
      priceCache: _d(j['priceCache']),
    );
  }

  Map<String, dynamic> toJson({bool includeKey = true}) => {
    'llmBaseUrl': llmBaseUrl,
    if (includeKey) 'llmKey': llmKey,
    'llmModel': llmModel,
    'llmVisionModel': llmVisionModel,
    'llmWebSearch': llmWebSearch,
    'llmThinking': llmThinking,
    'accent': accent,
    'theme': theme,
    'devMode': devMode,
    'devFps': devFps,
    'devPerfCompact': devPerfCompact,
    'demoMode': demoMode,
    'pcMode': pcMode,
    'forceLandscape': forceLandscape,
    'forcePortrait': forcePortrait,
    'perfMode': perfMode,
    'imeEnabled': imeEnabled,
    'imeLayout': imeLayout,
    'useBuiltinFont': useBuiltinFont,
    'fontScale': fontScale,
    'priceIn': priceIn,
    'priceOut': priceOut,
    'priceCache': priceCache,
  };

  String get modeLabel => '大模型 API';

  bool get llmReady =>
      llmBaseUrl.trim().isNotEmpty &&
      llmKey.trim().isNotEmpty &&
      llmModel.trim().isNotEmpty;

  /// 当前配置是否已经完成（可以真正调用 AI）
  bool get ready => llmReady;

  /// 界面副标题 / 状态栏展示用：未配置完整时明确显示「未配置 API」
  String get statusLabel => ready ? modeLabel : '未配置 API';

  String get llmUrl => llmBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  /// Files API 根地址：DeepSeek 的对话接口是 `{base}/v1/chat/completions`，
  /// 而文件接口在 `{base}/files`，这里去掉末尾的版本段（/v1、/beta 等）。
  String get filesUrl {
    var u = llmUrl;
    final m = RegExp(r'/(v\d+|beta)$', caseSensitive: false).firstMatch(u);
    if (m != null) u = u.substring(0, m.start);
    return '$u/files';
  }

  /// 传图时使用的模型：填了视觉模型就用它；留空默认直接用文本模型处理图片
  /// （支持多模态的模型本身就能读图，无需再单独填写视觉模型）
  String get imageModel {
    final v = llmVisionModel.trim();
    return v.isEmpty ? llmModel.trim() : v;
  }
}

/* ---------------- 学习档案 ---------------- */
class Profile {
  String name;

  /// 头像图片（data URL）；为空时回退为姓名首字头像
  String avatar;

  Profile({this.name = '高三学习者', this.avatar = ''});

  bool get hasAvatar => avatar.trim().isNotEmpty;

  factory Profile.fromJson(Map<String, dynamic> j) {
    final d = Profile();
    return Profile(
      name: _s(j['name'], d.name),
      avatar: _s(j['avatar'], ''),
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'avatar': avatar,
  };

  String get avatarChar {
    final n = name.trim();
    if (n.isEmpty) return '拾';
    return n.runes.first.toString().isEmpty
        ? '拾'
        : String.fromCharCode(n.runes.first);
  }
}

/// 一个知识点的掌握状态。mastery 越高越接近掌握，低于 0.75 视为薄弱。
class WeakPoint {
  String kp;
  double mastery;
  int seen;
  int solved;
  String lastAt;

  WeakPoint({
    required this.kp,
    this.mastery = 0.4,
    this.seen = 1,
    this.solved = 0,
    this.lastAt = '',
  });

  bool get isWeak => mastery < 0.75;

  factory WeakPoint.fromJson(Map<String, dynamic> j) => WeakPoint(
    kp: _s(j['kp']),
    mastery: _d(j['mastery'], 0.4).clamp(0.0, 1.0),
    seen: _i(j['seen'], 1),
    solved: _i(j['solved']),
    lastAt: _s(j['lastAt']),
  );

  Map<String, dynamic> toJson() => {
    'kp': kp,
    'mastery': mastery,
    'seen': seen,
    'solved': solved,
    'lastAt': lastAt,
  };
}

class Memory {
  int days;
  int checked;
  List<WeakPoint> points;
  String lastDate;

  Memory({
    this.days = 0,
    this.checked = 0,
    List<WeakPoint>? points,
    this.lastDate = '',
  }) : points = points ?? [];

  /// 供旧代码与 UI 使用的薄弱知识点名列表（按 mastery 从低到高）
  List<String> get weak =>
      points.where((p) => p.isWeak).map((p) => p.kp).toList();

  /// 薄弱点按「最久未练 + 掌握度最低」排序，供薄弱页展示
  List<WeakPoint> get weakPointsSorted {
    final list = points.where((p) => p.isWeak).toList();
    list.sort((a, b) {
      final ta = DateTime.tryParse(a.lastAt);
      final tb = DateTime.tryParse(b.lastAt);
      final ca = ta == null ? 0 : ta.millisecondsSinceEpoch;
      final cb = tb == null ? 0 : tb.millisecondsSinceEpoch;
      final byTime = ca.compareTo(cb);
      return byTime != 0 ? byTime : a.mastery.compareTo(b.mastery);
    });
    return list;
  }

  factory Memory.fromJson(Map<String, dynamic> j) {
    final rawPoints = j['points'];
    final pts = <WeakPoint>[];
    if (rawPoints is List) {
      for (final e in rawPoints) {
        if (e is Map) pts.add(WeakPoint.fromJson(Map<String, dynamic>.from(e)));
      }
    } else {
      // v1.x 迁移：旧的 weak 字符串列表按初始掌握度 0.4 转为 WeakPoint
      for (final k in _strList(j['weak'])) {
        pts.add(WeakPoint(kp: k));
      }
    }
    return Memory(
      days: _i(j['days']),
      checked: _i(j['checked']),
      points: pts,
      lastDate: _s(j['lastDate']),
    );
  }

  Map<String, dynamic> toJson() => {
    'days': days,
    'checked': checked,
    'points': points.map((p) => p.toJson()).toList(),
    'weak': weak,
    'lastDate': lastDate,
  };
}

/* ---------------- 报告 ---------------- */
class ReportError {
  String title;
  String detail;

  /// 错误位置标注：错误原文片段及其说明（可为空）
  String quote;
  String note;
  ReportError({
    this.title = '',
    this.detail = '',
    this.quote = '',
    this.note = '',
  });
  factory ReportError.fromJson(Map<String, dynamic> j) => ReportError(
    title: _s(j['title'], '问题'),
    detail: _s(j['detail']),
    quote: _s(j['quote']),
    note: _s(j['note']),
  );
  Map<String, dynamic> toJson() => {
    'title': title,
    'detail': detail,
    if (quote.isNotEmpty) 'quote': quote,
    if (note.isNotEmpty) 'note': note,
  };
}

class SimilarQuestion {
  String stem;
  String kp;
  String level;
  SimilarQuestion({this.stem = '', this.kp = '', this.level = ''});
  factory SimilarQuestion.fromJson(Map<String, dynamic> j) => SimilarQuestion(
    stem: _s(j['stem']),
    kp: _s(j['kp']),
    level: _s(j['level']),
  );
  Map<String, dynamic> toJson() => {'stem': stem, 'kp': kp, 'level': level};
}

class SingleReport {
  String topic;
  double score;
  double fullScore;
  bool isEstimate;

  /// 无评分细则时的三档判定：全对 / 半对 / 全错（有评分细则时为空串）
  String verdict;
  String comment;
  List<String> knowledge;
  List<String> weakPoints;
  List<ReportError> errors;
  List<SimilarQuestion> similar;
  List<String> tips;
  bool fromLLM;
  bool offline;
  String offlineMsg;
  String? originId;
  String? originKind;
  bool rated;

  /// 批改过程中由 AI 调用工具生成的辅助呈现内容（卡片/函数图像/HTML 演示）
  List<HtmlCard> cards;
  String? plot;
  String html;
  String htmlTitle;

  SingleReport({
    this.topic = 'generic',
    this.score = 0,
    this.fullScore = 12,
    this.isEstimate = false,
    this.verdict = '',
    this.comment = '',
    List<String>? knowledge,
    List<String>? weakPoints,
    List<ReportError>? errors,
    List<SimilarQuestion>? similar,
    List<String>? tips,
    this.fromLLM = false,
    this.offline = false,
    this.offlineMsg = '',
    this.originId,
    this.originKind,
    this.rated = false,
    List<HtmlCard>? cards,
    this.plot,
    this.html = '',
    this.htmlTitle = '',
  }) : knowledge = knowledge ?? [],
       weakPoints = weakPoints ?? [],
       errors = errors ?? [],
       similar = similar ?? [],
       tips = tips ?? [],
       cards = cards ?? [];

  factory SingleReport.fromJson(Map<String, dynamic> j) => SingleReport(
    topic: _s(j['topic'], 'generic'),
    score: _d(j['score']),
    fullScore: _d(j['fullScore'], 12),
    isEstimate: _b(j['isEstimate']),
    verdict: normalizeVerdict(_s(j['verdict'])),
    comment: _s(j['comment']),
    knowledge: _strList(j['knowledge']),
    weakPoints: _strList(j['weakPoints']),
    errors: _mapList(j['errors']).map(ReportError.fromJson).toList(),
    similar: _mapList(j['similar']).map(SimilarQuestion.fromJson).toList(),
    tips: _strList(j['tips']),
    fromLLM: _b(j['fromLLM']),
    offline: _b(j['offline']),
    offlineMsg: _s(j['offlineMsg']),
    originId: j['originId'] == null ? null : _s(j['originId']),
    originKind: j['originKind'] == null ? null : _s(j['originKind']),
    rated: _b(j['rated']),
    cards: _mapList(j['cards']).map(HtmlCard.fromJson).toList(),
    plot: j['plot'] == null ? null : _s(j['plot']),
    html: _s(j['html']),
    htmlTitle: _s(j['htmlTitle']),
  );

  Map<String, dynamic> toJson() => {
    'topic': topic,
    'score': score,
    'fullScore': fullScore,
    'isEstimate': isEstimate,
    if (verdict.isNotEmpty) 'verdict': verdict,
    'comment': comment,
    'knowledge': knowledge,
    'weakPoints': weakPoints,
    'errors': errors.map((e) => e.toJson()).toList(),
    'similar': similar.map((e) => e.toJson()).toList(),
    'tips': tips,
    'fromLLM': fromLLM,
    'offline': offline,
    'offlineMsg': offlineMsg,
    if (originId != null) 'originId': originId,
    if (originKind != null) 'originKind': originKind,
    'rated': rated,
    if (cards.isNotEmpty) 'cards': cards.map((c) => c.toJson()).toList(),
    if (plot != null) 'plot': plot,
    if (html.isNotEmpty) 'html': html,
    if (htmlTitle.isNotEmpty) 'htmlTitle': htmlTitle,
  };

  double get ratio =>
      fullScore <= 0 ? 0 : (score / fullScore).clamp(0.0, 1.0).toDouble();

  /// 没有评分细则时用三档判定（全对 / 半对 / 全错）替代具体分数
  bool get usesVerdict => verdict.trim().isNotEmpty || isEstimate;

  /// 三档结论文案：优先模型给出的 verdict，旧数据按得分率回推
  String get gradeLabel {
    final v = verdict.trim();
    if (v.isNotEmpty) return v;
    if (ratio >= 0.95) return '全对';
    if (ratio > 0.05) return '半对';
    return '全错';
  }

  bool get allCorrect => usesVerdict && gradeLabel == '全对';
}

/// 把模型给出的判定文案归一到三档：全对 / 半对 / 全错；无法识别返回空串
String normalizeVerdict(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return '';
  if (s.contains('半对') || s.contains('部分') || s.contains('一半')) return '半对';
  if (s.contains('全错') ||
      s.contains('全不对') ||
      s.contains('完全错') ||
      s.contains('错误') ||
      s == '错' ||
      s.contains('不会')) {
    return '全错';
  }
  if (s.contains('全对') || s.contains('正确') || s == '对' || s.contains('满分')) {
    return '全对';
  }
  return '';
}

/// 从报告/错题 JSON 生成分数文案：无评分细则时返回 全对/半对/全错，否则返回「x/y 分」
String reportScoreText(Map<String, dynamic> r) {
  final v = normalizeVerdict('${r['verdict'] ?? ''}');
  if (v.isNotEmpty) return v;
  final s = num.tryParse('${r['score']}') ?? 0;
  final f = num.tryParse('${r['fullScore']}') ?? 0;
  final isEst = r['isEstimate'] == true || r['isEstimate'] == 'true';
  if (isEst) {
    if (f > 0 && s >= f) return '全对';
    return s > 0 ? '半对' : '全错';
  }
  if (f <= 0) return '—';
  return '${fmtScore(s)}/${fmtScore(f)} 分';
}

/// 三档判定对应的得分率：全对 1 / 半对 0.5 / 全错 0
double verdictRatio(String verdict) {
  switch (normalizeVerdict(verdict)) {
    case '全对':
      return 1;
    case '半对':
      return 0.5;
    default:
      return 0;
  }
}

class ExamRow {
  String no;
  String type;
  double full;
  double got;
  String reason;
  ExamRow({
    this.no = '',
    this.type = '题目',
    this.full = 0,
    this.got = 0,
    this.reason = '—',
  });
  factory ExamRow.fromJson(Map<String, dynamic> j) => ExamRow(
    no: _s(j['no']),
    type: _s(j['type'], '题目'),
    full: _d(j['full']),
    got: _d(j['got']),
    reason: _s(j['reason'], '—'),
  );
  Map<String, dynamic> toJson() => {
    'no': no,
    'type': type,
    'full': full,
    'got': got,
    'reason': reason,
  };
}

class ExamCause {
  String name;
  double lose;
  String tone;
  String desc;
  ExamCause({
    this.name = '',
    this.lose = 0,
    this.tone = 'danger',
    this.desc = '',
  });
  factory ExamCause.fromJson(Map<String, dynamic> j) => ExamCause(
    name: _s(j['name'], '失分原因'),
    lose: _d(j['lose']),
    tone: _s(j['tone'], 'danger'),
    desc: _s(j['desc']),
  );
  Map<String, dynamic> toJson() => {
    'name': name,
    'lose': lose,
    'tone': tone,
    'desc': desc,
  };
}

class ExamReport {
  String title;
  double score;
  double fullScore;
  int rate;
  int count;
  double lost;
  String weakModule;
  double maxLose;
  List<ExamRow> rows;
  List<ExamCause> causes;
  List<String> advices;
  bool fromLLM;
  bool offline;
  String offlineMsg;

  /// 批改过程中由 AI 调用工具生成的辅助呈现内容
  List<HtmlCard> cards;
  String? plot;
  String html;
  String htmlTitle;

  ExamReport({
    this.title = '整卷批改报告',
    this.score = 0,
    this.fullScore = 0,
    this.rate = 0,
    this.count = 0,
    this.lost = 0,
    this.weakModule = '—',
    this.maxLose = 1,
    List<ExamRow>? rows,
    List<ExamCause>? causes,
    List<String>? advices,
    this.fromLLM = false,
    this.offline = false,
    this.offlineMsg = '',
    List<HtmlCard>? cards,
    this.plot,
    this.html = '',
    this.htmlTitle = '',
  }) : rows = rows ?? [],
       causes = causes ?? [],
       advices = advices ?? [],
       cards = cards ?? [];

  factory ExamReport.fromJson(Map<String, dynamic> j) => ExamReport(
    title: _s(j['title'], '整卷批改报告'),
    score: _d(j['score']),
    fullScore: _d(j['fullScore']),
    rate: _i(j['rate']),
    count: _i(j['count']),
    lost: _d(j['lost']),
    weakModule: _s(j['weakModule'], '—'),
    maxLose: _d(j['maxLose'], 1) <= 0 ? 1 : _d(j['maxLose'], 1),
    rows: _mapList(j['rows']).map(ExamRow.fromJson).toList(),
    causes: _mapList(j['causes']).map(ExamCause.fromJson).toList(),
    advices: _strList(j['advices']),
    fromLLM: _b(j['fromLLM']),
    offline: _b(j['offline']),
    offlineMsg: _s(j['offlineMsg']),
    cards: _mapList(j['cards']).map(HtmlCard.fromJson).toList(),
    plot: j['plot'] == null ? null : _s(j['plot']),
    html: _s(j['html']),
    htmlTitle: _s(j['htmlTitle']),
  );

  Map<String, dynamic> toJson() => {
    'title': title,
    'score': score,
    'fullScore': fullScore,
    'rate': rate,
    'count': count,
    'lost': lost,
    'weakModule': weakModule,
    'maxLose': maxLose,
    'rows': rows.map((e) => e.toJson()).toList(),
    'causes': causes.map((e) => e.toJson()).toList(),
    'advices': advices,
    'fromLLM': fromLLM,
    'offline': offline,
    'offlineMsg': offlineMsg,
    if (cards.isNotEmpty) 'cards': cards.map((c) => c.toJson()).toList(),
    if (plot != null) 'plot': plot,
    if (html.isNotEmpty) 'html': html,
    if (htmlTitle.isNotEmpty) 'htmlTitle': htmlTitle,
  };
}

/* ---------------- 对话消息 ---------------- */
/// 回答正文中内嵌的网页小卡片（render_card 工具）：宽度铺满正文列，
/// 高度由页面内容自适应。
/// [offset] 记录卡片插入在正文中的字符位置，便于按模型需要的位置显示。
class HtmlCard {
  String title;
  String html;

  /// 预览图像（data:image/... 或 http(s) 图片链接，可选）
  String image;

  /// 外部内容链接（http/https 网页地址，可选）
  String url;

  /// 旧版由模型指定的宽高比（宽 ÷ 高），仅为兼容旧数据保留，渲染时已忽略
  double aspect;

  /// 在所属消息 text 中的插入位置（字符偏移）
  int offset;

  HtmlCard({
    this.title = '',
    this.html = '',
    this.image = '',
    this.url = '',
    this.aspect = 16 / 9,
    this.offset = 0,
  });

  /// 富文本 HTML、预览图、外部链接三者至少有一项即可展示
  bool get hasContent =>
      html.trim().isNotEmpty ||
      image.trim().isNotEmpty ||
      url.trim().isNotEmpty;

  factory HtmlCard.fromJson(Map<String, dynamic> j) {
    var a = 16 / 9;
    final raw = j['aspect'];
    if (raw is num) a = raw.toDouble();
    if (!a.isFinite || a <= 0) a = 16 / 9;
    a = a.clamp(0.4, 3.5).toDouble();
    return HtmlCard(
      title: _s(j['title']),
      html: _s(j['html']),
      image: _s(j['image']),
      url: _s(j['url']),
      aspect: a,
      offset: _i(j['offset']),
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'html': html,
    if (image.isNotEmpty) 'image': image,
    if (url.isNotEmpty) 'url': url,
    'aspect': aspect,
    'offset': offset,
  };
}

/// Ask_user 提问项：支持单选（multi=false）或多选（multi=true）
class AskItem {
  final String text;
  final bool multi;
  final List<String> options;

  const AskItem(this.text, {this.multi = false, this.options = const []});

  factory AskItem.fromJson(Map<String, dynamic> j) => AskItem(
    _s(j['text'], _s(j['question'])).trim(),
    multi: _b(j['multi']) || _s(j['type']).toLowerCase() == 'multi',
    options: _strList(j['options']),
  );

  Map<String, dynamic> toJson() => {
    'text': text,
    if (multi) 'multi': true,
    'options': options,
  };
}

/// Memory 工具可编辑的记忆条目：薄弱点（weakness）/ 学习偏好（preference）/ 背景备注（other）
class AgentMemoryItem {
  String id;
  String kind;
  String content;
  String updatedAt;

  AgentMemoryItem({
    required this.id,
    this.kind = 'weakness',
    required this.content,
    this.updatedAt = '',
  });

  factory AgentMemoryItem.fromJson(Map<String, dynamic> j) => AgentMemoryItem(
    id: _s(j['id']),
    kind: _s(j['kind'], 'weakness'),
    content: _s(j['content']),
    updatedAt: _s(j['updatedAt']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'content': content,
    'updatedAt': updatedAt,
  };
}

/* ---------------- LLM 工具调用（show / modify / ask_for_upload / show_report） ---------------- */

/// modify 工具对「上一条 AI 消息」的单个字段修改。
class ToolPatch {
  final String field;
  final dynamic value;
  const ToolPatch(this.field, this.value);
}

/// 单题批改报告的一个小题（show_report 的 items 元素，结构对齐 SingleReport）。
class ReportItem {
  String no;
  String stem;
  String topic;
  double score;
  double fullScore;
  bool isEstimate;

  /// 无评分细则时的三档判定：全对 / 半对 / 全错（有评分细则时为空串）
  String verdict;
  String comment;
  List<String> knowledge;
  List<String> weakPoints;
  List<ReportError> errors;
  List<String> tips;

  ReportItem({
    this.no = '',
    this.stem = '',
    this.topic = 'generic',
    this.score = 0,
    this.fullScore = 0,
    this.isEstimate = false,
    this.verdict = '',
    this.comment = '',
    List<String>? knowledge,
    List<String>? weakPoints,
    List<ReportError>? errors,
    List<String>? tips,
  }) : knowledge = knowledge ?? [],
       weakPoints = weakPoints ?? [],
       errors = errors ?? [],
       tips = tips ?? [];

  /// 没有评分细则时用三档判定替代具体分数
  bool get usesVerdict =>
      isEstimate || normalizeVerdict(verdict).isNotEmpty;

  double get _ratio =>
      fullScore <= 0 ? 0 : (score / fullScore).clamp(0.0, 1.0).toDouble();

  String get gradeLabel {
    final v = normalizeVerdict(verdict);
    if (v.isNotEmpty) return v;
    if (_ratio >= 0.95) return '全对';
    if (_ratio > 0.05) return '半对';
    return '全错';
  }

  /// 是否全对（用于隐藏「存入错题本」等）
  bool get allCorrect {
    if (usesVerdict) return gradeLabel == '全对';
    return fullScore > 0 && score >= fullScore && errors.isEmpty;
  }

  factory ReportItem.fromJson(Map<String, dynamic> j) {
    final errs = _mapList(j['errors']).map(ReportError.fromJson).toList();
    // annotations（错误位置标注）并入 errors：有 title/detail 的优先，仅有 quote/note 的生成「标注」条
    for (final a in _mapList(j['annotations'])) {
      final quote = _s(a['quote'] ?? a['text'] ?? a['error']);
      final note = _s(a['note'] ?? a['comment'] ?? a['detail']);
      if (quote.isEmpty && note.isEmpty) continue;
      errs.add(
        ReportError(
          title: _s(
            a['title'],
            quote.isEmpty
                ? '错误标注'
                : '标注：${quote.length > 18 ? '${quote.substring(0, 18)}…' : quote}',
          ),
          detail: _s(a['detail'] ?? note),
          quote: quote,
          note: note,
        ),
      );
    }
    final verdictRaw = _s(
      j['verdict'] ?? j['grade'] ?? j['judge'] ?? j['result'],
    );
    final verdict = normalizeVerdict(verdictRaw);
    // 三档判定：不再使用模型自定的分数，内部按 1 / 0.5 / 0 归一，仅用于得分率等统计
    final useVerdict = verdict.isNotEmpty || _b(j['isEstimate']);
    final givenFull = _d(j['fullScore']);
    final givenScore = _d(j['score']);
    return ReportItem(
      no: _s(j['no']),
      stem: _s(j['stem'] ?? j['question']),
      topic: _s(j['topic'] ?? j['type'], 'generic'),
      score: useVerdict
          ? (verdict.isNotEmpty
                ? verdictRatio(verdict)
                : (givenFull > 0
                      ? (givenScore / givenFull).clamp(0.0, 1.0).toDouble()
                      : 0))
          : givenScore,
      fullScore: useVerdict ? 1 : givenFull,
      isEstimate: useVerdict,
      verdict: verdict,
      comment: _s(j['comment']),
      knowledge: _strList(j['knowledge']),
      weakPoints: _strList(j['weakPoints']),
      errors: errs,
      tips: _strList(j['tips']),
    );
  }

  Map<String, dynamic> toJson() => {
    'no': no,
    if (stem.isNotEmpty) 'stem': stem,
    'topic': topic,
    'score': score,
    'fullScore': fullScore,
    'isEstimate': isEstimate,
    if (verdict.isNotEmpty) 'verdict': verdict,
    'comment': comment,
    'knowledge': knowledge,
    'weakPoints': weakPoints,
    'errors': errors.map((e) => e.toJson()).toList(),
    'tips': tips,
  };

  SingleReport toReport() => SingleReport(
    topic: topic,
    score: score,
    fullScore: usesVerdict ? 1 : (fullScore > 0 ? fullScore : 12),
    isEstimate: usesVerdict,
    verdict: verdict,
    comment: comment,
    knowledge: knowledge,
    weakPoints: weakPoints,
    errors: errors,
    tips: tips,
  );

  static ReportItem fromReport(SingleReport r, {String no = ''}) => ReportItem(
    no: no,
    topic: r.topic,
    score: r.score,
    fullScore: r.fullScore,
    isEstimate: r.isEstimate,
    verdict: r.verdict,
    comment: r.comment,
    knowledge: r.knowledge,
    weakPoints: r.weakPoints,
    errors: r.errors,
    tips: r.tips,
  );
}

/// 错题本条目：由 show_report 生成、用户点「存入错题本」后保存。
/// 结构对齐 SingleReport，同时保留完整原报告 JSON 以便离线查看。
class MistakeEntry {
  String id;
  String savedAt;
  String no;
  String question;
  String knowledge;
  String weakPoint;
  double score;
  double fullScore;
  String comment;
  List<ReportError> errors;
  List<String> tips;
  Map<String, dynamic> report;
  int reviewCount;
  int correctCount;
  String lastReviewAt;
  /// 间隔复习调度：到期时间（毫秒时间戳，0 表示立即到期）、间隔天数、熟练度、连续答对次数
  int dueAt;
  int interval;
  double ease;
  int correctStreak;

  MistakeEntry({
    this.id = '',
    this.savedAt = '',
    this.no = '',
    this.question = '',
    this.knowledge = '',
    this.weakPoint = '',
    this.score = 0,
    this.fullScore = 0,
    this.comment = '',
    List<ReportError>? errors,
    List<String>? tips,
    Map<String, dynamic>? report,
    this.reviewCount = 0,
    this.correctCount = 0,
    this.lastReviewAt = '',
    this.dueAt = 0,
    this.interval = 0,
    this.ease = 2.5,
    this.correctStreak = 0,
  }) : errors = errors ?? [],
       tips = tips ?? [],
       report = report ?? {};

  factory MistakeEntry.fromJson(Map<String, dynamic> j) => MistakeEntry(
    id: _s(j['id']),
    savedAt: _s(j['savedAt']),
    no: _s(j['no']),
    question: _s(j['question']),
    knowledge: _s(j['knowledge']),
    weakPoint: _s(j['weakPoint']),
    score: _d(j['score']),
    fullScore: _d(j['fullScore']),
    comment: _s(j['comment']),
    errors: _mapList(j['errors']).map(ReportError.fromJson).toList(),
    tips: _strList(j['tips']),
    report: j['report'] is Map
        ? Map<String, dynamic>.from(j['report'])
        : <String, dynamic>{},
    reviewCount: _i(j['reviewCount']),
    correctCount: _i(j['correctCount']),
    lastReviewAt: _s(j['lastReviewAt']),
    dueAt: _i(j['dueAt']),
    interval: _i(j['interval']),
    ease: _d(j['ease'], 2.5),
    correctStreak: _i(j['correctStreak']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'savedAt': savedAt,
    'no': no,
    'question': question,
    'knowledge': knowledge,
    'weakPoint': weakPoint,
    'score': score,
    'fullScore': fullScore,
    'comment': comment,
    'errors': errors.map((e) => e.toJson()).toList(),
    'tips': tips,
    'report': report,
    'reviewCount': reviewCount,
    'correctCount': correctCount,
    'lastReviewAt': lastReviewAt,
    'dueAt': dueAt,
    'interval': interval,
    'ease': ease,
    'correctStreak': correctStreak,
  };

  /// 主知识点：优先薄弱点，其次考查知识点，最后错因标题
  String get primaryKp {
    if (weakPoint.trim().isNotEmpty) return weakPoint.trim();
    if (knowledge.trim().isNotEmpty) return knowledge.split('、').first.trim();
    if (errors.isNotEmpty && errors.first.title.trim().isNotEmpty) {
      return errors.first.title.trim();
    }
    return '综合';
  }

  /// 是否到期需要复习（旧数据 dueAt=0 视为立即到期，不会丢失已有错题）
  bool get isDue => dueAt <= DateTime.now().millisecondsSinceEpoch;

  /// 连续答对 3 次视为已稳定
  bool get isSteady => correctStreak >= 3;
}

/// show_report 工具参数解析结果：单题（[items] 为空时取 [item]）或整卷多题。
class ReportToolArgs {
  final ReportItem? item;
  final List<ReportItem> items;
  final ExamReport? exam;
  final String note;

  const ReportToolArgs({
    this.item,
    this.items = const <ReportItem>[],
    this.exam,
    this.note = '',
  });

  bool get isExam => exam != null;

  List<ReportItem> get resolvedItems {
    if (items.isNotEmpty) return items;
    if (item != null) return [item!];
    return const <ReportItem>[];
  }

  int get count => isExam ? exam!.rows.length : resolvedItems.length;

  static ReportToolArgs parse(String raw) {
    dynamic j;
    try {
      j = jsonDecode(raw);
    } catch (_) {
      return const ReportToolArgs();
    }
    if (j is! Map) return const ReportToolArgs();
    final m = Map<String, dynamic>.from(j);
    final note = _s(m['note'] ?? m['summary'] ?? m['message']);
    // 整卷：带 rows / causes / advices
    if (m['rows'] is List || m['causes'] is List) {
      final exam = normalizeExamReport(m, '整卷批改报告');
      return ReportToolArgs(exam: exam, note: note, items: itemsOfExam(exam));
    }
    if (m['items'] is List && (m['items'] as List).isNotEmpty) {
      final items = _mapList(m['items']).map(ReportItem.fromJson).toList();
      for (var i = 0; i < items.length; i++) {
        if (items[i].no.trim().isEmpty) items[i].no = '第 ${i + 1} 题';
      }
      return ReportToolArgs(items: items, note: note);
    }
    final one = ReportItem.fromJson(m);
    if (one.no.trim().isEmpty) one.no = '第 1 题';
    return ReportToolArgs(item: one, note: note);
  }

  /// 整卷逐题拆成报告 item，供报告卡顶部切换 & 存入错题本
  static List<ReportItem> itemsOfExam(ExamReport e) {
    return [
      for (var i = 0; i < e.rows.length; i++)
        ReportItem(
          no: e.rows[i].no.trim().isEmpty
              ? '第 ${i + 1} 题'
              : e.rows[i].no.trim(),
          topic: e.rows[i].type,
          score: e.rows[i].got,
          fullScore: e.rows[i].full,
          isEstimate: false,
          comment: e.rows[i].reason == '—' ? '' : e.rows[i].reason,
          errors: e.rows[i].reason == '—'
              ? const <ReportError>[]
              : [ReportError(title: '失分原因', detail: e.rows[i].reason)],
          tips: [
            for (final c in e.causes)
              if (c.desc.contains(e.rows[i].no) ||
                  c.name.contains(e.rows[i].type))
                '${c.name}：${c.desc}',
            ...e.advices,
          ],
        ),
    ];
  }
}

/// 一次 AI 回复里顺序记录的 LLM 工具调用（show / modify / ask_for_upload / show_report），
/// 用于消息调试里逐条查看调用参数与结果。
class ToolEvent {
  final String name;
  final String arguments;
  final String result;
  const ToolEvent(this.name, this.arguments, [this.result = '']);
}

/// ask_for_upload：请求用户额外上传文字 / 图片 / 文档
class UploadRequest {
  final String reason;
  final String hint;
  final List<String> accept; // text | image | doc

  const UploadRequest({
    this.reason = '',
    this.hint = '',
    this.accept = const [],
  });

  bool get needsText => accept.contains('text');
  bool get needsImage => accept.contains('image');
  bool get needsDoc => accept.contains('doc');

  /// 一句话说明：请求上传什么、为什么
  String get title {
    if (reason.trim().isNotEmpty) return reason.trim();
    final kinds = [
      if (needsText) '文字',
      if (needsImage) '图片',
      if (needsDoc) '文档',
    ];
    return kinds.isEmpty ? '需要你补充上传内容' : '请上传${kinds.join(' / ')}';
  }

  static UploadRequest parse(String raw) {
    dynamic j;
    try {
      j = jsonDecode(raw);
    } catch (_) {
      return const UploadRequest();
    }
    if (j is! Map) return const UploadRequest();
    final accept = _strList(j['accept'])
        .map((e) => e.trim().toLowerCase())
        .where(
          (e) => const {'text', 'image', 'doc', 'document', 'file'}.contains(e),
        )
        .map((e) => e == 'document' || e == 'file' ? 'doc' : e)
        .toSet()
        .toList();
    final reason = _s(j['reason'] ?? j['message'] ?? j['question']);
    final hint = _s(j['hint'] ?? j['placeholder'] ?? j['tip']);
    if (accept.isEmpty &&
        reason.isEmpty &&
        hint.isEmpty &&
        j['accept'] == null) {
      // 完全无法解析：视为无效请求
      return const UploadRequest();
    }
    return UploadRequest(
      reason: reason,
      hint: hint,
      accept: accept.isEmpty ? const ['text', 'image', 'doc'] : accept,
    );
  }
}

/* ---------------- 对话消息 ---------------- */
class ChatMsg {
  String role; // 'ai' | 'user'
  String text;
  String feedback; // '' | 'up' | 'down'
  bool typing;
  bool pending;
  bool thinking;
  bool error;
  String note;
  String? plot;
  String image;
  String docId;
  String docName;

  /// 文档本地缓存路径（用于应用内预览；旧消息可能为空）
  String docPath;
  List<String> extraDocPaths;

  /// 除首张外的其余随消息发送的图片（多图上传）
  List<String> extraImages;

  /// 除首个外的其余随消息发送的文档 file_id（多文档上传）
  List<String> extraDocIds;
  String reasoning;
  int reasoningMs;
  bool reasoningActive;
  DateTime? reasoningStartedAt;
  String toolStatus;
  String html;
  String htmlTitle;
  List<HtmlCard> cards;
  String askQuestion;
  List<String> askOptions;
  List<AskItem> askItems;
  String askAnswer;

  /// show_report 批改报告卡（单题 / 多题 / 整卷）
  ReportToolArgs? reportTool;

  /// ask_for_upload 上传请求（非空时显示上传卡片）
  UploadRequest? uploadRequest;
  String uploadAnswer;

  /// 本条回复涉及的 LLM 工具调用记录（show / modify / ask_for_upload / show_report）
  List<ToolEvent> toolEvents;

  /// 本次回复消耗的 token：输入 / 输出 / 思考 / 输入缓存命中（流式多轮累计）
  int tokPrompt;
  int tokCompletion;
  int tokReasoning;
  int tokCacheHit;

  /// 消息附带的内部功能超链接（点击后打开对应应用内页面，如摸鱼一刻网页）
  String actionUrl;

  /// 开发者模式下关联的 LLM 请求日志（仅本次启动有效，不持久化）
  String logId;

  ChatMsg({
    this.role = 'ai',
    this.text = '',
    this.feedback = '',
    this.typing = false,
    this.pending = false,
    this.thinking = false,
    this.error = false,
    this.note = '',
    this.plot,
    this.image = '',
    this.docId = '',
    this.docName = '',
    this.docPath = '',
    List<String>? extraDocPaths,
    List<String>? extraImages,
    List<String>? extraDocIds,
    this.reasoning = '',
    this.reasoningMs = 0,
    this.reasoningActive = false,
    this.reasoningStartedAt,
    this.toolStatus = '',
    this.html = '',
    this.htmlTitle = '',
    List<HtmlCard>? cards,
    this.askQuestion = '',
    this.askOptions = const <String>[],
    List<AskItem>? askItems,
    this.askAnswer = '',
    this.reportTool,
    this.uploadRequest,
    this.uploadAnswer = '',
    List<ToolEvent>? toolEvents,
    this.tokPrompt = 0,
    this.tokCompletion = 0,
    this.tokReasoning = 0,
    this.tokCacheHit = 0,
    this.actionUrl = '',
    this.logId = '',
  }) : cards = cards ?? <HtmlCard>[],
       extraImages = extraImages ?? const <String>[],
       extraDocIds = extraDocIds ?? const <String>[],
       extraDocPaths = extraDocPaths ?? const <String>[],
       askItems = askItems ?? <AskItem>[],
       toolEvents = toolEvents ?? <ToolEvent>[];

  /// 是否记录过 token 消耗
  bool get hasTokens => tokPrompt + tokCompletion + tokReasoning > 0;

  /// 本条消息携带的全部图片 data URL（含首张）
  List<String> get allImages => [if (image.isNotEmpty) image, ...extraImages];

  /// 本条消息携带的全部文档 file_id（含首个）
  List<String> get allDocIds => [
    if (docId.trim().isNotEmpty) docId.trim(),
    ...extraDocIds,
  ];

  /// 本条消息携带的全部文档本地路径（含首个，用于应用内预览）
  List<String> get allDocPaths => [
    if (docPath.trim().isNotEmpty) docPath.trim(),
    ...extraDocPaths.where((p) => p.trim().isNotEmpty),
  ];

  factory ChatMsg.fromJson(Map<String, dynamic> j) => ChatMsg(
    role: _s(j['role'], 'ai'),
    text: _s(j['text']),
    feedback: _s(j['feedback']),
    typing: false,
    pending: false,
    thinking: false,
    error: _b(j['error']),
    note: _s(j['note']),
    plot: j['plot'] == null ? null : _s(j['plot']),
    image: _s(j['image']),
    docId: _s(j['docId']),
    docName: _s(j['docName']),
    docPath: _s(j['docPath']),
    extraDocPaths: _strList(j['extraDocPaths']),
    extraImages: _strList(j['extraImages']),
    extraDocIds: _strList(j['extraDocIds']),
    reasoning: _s(j['reasoning']),
    reasoningMs: _i(j['reasoningMs']),
    html: _s(j['html']),
    htmlTitle: _s(j['htmlTitle']),
    cards: j['cards'] is List
        ? (j['cards'] as List)
              .whereType<Map>()
              .map((e) => HtmlCard.fromJson(Map<String, dynamic>.from(e)))
              .where((c) => c.hasContent)
              .toList()
        : <HtmlCard>[],
    askQuestion: _s(j['askQuestion']),
    askOptions: _strList(j['askOptions']),
    askItems: j['askItems'] is List
        ? (j['askItems'] as List)
              .whereType<Map>()
              .map((e) => AskItem.fromJson(Map<String, dynamic>.from(e)))
              .where((q) => q.text.isNotEmpty)
              .toList()
        : <AskItem>[],
    askAnswer: _s(j['askAnswer']),
    reportTool: j['reportTool'] is Map
        ? ReportToolArgs.parse(jsonEncode(j['reportTool']))
        : null,
    uploadRequest: j['uploadRequest'] is Map
        ? UploadRequest.parse(jsonEncode(j['uploadRequest']))
        : null,
    uploadAnswer: _s(j['uploadAnswer']),
    toolEvents: j['toolEvents'] is List
        ? (j['toolEvents'] as List)
              .whereType<Map>()
              .map(
                (e) => ToolEvent(
                  _s(e['name']),
                  _s(e['arguments']),
                  _s(e['result']),
                ),
              )
              .toList()
        : <ToolEvent>[],
    tokPrompt: _i(j['tokPrompt']),
    tokCompletion: _i(j['tokCompletion']),
    tokReasoning: _i(j['tokReasoning']),
    tokCacheHit: _i(j['tokCacheHit']),
    actionUrl: _s(j['actionUrl']),
  );

  Map<String, dynamic> toJson() => {
    'role': role,
    'text': text,
    'feedback': feedback,
    'note': note,
    if (error) 'error': true,
    if (plot != null) 'plot': plot,
    'image': image,
    if (docId.isNotEmpty) 'docId': docId,
    if (docName.isNotEmpty) 'docName': docName,
    if (docPath.isNotEmpty) 'docPath': docPath,
    if (extraDocPaths.isNotEmpty) 'extraDocPaths': extraDocPaths,
    if (extraImages.isNotEmpty) 'extraImages': extraImages,
    if (extraDocIds.isNotEmpty) 'extraDocIds': extraDocIds,
    if (reasoning.isNotEmpty) 'reasoning': reasoning,
    if (reasoningMs > 0) 'reasoningMs': reasoningMs,
    if (html.isNotEmpty) 'html': html,
    if (htmlTitle.isNotEmpty) 'htmlTitle': htmlTitle,
    if (cards.isNotEmpty) 'cards': cards.map((c) => c.toJson()).toList(),
    if (askQuestion.isNotEmpty) 'askQuestion': askQuestion,
    if (askOptions.isNotEmpty) 'askOptions': askOptions,
    if (askItems.isNotEmpty)
      'askItems': askItems.map((q) => q.toJson()).toList(),
    if (askAnswer.isNotEmpty) 'askAnswer': askAnswer,
    if (reportTool != null)
      'reportTool': {
        'items': reportTool!.resolvedItems.map((e) => e.toJson()).toList(),
        if (reportTool!.isExam) 'exam': reportTool!.exam!.toJson(),
        if (reportTool!.note.isNotEmpty) 'note': reportTool!.note,
      },
    if (uploadRequest != null)
      'uploadRequest': {
        'reason': uploadRequest!.reason,
        'hint': uploadRequest!.hint,
        'accept': uploadRequest!.accept,
      },
    if (uploadAnswer.isNotEmpty) 'uploadAnswer': uploadAnswer,
    if (toolEvents.isNotEmpty)
      'toolEvents': [
        for (final e in toolEvents)
          {'name': e.name, 'arguments': e.arguments, 'result': e.result},
      ],
    if (tokPrompt > 0) 'tokPrompt': tokPrompt,
    if (tokCompletion > 0) 'tokCompletion': tokCompletion,
    if (tokReasoning > 0) 'tokReasoning': tokReasoning,
    if (tokCacheHit > 0) 'tokCacheHit': tokCacheHit,
    if (actionUrl.isNotEmpty) 'actionUrl': actionUrl,
  };
}

/// 答疑会话：一个会话包含多轮用户提问与 AI 回答
class AskSession {
  String id;
  String createdAt;
  String updatedAt;

  /// 侧边栏置顶（置顶会话排在普通会话之前）
  bool pinned;

  /// 用户重命名后的标题；为空时沿用第一条用户提问自动生成的标题
  String alias;
  List<ChatMsg> messages;

  AskSession({
    this.id = '',
    this.createdAt = '',
    this.updatedAt = '',
    this.pinned = false,
    this.alias = '',
    List<ChatMsg>? messages,
  }) : messages = messages ?? <ChatMsg>[];

  factory AskSession.fromJson(Map<String, dynamic> j) => AskSession(
    id: _s(j['id']),
    createdAt: _s(j['createdAt']),
    updatedAt: _s(j['updatedAt']),
    pinned: _b(j['pinned']),
    alias: _s(j['alias']),
    messages: j['messages'] is List
        ? (j['messages'] as List)
              .whereType<Map>()
              .map((e) => ChatMsg.fromJson(Map<String, dynamic>.from(e)))
              .toList()
        : <ChatMsg>[],
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    if (pinned) 'pinned': true,
    if (alias.isNotEmpty) 'alias': alias,
    'messages': messages.map((m) => m.toJson()).toList(),
  };

  /// 会话里是否已有真实的用户提问（空白欢迎页不算会话）
  static bool hasUser(List<ChatMsg> msgs) => msgs.any(
    (m) =>
        m.role == 'user' &&
        !m.pending &&
        !m.typing &&
        (m.text.trim().isNotEmpty || m.image.isNotEmpty),
  );

  /// 会话标题：优先使用用户重命名的标题，否则取第一条用户提问的摘要
  String get title {
    final a = alias.trim();
    if (a.isNotEmpty) return a;
    for (final m in messages) {
      if (m.role != 'user' || m.pending || m.typing) continue;
      final t = m.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isNotEmpty) {
        return t.length > 18 ? '${t.substring(0, 18)}…' : t;
      }
      if (m.image.isNotEmpty) return '图片提问';
    }
    return '新会话';
  }

  /// 会话摘要：最近一条有文字的 AI 回复（其次用户提问）
  String get preview {
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      if (m.pending || m.typing || m.error) continue;
      if (m.role != 'ai') continue;
      // 跳过固定的开场欢迎语，避免把欢迎语当会话摘要
      if (m.text.startsWith('我是拾学 AI')) continue;
      final t = m.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isNotEmpty) {
        return t.length > 30 ? '${t.substring(0, 30)}…' : t;
      }
      if (m.html.isNotEmpty ||
          m.cards.isNotEmpty ||
          m.plot != null ||
          m.askQuestion.trim().isNotEmpty) {
        return m.cards.isNotEmpty
            ? '网页卡片'
            : m.html.isNotEmpty
            ? 'HTML 交互演示'
            : m.plot != null
            ? '函数图像'
            : '向用户提问';
      }
    }
    return '';
  }

  bool matches(String q) =>
      title.toLowerCase().contains(q) ||
      preview.toLowerCase().contains(q) ||
      messages.any((m) => m.text.toLowerCase().contains(q));
}

class LlmLog {
  final String id;
  final String at;
  final String tag;
  final String method;
  final String url;
  final String headers;
  final String request;
  String response;
  String error;
  int status;
  int ms;
  bool ok;

  /// 响应 usage 中的 token 计数（prompt / completion / reasoning / 缓存命中），未返回时为 0
  int promptTokens;
  int completionTokens;
  int reasoningTokens;
  int cacheHitTokens;

  LlmLog({
    required this.id,
    required this.at,
    required this.tag,
    required this.method,
    required this.url,
    this.headers = '',
    this.request = '',
    this.response = '',
    this.error = '',
    this.status = 0,
    this.ms = 0,
    this.ok = false,
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.reasoningTokens = 0,
    this.cacheHitTokens = 0,
  });

  factory LlmLog.fromJson(Map<String, dynamic> j) => LlmLog(
    id: _s(j['id']),
    at: _s(j['at']),
    tag: _s(j['tag']),
    method: _s(j['method']),
    url: _s(j['url']),
    headers: _s(j['headers']),
    request: _s(j['request']),
    response: _s(j['response']),
    error: _s(j['error']),
    status: _i(j['status']),
    ms: _i(j['ms']),
    ok: _b(j['ok']),
    promptTokens: _i(j['promptTokens']),
    completionTokens: _i(j['completionTokens']),
    reasoningTokens: _i(j['reasoningTokens']),
    cacheHitTokens: _i(j['cacheHitTokens']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': at,
    'tag': tag,
    'method': method,
    'url': url,
    'headers': headers,
    'request': request,
    'response': response,
    'error': error,
    'status': status,
    'ms': ms,
    'ok': ok,
    if (promptTokens > 0) 'promptTokens': promptTokens,
    if (completionTokens > 0) 'completionTokens': completionTokens,
    if (reasoningTokens > 0) 'reasoningTokens': reasoningTokens,
    if (cacheHitTokens > 0) 'cacheHitTokens': cacheHitTokens,
  };

  String get timeLabel {
    final dt = DateTime.tryParse(at);
    if (dt == null) return at;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  String get fullText =>
      '[$timeLabel] $method $url\n状态: ${status == 0 ? (error.isEmpty ? '未知' : error) : status} · 耗时: ${ms}ms\n\n--- 请求头 ---\n$headers\n\n--- 请求体 ---\n$request\n\n--- 响应 ---\n${response.isEmpty ? error : response}';
}

class SessionSummary {
  String solved;
  String level;
  String next;
  SessionSummary({this.solved = '', this.level = '', this.next = ''});
  factory SessionSummary.fromJson(Map<String, dynamic> j) => SessionSummary(
    solved: _s(j['solved']),
    level: _s(j['level']),
    next: _s(j['next']),
  );
  Map<String, dynamic> toJson() => {
    'solved': solved,
    'level': level,
    'next': next,
  };
}

/* ---------------- 批改记录 ---------------- */
class HistoryEntry {
  String id;
  String kind; // 'single' | 'exam'
  String title;
  String time;
  String? originId;
  String? originKind;
  Map<String, dynamic> report;
  Map<String, dynamic> form;
  List<ChatMsg> chat;
  SessionSummary? summary;

  HistoryEntry({
    this.id = '',
    this.kind = 'single',
    this.title = '',
    this.time = '',
    this.originId,
    this.originKind,
    Map<String, dynamic>? report,
    Map<String, dynamic>? form,
    List<ChatMsg>? chat,
    this.summary,
  }) : report = report ?? {},
       form = form ?? {},
       chat = chat ?? [];

  factory HistoryEntry.fromJson(Map<String, dynamic> j) {
    final chatList = j['chat'] is List
        ? (j['chat'] as List)
              .whereType<Map>()
              .map((e) => ChatMsg.fromJson(Map<String, dynamic>.from(e)))
              .toList()
        : <ChatMsg>[];
    return HistoryEntry(
      id: _s(j['id']),
      kind: _s(j['kind'], 'single'),
      title: _s(j['title']),
      time: _s(j['time']),
      originId: j['originId'] == null ? null : _s(j['originId']),
      originKind: j['originKind'] == null ? null : _s(j['originKind']),
      report: j['report'] is Map
          ? Map<String, dynamic>.from(j['report'])
          : <String, dynamic>{},
      form: j['form'] is Map
          ? Map<String, dynamic>.from(j['form'])
          : <String, dynamic>{},
      chat: chatList,
      summary: j['summary'] is Map
          ? SessionSummary.fromJson(Map<String, dynamic>.from(j['summary']))
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'title': title,
    'time': time,
    if (originId != null) 'originId': originId,
    if (originKind != null) 'originKind': originKind,
    'report': report,
    'form': form,
    'chat': chat.map((e) => e.toJson()).toList(),
    if (summary != null) 'summary': summary!.toJson(),
  };
}

/* ---------------- 每日一题 / 表单 ---------------- */
class DailyQuestion {
  String id;
  String kp;
  String stem;
  String level;
  String time;
  bool weak;
  String reason;
  String subject;
  String answer;
  String analysis;
  DailyQuestion({
    this.id = '',
    this.kp = '综合',
    this.stem = '',
    this.level = '★★★☆☆',
    this.time = '6 分钟',
    this.weak = false,
    this.reason = '',
    this.subject = '数学',
    this.answer = '',
    this.analysis = '',
  });
  factory DailyQuestion.fromJson(Map<String, dynamic> j) => DailyQuestion(
    id: _s(j['id']),
    kp: _s(j['kp'], '综合'),
    stem: _s(j['stem']),
    level: _s(j['level'], '★★★☆☆'),
    time: _s(j['time'], '6 分钟'),
    weak: _b(j['weak']),
    reason: _s(j['reason']),
    subject: _s(j['subject'], '数学'),
    answer: _s(j['answer']),
    analysis: _s(j['analysis']),
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'kp': kp,
    'stem': stem,
    'level': level,
    'time': time,
    'weak': weak,
    'reason': reason,
    'subject': subject,
    'answer': answer,
    'analysis': analysis,
  };
}

class SingleForm {
  String question;
  String answer;
  String rubric;
  String qImg;
  String aImg;
  String? originId;
  String? originKind;

  SingleForm({
    this.question = '',
    this.answer = '',
    this.rubric = '',
    this.qImg = '',
    this.aImg = '',
    this.originId,
    this.originKind,
  });
  factory SingleForm.fromJson(Map<String, dynamic> j) => SingleForm(
    question: _s(j['question']),
    answer: _s(j['answer']),
    rubric: _s(j['rubric']),
    qImg: _s(j['qImg']),
    aImg: _s(j['aImg']),
    originId: j['originId'] == null ? null : _s(j['originId']),
    originKind: j['originKind'] == null ? null : _s(j['originKind']),
  );
  Map<String, dynamic> toJson() => {
    'question': question,
    'answer': answer,
    'rubric': rubric,
    'qImg': qImg,
    'aImg': aImg,
    if (originId != null) 'originId': originId,
    if (originKind != null) 'originKind': originKind,
  };
  SingleForm copy() => SingleForm.fromJson(toJson());
}

class ExamForm {
  String answers;
  String rubric;
  List<String> pageImages;

  ExamForm({this.answers = '', this.rubric = '', List<String>? pageImages})
    : pageImages = pageImages ?? <String>[];
  factory ExamForm.fromJson(Map<String, dynamic> j) => ExamForm(
    answers: _s(j['answers']),
    rubric: _s(j['rubric']),
    pageImages: j['pageImages'] is List
        ? _strList(j['pageImages'])
        : <String>[],
  );
  Map<String, dynamic> toJson() => {
    'answers': answers,
    'rubric': rubric,
    'pageImages': pageImages,
  };
}

/// 收藏的 HTML 交互演示：在运行页点星标后保存，可在「应用 → 演示收藏」再次运行。
class HtmlFavorite {
  final String id;
  String title;
  String html;
  final String createdAt;

  HtmlFavorite({
    required this.id,
    required this.title,
    required this.html,
    required this.createdAt,
  });

  factory HtmlFavorite.fromJson(Map<String, dynamic> j) => HtmlFavorite(
    id: '${j['id'] ?? ''}',
    title: '${j['title'] ?? ''}',
    html: '${j['html'] ?? ''}',
    createdAt: '${j['createdAt'] ?? ''}',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'html': html,
    'createdAt': createdAt,
  };
}

/// 用户在系统文件选择器里选中的文档（原始字节 + 文件名），用于上传到 Files API。
class PickedDoc {
  final String name;
  final Uint8List bytes;
  const PickedDoc(this.name, this.bytes);
}
