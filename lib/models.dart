/* ============================================================
 * 拾学 AI · 数据模型
 * ============================================================ */

/// 应用版本号（与 pubspec.yaml 保持一致，展示在「我的」页与备份文件中）
const String kAppVersion = '1.8.8';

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
  if (v is List) return v.map((e) => e == null ? '' : e.toString()).where((e) => e.isNotEmpty).toList();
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
  String mode;
  String llmBaseUrl;
  String llmKey;
  String llmModel;
  String llmVisionModel;
  bool llmWebSearch;
  String baseUrl;
  String workflowKey;
  String accent;
  String theme;
  bool devMode;
  bool devFps;

  /// 内置输入法开关（「我的」页开启后，全 App 输入框改用自带拼音键盘）
  bool imeEnabled;

  /// 内置输入法中文键位：qwerty（26 键）| t9（九键）
  String imeLayout;

  Settings({
    this.mode = 'llm',
    this.llmBaseUrl = 'https://api.deepseek.com/v1',
    this.llmKey = '',
    this.llmModel = 'deepseek-chat',
    this.llmVisionModel = '',
    this.llmWebSearch = false,
    this.baseUrl = 'https://api.dify.ai/v1',
    this.workflowKey = '',
    this.accent = 'green',
    this.theme = 'dark',
    this.devMode = false,
    this.devFps = false,
    this.imeEnabled = false,
    this.imeLayout = 'qwerty',
  });

  factory Settings.defaults() => Settings();

  factory Settings.fromJson(Map<String, dynamic> j) {
    final d = Settings();
    final rawMode = _s(j['mode'], d.mode);
    // 旧版本可能存过演示模式，统一迁移到大模型 API 模式
    final mode = rawMode == 'dify' ? 'dify' : 'llm';
    return Settings(
      mode: mode,
      llmBaseUrl: _s(j['llmBaseUrl'], d.llmBaseUrl),
      llmKey: _s(j['llmKey'], ''),
      llmModel: _s(j['llmModel'], d.llmModel),
      llmVisionModel: _s(j['llmVisionModel'], ''),
      llmWebSearch: _b(j['llmWebSearch']),
      baseUrl: _s(j['baseUrl'], d.baseUrl),
      workflowKey: _s(j['workflowKey'], ''),
      accent: _s(j['accent'], d.accent),
      theme: _s(j['theme'], d.theme),
      devMode: _b(j['devMode']),
      devFps: _b(j['devFps']),
      imeEnabled: _b(j['imeEnabled']),
      imeLayout: _s(j['imeLayout'], 'qwerty') == 't9' ? 't9' : 'qwerty',
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'llmBaseUrl': llmBaseUrl,
        'llmKey': llmKey,
        'llmModel': llmModel,
        'llmVisionModel': llmVisionModel,
        'llmWebSearch': llmWebSearch,
        'baseUrl': baseUrl,
        'workflowKey': workflowKey,
        'accent': accent,
        'theme': theme,
        'devMode': devMode,
        'devFps': devFps,
        'imeEnabled': imeEnabled,
        'imeLayout': imeLayout,
      };

  String get modeLabel {
    if (mode == 'dify') return 'Dify 接入';
    return '大模型 API';
  }

  bool get llmReady =>
      mode == 'llm' &&
      llmBaseUrl.trim().isNotEmpty &&
      llmKey.trim().isNotEmpty &&
      llmModel.trim().isNotEmpty;

  bool get difyReady =>
      mode == 'dify' &&
      baseUrl.trim().isNotEmpty &&
      workflowKey.trim().isNotEmpty;

  /// 当前模式是否已经配置完整（可以真正调用 AI）
  bool get ready => mode == 'dify' ? difyReady : llmReady;

  /// 界面副标题 / 状态栏展示用：未配置完整时明确显示「未配置 API」
  String get statusLabel => ready ? modeLabel : '未配置 API';

  String get llmUrl => llmBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  String get difyUrl => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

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
  String grade;
  String goal;

  Profile({this.name = '高三学习者', this.grade = '2027 届 · 高考', this.goal = ''});

  factory Profile.fromJson(Map<String, dynamic> j) {
    final d = Profile();
    return Profile(
      name: _s(j['name'], d.name),
      grade: _s(j['grade'], d.grade),
      goal: _s(j['goal'], ''),
    );
  }

  Map<String, dynamic> toJson() => {'name': name, 'grade': grade, 'goal': goal};

  String get avatarChar {
    final n = name.trim();
    if (n.isEmpty) return '拾';
    return n.runes.first.toString().isEmpty ? '拾' : String.fromCharCode(n.runes.first);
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

  Memory({this.days = 0, this.checked = 0, List<WeakPoint>? points, this.lastDate = ''})
      : points = points ?? [];

  /// 供旧代码与 UI 使用的薄弱知识点名列表（按 mastery 从低到高）
  List<String> get weak => points
      .where((p) => p.isWeak)
      .map((p) => p.kp)
      .toList();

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
  ReportError({this.title = '', this.detail = ''});
  factory ReportError.fromJson(Map<String, dynamic> j) =>
      ReportError(title: _s(j['title'], '问题'), detail: _s(j['detail']));
  Map<String, dynamic> toJson() => {'title': title, 'detail': detail};
}

class SimilarQuestion {
  String stem;
  String kp;
  String level;
  SimilarQuestion({this.stem = '', this.kp = '', this.level = ''});
  factory SimilarQuestion.fromJson(Map<String, dynamic> j) => SimilarQuestion(
      stem: _s(j['stem']), kp: _s(j['kp']), level: _s(j['level']));
  Map<String, dynamic> toJson() => {'stem': stem, 'kp': kp, 'level': level};
}

class SingleReport {
  String topic;
  double score;
  double fullScore;
  bool isEstimate;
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

  SingleReport({
    this.topic = 'generic',
    this.score = 0,
    this.fullScore = 12,
    this.isEstimate = false,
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
  })  : knowledge = knowledge ?? [],
        weakPoints = weakPoints ?? [],
        errors = errors ?? [],
        similar = similar ?? [],
        tips = tips ?? [];

  factory SingleReport.fromJson(Map<String, dynamic> j) => SingleReport(
        topic: _s(j['topic'], 'generic'),
        score: _d(j['score']),
        fullScore: _d(j['fullScore'], 12),
        isEstimate: _b(j['isEstimate']),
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
      );

  Map<String, dynamic> toJson() => {
        'topic': topic,
        'score': score,
        'fullScore': fullScore,
        'isEstimate': isEstimate,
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
      };

  double get ratio => fullScore <= 0 ? 0 : (score / fullScore).clamp(0.0, 1.0).toDouble();
}

class ExamRow {
  String no;
  String type;
  double full;
  double got;
  String reason;
  ExamRow({this.no = '', this.type = '题目', this.full = 0, this.got = 0, this.reason = '—'});
  factory ExamRow.fromJson(Map<String, dynamic> j) => ExamRow(
        no: _s(j['no']),
        type: _s(j['type'], '题目'),
        full: _d(j['full']),
        got: _d(j['got']),
        reason: _s(j['reason'], '—'),
      );
  Map<String, dynamic> toJson() => {'no': no, 'type': type, 'full': full, 'got': got, 'reason': reason};
}

class ExamCause {
  String name;
  double lose;
  String tone;
  String desc;
  ExamCause({this.name = '', this.lose = 0, this.tone = 'danger', this.desc = ''});
  factory ExamCause.fromJson(Map<String, dynamic> j) => ExamCause(
        name: _s(j['name'], '失分原因'),
        lose: _d(j['lose']),
        tone: _s(j['tone'], 'danger'),
        desc: _s(j['desc']),
      );
  Map<String, dynamic> toJson() => {'name': name, 'lose': lose, 'tone': tone, 'desc': desc};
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
  })  : rows = rows ?? [],
        causes = causes ?? [],
        advices = advices ?? [];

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
      };
}

/* ---------------- 对话消息 ---------------- */
class ChatMsg {
  String role; // 'ai' | 'user'
  String text;
  String feedback; // '' | 'up' | 'down'
  bool typing;
  bool pending;
  bool thinking;
  String note;
  String? plot;
  String image;
  String logId; // 开发者模式下关联的 LLM 请求日志（仅本次启动有效）

  ChatMsg({
    this.role = 'ai',
    this.text = '',
    this.feedback = '',
    this.typing = false,
    this.pending = false,
    this.thinking = false,
    this.note = '',
    this.plot,
    this.image = '',
    this.logId = '',
  });

  factory ChatMsg.fromJson(Map<String, dynamic> j) => ChatMsg(
        role: _s(j['role'], 'ai'),
        text: _s(j['text']),
        feedback: _s(j['feedback']),
        typing: false,
        pending: false,
        thinking: false,
        note: _s(j['note']),
        plot: j['plot'] == null ? null : _s(j['plot']),
        image: _s(j['image']),
      );

  Map<String, dynamic> toJson() => {
        'role': role,
        'text': text,
        'feedback': feedback,
        'note': note,
        if (plot != null) 'plot': plot,
        'image': image,
      };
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
  Map<String, dynamic> toJson() => {'solved': solved, 'level': level, 'next': next};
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
  })  : report = report ?? {},
        form = form ?? {},
        chat = chat ?? [];

  factory HistoryEntry.fromJson(Map<String, dynamic> j) {
    final chatList = j['chat'] is List
        ? (j['chat'] as List).whereType<Map>().map((e) => ChatMsg.fromJson(Map<String, dynamic>.from(e))).toList()
        : <ChatMsg>[];
    return HistoryEntry(
      id: _s(j['id']),
      kind: _s(j['kind'], 'single'),
      title: _s(j['title']),
      time: _s(j['time']),
      originId: j['originId'] == null ? null : _s(j['originId']),
      originKind: j['originKind'] == null ? null : _s(j['originKind']),
      report: j['report'] is Map ? Map<String, dynamic>.from(j['report']) : <String, dynamic>{},
      form: j['form'] is Map ? Map<String, dynamic>.from(j['form']) : <String, dynamic>{},
      chat: chatList,
      summary: j['summary'] is Map ? SessionSummary.fromJson(Map<String, dynamic>.from(j['summary'])) : null,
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
