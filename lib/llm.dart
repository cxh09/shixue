import 'dart:async';
import 'safe_log.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'ask_tool.dart';
import 'engine.dart';
import 'html_probe.dart';
import 'html_tool.dart';
import 'models.dart';
import 'plot.dart';

class LlmException implements Exception {
  final String message;

  /// 是否属于可自动重试的临时错误（超时、网络错误、5xx、429 等）
  final bool retryable;

  /// 用户主动取消
  final bool cancelled;

  LlmException(this.message, {this.retryable = false, this.cancelled = false});

  @override
  String toString() => message;
}

/// 通过 Files API 上传并解析完成的文档
class UploadedDoc {
  final String id;
  final String name;
  final String purpose;
  final int bytes;
  const UploadedDoc({
    required this.id,
    required this.name,
    required this.purpose,
    this.bytes = 0,
  });
}

/// 网络请求取消令牌：取消时关闭底层 http.Client，立刻中断在途请求
class LlmCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void onCancel(void Function() fn) {
    if (_cancelled) {
      try {
        fn();
      } catch (e) { logIgnored(e); }
      return;
    }
    _listeners.add(fn);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final list = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final fn in list) {
      try {
        fn();
      } catch (e) { logIgnored(e); }
    }
  }
}

String errText(Object? e, {int max = 70}) {
  var m = e is LlmException ? e.message : (e?.toString() ?? '未知错误');
  if (m.startsWith('Exception: ')) m = m.substring(11);
  if (m.startsWith('FormatException: ')) m = m.substring(17);
  if (m.length > max) m = '${m.substring(0, max)}…';
  return m;
}

/// 仅统计应用在前台时长的空闲计时器：后台停留的时间不计入，
/// 避免切回前台时把仍在进行的请求误判为超时（进而触发自动重试）。
class _FgClock {
  final int timeoutMs;
  final void Function() onTimeout;
  Timer? _ticker;
  var _elapsedMs = 0;
  var _last = DateTime.now();
  var _wasFg = true;
  var _done = false;

  _FgClock(this.timeoutMs, this.onTimeout);

  void start() {
    _last = DateTime.now();
    _wasFg = Llm.appForeground;
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  /// 收到新数据，重置空闲计时
  void bump() {
    _elapsedMs = 0;
    _last = DateTime.now();
  }

  void cancel() {
    if (_done) return;
    _done = true;
    _ticker?.cancel();
    _ticker = null;
  }

  void _tick() {
    if (_done) return;
    final now = DateTime.now();
    if (!Llm.appForeground) {
      _wasFg = false;
      _last = now;
      return;
    }
    if (!_wasFg) {
      // 刚从后台回到前台：后台失活的时间不计入（isolate 被冻结也不会瞬间超时）
      _wasFg = true;
      _last = now;
      return;
    }
    _elapsedMs += now.difference(_last).inMilliseconds;
    _last = now;
    if (_elapsedMs >= timeoutMs) {
      cancel();
      onTimeout();
    }
  }
}

/* OpenAI 兼容大模型客户端 */
class Llm {
  /// 由 AppState 注入的「记忆上下文」提供者：包含用户个人描述（AI 只读）与
  /// AI 可通过工具补充的薄弱点信息。每次 AI 请求都会自动附加到 system 消息中。
  static String Function()? memoryContextProvider;

  /// 把当前记忆上下文附加到请求消息里，供所有 AI 请求复用。
  /// 上一条 AI 回复快照（Show / Modify 引用）：由 AppState 注入，仅在当前消息有上一条 AI 回复时非空。
  static String Function()? prevReplyContextProvider;

  static List<Map<String, dynamic>> _withMemoryContext(
    List<Map<String, dynamic>> messages,
  ) {
    var ctx = memoryContextProvider?.call().trim() ?? '';
    final prev = prevReplyContextProvider?.call().trim() ?? '';
    if (prev.isNotEmpty) {
      final block = '【上一轮 AI 回复快照（可直接用 Show 再次展示 / 用 Modify 就地修改）】\n$prev';
      ctx = ctx.isEmpty ? block : '$ctx\n\n$block';
    }
    if (ctx.isEmpty) return messages;
    final out = messages.map((m) => Map<String, dynamic>.from(m)).toList();
    final idx = out.indexWhere((m) => m['role'] == 'system');
    if (idx >= 0) {
      final prev = '${out[idx]['content'] ?? ''}';
      out[idx]['content'] = prev.isEmpty ? ctx : '$prev\n\n$ctx';
    } else {
      out.insert(0, {'role': 'system', 'content': ctx});
    }
    return out;
  }

  /// 工具别名归一化：手写工具名 web_Application / Card / Ask_user 与线上函数名兼容
  static String canonToolName(String name) => switch (name) {
    'web_Application' => 'render_html',
    'Card' => 'render_card',
    'Ask_user' => 'ask_user',
    'show' => 'Show',
    'show_card' => 'Show',
    'show_html' => 'Show',
    'modify' => 'Modify',
    'ask_for_upload' => 'AskForUpload',
    'Ask_for_upload' => 'AskForUpload',
    'ask_upload' => 'AskForUpload',
    'request_upload' => 'AskForUpload',
    'show_report' => 'ShowReport',
    'Show_report' => 'ShowReport',
    'report' => 'ShowReport',
    'developer_mode' => 'DeveloperMode',
    'Developer_Mode' => 'DeveloperMode',
    'developerMode' => 'DeveloperMode',
    'dev_mode' => 'DeveloperMode',
    'toggle_dev_mode' => 'DeveloperMode',
    _ => name,
  };

  /// 工具名 → 界面进度提示的 activity key（与 AppState._activityHint 对应）。
  /// 所有 onActivity 回调都应经过这里，避免把原始函数名（如 ShowReport）直接当 key。
  static String activityForTool(String rawName) {
    final name = canonToolName(rawName);
    return switch (name) {
      'render_html' => 'render_html',
      'render_plot' => 'render_plot',
      'ask_user' => 'ask_user',
      'Memory' => 'memory',
      'render_card' => 'render_card',
      'Show' => 'show',
      'Modify' => 'modify',
      'ShowReport' => 'report',
      'AskForUpload' => 'upload',
      'DeveloperMode' => 'dev_mode',
      _ => 'tool',
    };
  }

  /// 用于「上一条 AI 消息」的工具（Show / Modify）
  static bool isLlmViewTool(String name) =>
      name == 'Show' || name == 'Modify' || name == 'ShowReport' || name == 'AskForUpload';

  /// 应用是否处于前台。切到后台期间不按墙钟判定超时，
  /// 且被后台打断的请求不会自动重试，避免切回前台时又发起一次新请求。
  static bool appForeground = true;

  /// 每次切到后台自增，用于判断一次请求期间是否经历过后台切换
  static int backgroundEpoch = 0;

  static void setAppForeground(bool fg) {
    if (fg == appForeground) return;
    appForeground = fg;
    if (!fg) backgroundEpoch++;
  }

  /// 进行中的底层 AI 请求数；由 _send / _streamChat / uploadDocument 统一增减
  static int _inFlight = 0;
  static Timer? _keepAliveStopTimer;

  /// 有/无进行中的 AI 请求时回调，由 AppState 绑定到 Android 前台保活服务
  static void Function(bool active)? onGeneratingChanged;

  static void _beginRequest() {
    _keepAliveStopTimer?.cancel();
    _keepAliveStopTimer = null;
    if (_inFlight++ == 0) {
      try {
        onGeneratingChanged?.call(true);
      } catch (e) { logIgnored(e); }
    }
  }

  static void _endRequest() {
    if (_inFlight <= 0) return;
    if (--_inFlight > 0) return;
    // 多轮工具调用之间存在很短的间隙，稍延迟再停服务，避免通知反复启停
    _keepAliveStopTimer?.cancel();
    _keepAliveStopTimer = Timer(const Duration(milliseconds: 1200), () {
      _keepAliveStopTimer = null;
      if (_inFlight == 0) {
        try {
          onGeneratingChanged?.call(false);
        } catch (e) { logIgnored(e); }
      }
    });
  }

  /// 前台超时：只累加应用在前台的时间
  static Future<T> _fgTimeout<T>(Future<T> future, int seconds) {
    final c = Completer<T>();
    final clock = _FgClock(seconds * 1000, () {
      if (!c.isCompleted) c.completeError(TimeoutException('请求超时'));
    })..start();
    future.then(
      (v) {
        if (c.isCompleted) return;
        clock.cancel();
        c.complete(v);
      },
      onError: (Object e, StackTrace st) {
        if (c.isCompleted) return;
        clock.cancel();
        c.completeError(e, st);
      },
    );
    return c.future;
  }

  /// 给流加上「仅前台计时」的空闲超时：每收到一个事件重置计时
  static Stream<T> _fgIdleTimeout<T>(Stream<T> src, int seconds) {
    late StreamController<T> ctrl;
    StreamSubscription<T>? sub;
    _FgClock? clock;
    ctrl = StreamController<T>(
      onListen: () {
        clock = _FgClock(seconds * 1000, () {
          sub?.cancel();
          if (ctrl.isClosed) return;
          ctrl.addError(TimeoutException('请求超时'));
          ctrl.close();
        })..start();
        sub = src.listen(
          (e) {
            clock?.bump();
            ctrl.add(e);
          },
          onError: (Object e, StackTrace st) {
            if (ctrl.isClosed) return;
            ctrl.addError(e, st);
          },
          onDone: () {
            clock?.cancel();
            if (!ctrl.isClosed) ctrl.close();
          },
          cancelOnError: false,
        );
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () {
        clock?.cancel();
        return sub?.cancel();
      },
    );
    return ctrl.stream;
  }

  static const Map<int, String> _statusMap = {
    400: '请求被拒绝（检查模型名与参数）',
    401: 'API Key 无效或已过期',
    402: '账户余额不足',
    403: '没有权限访问该模型',
    404: '接口地址或模型不存在',
    408: '请求超时',
    413: '内容过长（图片过多）',
    429: '请求过于频繁或额度不足',
    500: '服务端错误',
    502: '网关错误',
    503: '服务暂不可用',
    504: '网关超时',
  };

  static String _detailOf(dynamic err) {
    dynamic detail;
    if (err is Map) {
      detail = err['message'] ?? err['msg'] ?? err.toString();
    } else {
      detail = err;
    }
    var s = (detail ?? '').toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.length > 120) s = s.substring(0, 120);
    return s;
  }

  static LlmException _statusError(int status, String body) {
    var detail = '';
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final err = j['error'];
        if (err != null) {
          detail = _detailOf(err);
        } else {
          detail = (j['message'] ?? j['msg'] ?? '').toString();
        }
      }
    } catch (_) {
      detail = body.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (detail.length > 120) detail = detail.substring(0, 120);
    }
    final retryable = status >= 500 || status == 408 || status == 429;
    return LlmException(
      (_statusMap[status] ?? 'HTTP $status') +
          (detail.isNotEmpty ? '：$detail' : ''),
      retryable: retryable,
    );
  }

  /// 识别推理 / 思考模型（DeepSeek-R1、QwQ、o1 等）
  static bool isReasoningModel(String model) {
    final m = model.trim().toLowerCase();
    if (m.isEmpty) return false;
    return RegExp(
      r'deepseek-reasoner|deepseek-r1|(^|[-_/])r1($|[-_.])|qwq|(^|[-_/])o[134]($|[-_.])|reasoning|thinking',
    ).hasMatch(m);
  }

  /// 是否支持 DeepSeek 风格的思考模式开关（请求体传 thinking: {type: enabled}）。
  /// 其它模型（如 o1、QwQ）本身自带推理，无需也不会识别该字段，仍可解析 reasoning_content。
  static bool supportsThinking(Settings s, String model) {
    final m = model.trim().toLowerCase();
    final host = s.llmBaseUrl.trim().toLowerCase();
    if (host.contains('deepseek.com')) return true;
    return m.contains('deepseek');
  }

  /// 提取思考内容（reasoning_content / reasoning），兼容字符串与分段数组
  static String _extractReasoning(dynamic json) {
    try {
      if (json is! Map) return '';
      final choices = json['choices'];
      if (choices is! List || choices.isEmpty) return '';
      final c = choices.first;
      if (c is! Map) return '';
      dynamic r;
      final d = c['delta'] ?? c['message'];
      if (d is Map) r = d['reasoning_content'] ?? d['reasoning'];
      if (r == null) return '';
      if (r is String) return r;
      if (r is List) {
        return r
            .map(
              (p) => p is Map && p['text'] != null
                  ? p['text'].toString()
                  : (p is String ? p : ''),
            )
            .join();
      }
    } catch (e) { logIgnored(e); }
    return '';
  }

  static dynamic _extractContent(dynamic json) {
    try {
      if (json is! Map) return null;
      final choices = json['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final c = choices.first;
      if (c is! Map) return null;
      dynamic content;
      final d = c['delta'] ?? c['message'];
      if (d is Map) content = d['content'];
      if (content == null) content = c['text'];
      if (content is String) return content;
      if (content is List) {
        return content
            .map(
              (p) => p is Map && p['text'] != null ? p['text'].toString() : '',
            )
            .join();
      }
    } catch (e) { logIgnored(e); }
    return null;
  }

  /// 内置工具：让模型通过 function call 绘制函数图像。
  static const Map<String, dynamic> renderPlotTool = {
    'type': 'function',
    'function': {
      'name': 'render_plot',
      'description':
          '在应用内绘制函数图像（坐标系、网格、最多 3 条曲线与关键点标注），可全屏查看、拖动与缩放。当讲解函数、方程、不等式、导数与单调性/极值、抛物线、根的分布、最值等问题，配图能帮助学生直观理解时调用。调用后不要在正文输出 [PLOT] 标记或重复 JSON。',
      'parameters': {
        'type': 'object',
        'properties': {
          'title': {
            'type': 'string',
            'description': '纯文本标题/函数式，如 y = x² - 2x - 3（可选）',
          },
          'latex': {
            'type': 'string',
            'description': '标准 LaTeX 函数式，不要加 \$，如 y=x^{2}-2x-3（建议提供）',
          },
          'curves': {
            'type': 'array',
            'description': '函数曲线，最多 3 条',
            'items': {
              'type': 'object',
              'properties': {
                'expr': {
                  'type': 'string',
                  'description':
                      '仅含变量 x 的表达式，只使用 + - * / ^ 与 sqrt() sin() cos() tan() abs() ln() log() exp()；乘法必须写乘号，如 2*x；幂写作 x^2；不得出现 y=、中文、LaTeX 命令或省略号',
                },
                'label': {'type': 'string', 'description': '图例名，如 y、f、g（默认 y）'},
              },
              'required': ['expr'],
            },
          },
          'xmin': {
            'type': 'number',
            'description': 'x 轴可视范围最小值（必填，且 xmin < xmax）',
          },
          'xmax': {'type': 'number', 'description': 'x 轴可视范围最大值（必填）'},
          'ymin': {
            'type': 'number',
            'description': 'y 轴可视范围最小值（可选，省略时按曲线自动计算）',
          },
          'ymax': {'type': 'number', 'description': 'y 轴可视范围最大值（可选）'},
          'xlabel': {'type': 'string', 'description': 'x 轴名称，默认 x'},
          'ylabel': {'type': 'string', 'description': 'y 轴名称，默认 y'},
          'marks': {
            'type': 'array',
            'description': '关键点（零点、顶点、交点、极值点，最多 8 个；坐标必须由 expr 精确算出且位于视口内）',
            'items': {
              'type': 'object',
              'properties': {
                'x': {'type': 'number', 'description': '横坐标'},
                'y': {'type': 'number', 'description': '纵坐标'},
                'label': {
                  'type': 'string',
                  'description': '简短标签，如 "-1"、"顶点"、"O"；无标签写 ""',
                },
              },
              'required': ['x', 'y'],
            },
          },
        },
        'required': ['curves', 'xmin', 'xmax'],
      },
    },
  };

  /// 内置工具（Ask_user）：向用户提问，支持单选/多选与一次多个问题。
  static const Map<String, dynamic> askUserTool = {
    'type': 'function',
    'function': {
      'name': 'ask_user',
      'description':
          '向用户提问并给出可点选项（Ask_user）：支持单选与多选、支持一次多个问题。当题目信息缺失或无法辨认、需要学生先作答或确认讲解方向时调用；调用后停止生成，不要替用户作答，禁止把选项写进正文。提供 questions 数组可一次问 1~4 个问题；也可以只传 question/options 问一个问题。',
      'parameters': {
        'type': 'object',
        'properties': {
          'questions': {
            'type': 'array',
            'description':
                '问题列表（1~4 题，推荐用于多问场景）：每项包含 question、type（single 单选 / multi 多选）、options（2~5 个短选项，开放题可空）',
            'items': {
              'type': 'object',
              'properties': {
                'question': {'type': 'string', 'description': '问题文本，具体明确'},
                'type': {
                  'type': 'string',
                  'enum': ['single', 'multi'],
                  'description': 'single=单选（radio），multi=多选（checkbox）',
                },
                'options': {
                  'type': 'array',
                  'items': {'type': 'string'},
                  'description': '2~5 个简短选项；自由作答题可为空数组',
                },
              },
              'required': ['question'],
            },
          },
          'question': {
            'type': 'string',
            'description': '只问一个问题时的题目文本（questions 与 question 至少提供其一）',
          },
          'type': {
            'type': 'string',
            'enum': ['single', 'multi'],
            'description': '单问题时指定 single 单选或 multi 多选，默认 single',
          },
          'options': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '单问题的候选选项（2~5 个）',
          },
        },
      },
    },
  };

  /// 内置工具：让模型通过 function call 输出可运行的 HTML 交互演示。
  static const Map<String, dynamic> renderHtmlTool = {
    'type': 'function',
    'function': {
      'name': 'render_html',
      'description':
          '在应用内创建可直接运行的单文件 HTML 网页演示（web_Application），客户端自动提供全屏查看与收藏（星标）能力，页面内无需自己写全屏或收藏按钮。当可交互动画、模拟或小实验能帮助学生理解抽象过程时调用；调用后不要在正文重复粘贴 HTML 代码。',
      'parameters': {
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': '演示标题，12 字以内'},
          'html': {
            'type': 'string',
            'description':
                '完整、可直接运行的单文件 HTML 源码（含 <!DOCTYPE html>），CSS 写在 <style> 内、JS 写在 <script> 内，不引用任何外链 CDN/图片/字体，适配手机竖屏，同时响应式兼容平板横屏宽屏查看，不使用 alert/confirm/prompt 与 localStorage',
          },
        },
        'required': ['title', 'html'],
      },
    },
  };

  /// 内置工具（Card）：在正文插入卡片式内容（预览图 / 富文本 HTML / 外部内容链接）。
  static const Map<String, dynamic> renderCardTool = {
    'type': 'function',
    'function': {
      'name': 'render_card',
      'description':
          '在回答正文的当前位置插入一张内嵌小卡片（Card）：支持富文本内容（html）、预览图像（image）与外部内容（url）三种形式，可单独或组合使用，至少提供一种；宽度自动铺满正文列，高度自适应。标题由 App 显示在卡片上方外框栏（title 参数），HTML 里只写正文内容、不要写标题。卡片仅用于展示，不要用来提问（提问请用 ask_user）。',
      'parameters': {
        'type': 'object',
        'properties': {
          'title': {
            'type': 'string',
            'description': '卡片标题，10 字以内，仅显示在外框上方标题栏，不要写进 HTML 正文',
          },
          'html': {
            'type': 'string',
            'description':
                '富文本 HTML 内容：自包含单文件 HTML（CSS/JS 内联，不引用外链 CDN/图片/字体），只放正文、不写标题；背景用冷白色 #F7F9FC、正文深色 #1F2937，字号不小于 12px，自然紧凑排版，不要写死 height:100vh。纯预览图/纯外链卡片可不传',
          },
          'image': {
            'type': 'string',
            'description':
                '预览图像：图片 URL（http/https）或 data:image/... 格式的 base64 数据地址；提供时展示在卡片内容顶部，点击可放大查看',
          },
          'url': {
            'type': 'string',
            'description':
                '外部内容链接：http/https 网页地址（如参考资料、百科或文档链接）；提供时生成可点击跳转的外部链接卡片',
          },
        },
      },
    },
  };

  /// 内置工具（Memory）：读取 / 编辑长期记忆（薄弱点、学习偏好、背景备注）。
  static const Map<String, dynamic> memoryTool = {
    'type': 'function',
    'function': {
      'name': 'Memory',
      'description':
          '读取或编辑用户的薄弱点信息（Memory）：可读取、新增、更新、删除 AI 维护的薄弱点/学习偏好/历史备注等记忆条目。注意：用户自己设定的「个人描述」为只读，系统提示中已提供，禁止通过本工具修改。action=read 读取（可按 kind 过滤），action=add 新增，action=update 按 id（或 oldContent）更新，action=remove 删除。',
      'parameters': {
        'type': 'object',
        'properties': {
          'action': {
            'type': 'string',
            'enum': ['read', 'add', 'update', 'remove'],
            'description': 'read=读取记忆，add=新增记忆，update=更新记忆，remove=删除记忆',
          },
          'kind': {
            'type': 'string',
            'enum': ['weakness', 'preference', 'other'],
            'description':
                '记忆类别：weakness=薄弱知识点/易错点，preference=学习偏好（讲解风格/解题习惯等），other=其它备注；read 时可省略表示读取全部',
          },
          'id': {
            'type': 'string',
            'description': '记忆条目 id（update/remove 优先按 id 精确操作，可通过 read 获取）',
          },
          'content': {
            'type': 'string',
            'description': '记忆内容正文（add/update 使用；update 未传则保留原内容）',
          },
          'oldContent': {
            'type': 'string',
            'description': '可选：不知道 id 时按原内容定位要更新或删除的条目',
          },
        },
        'required': ['action'],
      },
    },
  };

  /// 内置工具（Show）：把上一条 AI 回复（文字 / 卡片 / 函数图像 / 交互演示 / 批改报告）原样再展示一次，
  /// 不重新生成、不消耗输出长度。参数为空或 {} 时完整展示上一条回复；带参数时按参数展示/组合。
  static const Map<String, dynamic> showTool = {
    'type': 'function',
    'function': {
      'name': 'Show',
      'description':
          '把上一条 AI 回复里的内容再显示一次，避免重新书写：上一条回复里有函数图像、交互演示、网页卡片、数学示意图、批改报告或较长的讲解时调用。params 留空 {} 表示把上一条回复的所有内容（正文 + 卡片 + 图像 + 演示/报告）原样再展示一遍；也可只展示其中某几项，或把其中几段按新顺序组合展示。调用后不要在正文里重写被展示的内容。',
      'parameters': {
        'type': 'object',
        'properties': {
          'params': {
            'type': 'object',
            'description': '可选：选择要再次展示的内容。字段均可省略',
            'properties': {
              'text': {'type': 'boolean', 'description': '是否展示上一条的正文（讲解文字），默认 true'},
              'texts': {
                'type': 'array',
                'items': {'type': 'integer'},
                'description': '只展示正文中的第几段（从 1 开始，对应【正文】里 [段 n] 标记）',
              },
              'plot': {'type': 'boolean', 'description': '是否再次展示上一条的函数图像，默认 true'},
              'html': {'type': 'boolean', 'description': '是否再次展示上一条的交互演示，默认 true'},
              'cards': {
                'type': 'array',
                'items': {'type': 'integer'},
                'description': '只展示第几张网页卡片（从 1 开始），省略表示全部',
              },
              'report': {'type': 'boolean', 'description': '是否再次展示上一条的批改报告卡，默认 true'},
              'order': {
                'type': 'array',
                'items': {'type': 'string'},
                'description': '展示顺序，元素取 text / plot / html / card:序号 / report；省略则按原顺序',
              },
              'title': {'type': 'string', 'description': '可选：再次展示时的标题'},
            },
          },
        },
      },
    },
  };

  /// 内置工具（Modify）：就地修改上一条 AI 回复的某些部分，其余内容保持不变
  static const Map<String, dynamic> modifyTool = {
    'type': 'function',
    'function': {
      'name': 'Modify',
      'description':
          '修改上一条 AI 回复中的部分内容（原地更新，未提及的内容保持不变，不需要重写整条）。fields 里给出要改的字段，未给出的字段保留上一条的原值；replace=\'append\' 时把 text 追加到原正文之后。修改数学示意图/网页卡片/交互演示时，提交完整的替换 HTML（card_index 指明第几张卡片）；修改函数图像时提交新的 plot 规格（会整体替换）。',
      'parameters': {
        'type': 'object',
        'properties': {
          'fields': {
            'type': 'object',
            'description': '要修改的字段',
            'properties': {
              'text': {'type': 'string', 'description': '新的正文（Markdown 或 LaTeX）；仅给出部分文字时配合 replace'},
              'replace': {
                'type': 'string',
                'enum': ['whole', 'append'],
                'description': 'whole=用 text 整体替换正文（默认）；append=在原文末尾追加 text',
              },
              'title': {'type': 'string', 'description': '新的卡片/演示标题'},
              'html': {
                'type': 'string',
                'description': '替换用的完整 HTML（修正后的卡片或交互演示）',
              },
              'card_index': {
                'type': 'integer',
                'description': '修改网页卡片时指定第几张（从 1 开始）；省略时 html 作为一张新卡片替换原卡片；交互演示也写 1',
              },
              'plot': {
                'type': 'object',
                'description': '替换的函数图像规格（同 render_plot 的 curves / xmin / xmax / marks 等）',
              },
              'texts': {
                'type': 'array',
                'items': {'type': 'string'},
                'description': '按段落整体替换正文时的段落列表（可选，替代 text）',
              },
            },
          },
        },
        'required': ['fields'],
      },
    },
  };

  /// 内置工具（AskForUpload）：请求用户额外上传文字 / 图片 / 文档
  static const Map<String, dynamic> askForUploadTool = {
    'type': 'function',
    'function': {
      'name': 'AskForUpload',
      'description':
          '请求用户额外上传资料：文字输入、题目/作答图片、或文档（PDF/Word/PPT/Excel 等），可多选。题目缺条件、学生作答缺失、需要原卷/笔记照片或参考文档时调用；调用后立即结束本轮，由用户在卡片里上传并提交，不要自己编造缺少的内容，也不要在正文中重复请求。',
      'parameters': {
        'type': 'object',
        'properties': {
          'accept': {
            'type': 'array',
            'items': {'type': 'string', 'enum': ['text', 'image', 'doc']},
            'description': '本次需要的类型：text=文字输入，image=图片，doc=文档；至少一项',
          },
          'reason': {'type': 'string', 'description': '需要用户上传什么、为什么（一句话，60 字内）'},
          'hint': {'type': 'string', 'description': '给用户的填写提示/示例（可选，如「请补充题目条件」）'},
        },
        'required': ['accept', 'reason'],
      },
    },
  };

  /// 内置工具（ShowReport）：生成批改报告卡（分数、错误标注/错因、Tips、题号与题目信息）
  static const Map<String, dynamic> showReportTool = {
    'type': 'function',
    'function': {
      'name': 'ShowReport',
      'description':
          '生成批改报告卡，UI 对照批改结果页展示：分数环（无评分细则时为 全对/半对/全错 三档判定）、错误位置标注、错因分析、提分 Tips；用户可把错题存入错题本。单题传 items 数组（1 项）或直接传单题字段；多题批改时在同一回复中多次调用本工具（每题一次），或一次传多元素 items；整卷传 rows / causes / advices。学生没有提供评分细则 / 参考答案时，不要自定满分和细分分数：给 verdict（全对 / 半对 / 全错）并设 isEstimate=true、省略 score 与 fullScore；提供了评分细则时才给 score 与 fullScore。学生作答正确、没有错误时，annotations、errors、weakPoints、tips 一律省略或传空数组 []，不要编造错误或硬凑建议。每道题必须给出题目信息：优先题号 no；没有题号时在 stem 里粘贴完整题目内容。批改结论只出现在报告卡里，不要在正文重复输出分数和错因。',
      'parameters': {
        'type': 'object',
        'properties': {
          'items': {
            'type': 'array',
            'description': '题目报告列表，每项一道题',
            'items': {
              'type': 'object',
              'properties': {
                'no': {'type': 'string', 'description': '题号，如「2」「12」「第 3 题(2)」；没有题号写 ""'},
                'stem': {'type': 'string', 'description': '题目内容（没有题号时必须粘贴完整题目；有题号时也要写题目摘要或全文）'},
                'topic': {'type': 'string', 'description': '题型/主题（可选）'},
                'score': {'type': 'number', 'description': '得分（仅在提供了评分细则时填写；无评分细则时省略）'},
                'fullScore': {'type': 'number', 'description': '满分（仅在提供了评分细则时填写；无评分细则时省略，不要自定满分）'},
                'isEstimate': {'type': 'boolean', 'description': '是否无评分细则的三档判定'},
                'verdict': {
                  'type': 'string',
                  'description': '无评分细则时的三档判定，只能是「全对」「半对」「全错」；有评分细则时留空或省略',
                },
                'comment': {'type': 'string', 'description': '评语（60~150 字，先肯定再指出核心问题）'},
                'knowledge': {'type': 'array', 'items': {'type': 'string'}, 'description': '考查知识点 2~4 个'},
                'weakPoints': {'type': 'array', 'items': {'type': 'string'}, 'description': '暴露的薄弱知识点（全对为空）'},
                'annotations': {
                  'type': 'array',
                  'description': '错误位置标注：仅在学生作答确有错误时填，引用学生作答中的原文片段并说明错在哪；全对时省略或传 []',
                  'items': {
                    'type': 'object',
                    'properties': {
                      'quote': {'type': 'string', 'description': '学生作答中的错误原文片段（尽量逐字）'},
                      'note': {'type': 'string', 'description': '该处的错误说明与正确做法（30 字内）'},
                    },
                    'required': ['quote', 'note'],
                  },
                },
                'errors': {
                  'type': 'array',
                  'description': '错因分析：仅在确有错误或扣分时填；全对时省略或传 []',
                  'items': {
                    'type': 'object',
                    'properties': {
                      'title': {'type': 'string', 'description': '错因标题（15 字内）'},
                      'detail': {'type': 'string', 'description': '具体说明：错在哪一步、为什么错、正确做法'},
                    },
                    'required': ['title', 'detail'],
                  },
                },
                'tips': {
                  'type': 'array',
                  'items': {'type': 'string'},
                  'description': '提分建议（2~3 条）：仅在未全对时填；全对时省略或传 []，不要硬凑',
                },
              },
            },
          },
          'no': {'type': 'string', 'description': '单题模式：题号（items 为空时也可直接传单题字段）'},
          'stem': {'type': 'string', 'description': '单题模式：题目内容'},
          'topic': {'type': 'string', 'description': '单题模式：题型/主题'},
          'score': {'type': 'number', 'description': '单题模式：得分（仅提供了评分细则时填）'},
          'fullScore': {'type': 'number', 'description': '单题模式：满分（仅提供了评分细则时填）'},
          'isEstimate': {'type': 'boolean', 'description': '单题模式：是否无评分细则的三档判定'},
          'verdict': {
            'type': 'string',
            'description': '单题模式：无评分细则时的三档判定（全对 / 半对 / 全错）；有细则时留空或省略',
          },
          'comment': {'type': 'string', 'description': '单题模式：评语'},
          'knowledge': {'type': 'array', 'items': {'type': 'string'}, 'description': '单题模式：考查知识点'},
          'weakPoints': {'type': 'array', 'items': {'type': 'string'}, 'description': '单题模式：薄弱知识点（全对为空）'},
          'annotations': {
            'type': 'array',
            'description': '单题模式：错误位置标注（仅确有错误时填；全对时省略或传 []）',
            'items': {
              'type': 'object',
              'properties': {
                'quote': {'type': 'string'},
                'note': {'type': 'string'},
              },
              'required': ['quote', 'note'],
            },
          },
          'errors': {
            'type': 'array',
            'description': '单题模式：错因分析（仅确有错误或扣分时填；全对时省略或传 []）',
            'items': {
              'type': 'object',
              'properties': {
                'title': {'type': 'string'},
                'detail': {'type': 'string'},
              },
              'required': ['title', 'detail'],
            },
          },
          'tips': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '单题模式：提分建议（仅未全对时填 2~3 条；全对时省略或传 []）',
          },
          'rows': {
            'type': 'array',
            'description': '整卷模式：各小题分数',
            'items': {
              'type': 'object',
              'properties': {
                'no': {'type': 'string', 'description': '题号'},
                'type': {'type': 'string', 'description': '题型'},
                'full': {'type': 'number', 'description': '满分'},
                'got': {'type': 'number', 'description': '得分'},
                'reason': {'type': 'string', 'description': '失分原因；满分写 —'},
              },
              'required': ['no', 'full', 'got'],
            },
          },
          'causes': {
            'type': 'array',
            'description': '整卷模式：错因一览（按扣分从高到低）',
            'items': {
              'type': 'object',
              'properties': {
                'name': {'type': 'string'},
                'lose': {'type': 'number'},
                'tone': {'type': 'string', 'enum': ['danger', 'warning']},
                'desc': {'type': 'string'},
              },
              'required': ['name', 'desc'],
            },
          },
          'advices': {'type': 'array', 'items': {'type': 'string'}, 'description': '整卷模式：下一步建议'},
          'note': {'type': 'string', 'description': '可选：一句话总体说明'},
        },
      },
    },
  };

  /// 内置工具（DeveloperMode）：打开应用内的「开发者选项」开启/关闭确认框。
  /// 仅当用户明确要求开启、关闭或切换开发者模式时调用，由用户在弹框里亲自决定；
  /// AI 不得自行改变开关状态，也不得在正文里声称已开启/已关闭。
  static const Map<String, dynamic> developerModeTool = {
    'type': 'function',
    'function': {
      'name': 'DeveloperMode',
      'description':
          '打开应用内的「开发者选项」开启/关闭确认框。仅当用户明确要求「开启开发者模式」「打开开发者选项」「关闭开发者模式」「切换开发者模式」等与开关开发者模式直接相关的指令时才调用；用户只是在讨论开发、调试、代码、toolcall、报错或询问功能位置时严禁调用。本工具只弹出确认框，不会直接改变开关状态；调用后立即结束本轮，不要替用户选择开或关，也不要在正文里宣称已开启或已关闭。',
      'parameters': {
        'type': 'object',
        'properties': {
          'intent': {
            'type': 'string',
            'enum': ['on', 'off', 'toggle'],
            'description':
                '用户表达的开/关意图，仅用于弹框默认提示；实际开关状态以用户在弹框中的选择为准',
          },
        },
      },
    },
  };

  /// 解析响应中的 tool_calls 片段（流式 delta 或非流式 message 均适用）
  static List<_ToolCallDelta> _extractToolCalls(dynamic json) {
    final out = <_ToolCallDelta>[];
    try {
      if (json is! Map) return out;
      final choices = json['choices'];
      if (choices is! List || choices.isEmpty) return out;
      final c = choices.first;
      if (c is! Map) return out;
      final d = c['delta'] ?? c['message'];
      if (d is! Map) return out;
      final arr = d['tool_calls'];
      if (arr is! List) return out;
      for (var i = 0; i < arr.length; i++) {
        final e = arr[i];
        if (e is! Map) continue;
        final idx = e['index'] is num ? (e['index'] as num).toInt() : i;
        final id = e['id']?.toString() ?? '';
        var name = '';
        var args = '';
        final fn = e['function'];
        if (fn is Map) {
          name = fn['name']?.toString() ?? '';
          final a = fn['arguments'];
          if (a is String) {
            args = a;
          } else if (a != null) {
            args = jsonEncode(a);
          }
        }
        if (name.isEmpty && args.isEmpty) continue;
        out.add(_ToolCallDelta(idx, name, args, id: id));
      }
    } catch (e) { logIgnored(e); }
    return out;
  }

  static String _extractFinishReason(dynamic json) {
    try {
      if (json is! Map) return '';
      final choices = json['choices'];
      if (choices is! List || choices.isEmpty) return '';
      final c = choices.first;
      if (c is! Map) return '';
      return c['finish_reason']?.toString() ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 从响应 JSON 中提取 usage（DeepSeek / OpenAI 的 prompt_tokens / completion_tokens，
  /// 思考 token 取 completion_tokens_details.reasoning_tokens；也兼容部分中转直接返回 reasoning_tokens；
  /// 第 4 位为输入缓存命中 token，兼容 DeepSeek 的 prompt_cache_hit_tokens 与 OpenAI 的 cached_tokens）
  static List<int> extractUsage(dynamic json) {
    try {
      if (json is Map && json['usage'] is Map) {
        final u = json['usage'] as Map;
        final p = _i(u['prompt_tokens'] ?? u['input_tokens'] ?? u['promptTokens']);
        final c = _i(u['completion_tokens'] ?? u['output_tokens'] ?? u['completionTokens']);
        var r = 0;
        final d = u['completion_tokens_details'];
        if (d is Map) r = _i(d['reasoning_tokens'] ?? d['reasoningTokens']);
        if (r == 0) r = _i(u['reasoning_tokens']);
        var hit = _i(u['prompt_cache_hit_tokens'] ?? u['cache_read_input_tokens']);
        final pd = u['prompt_tokens_details'];
        if (hit == 0 && pd is Map) {
          hit = _i(pd['cached_tokens'] ?? pd['cacheHitTokens']);
        }
        if (hit > p) hit = p;
        return [p, c, r, hit];
      }
    } catch (e) { logIgnored(e); }
    return const [0, 0, 0, 0];
  }

  /// 从整段原始响应（SSE 多行 data: 或单段 JSON）里找最后一次出现的 usage 并提取
  /// 返回 [prompt, completion, reasoning, cacheHit]；找不到返回 [0,0,0,0]
  static List<int> extractUsageFromRaw(String raw) {
    if (raw.trim().isEmpty) return const [0, 0, 0, 0];
    var out = const [0, 0, 0, 0];
    void scan(dynamic j) {
      final u = extractUsage(j);
      if (u[0] + u[1] + u[2] > 0) out = u;
    }
    try {
      final t = raw.trim();
      if (t.startsWith('{')) {
        scan(jsonDecode(t));
        return out;
      }
    } catch (e) { logIgnored(e); }
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final l = line.trim();
      if (!l.startsWith('data:')) continue;
      final payload = l.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      if (!payload.contains('usage')) continue;
      try {
        scan(jsonDecode(payload));
      } catch (e) { logIgnored(e); }
    }
    return out;
  }

  static int _i(dynamic v) {
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim()) ?? 0;
    return 0;
  }

  /// 开发者选项开启后，网络层把每次请求/响应（已脱敏）回传到这里
  static void Function(LlmLog)? debugSink;
  static int _logSeq = 0;

  static String _redact(String s) {
    var out = s;
    // JSON 字段中的 key / token / secret 值统一打码
    out = out.replaceAllMapped(
      RegExp(
        r'("[^"]*(?:key|token|secret|authorization)[^"]*"\s*:\s*)"[^"]*"',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}"***"',
    );
    out = out.replaceAllMapped(
      RegExp(r'(Bearer\s+)[A-Za-z0-9._\-]+', caseSensitive: false),
      (m) => '${m.group(1)}***',
    );
    if (out.length > 20000) out = '${out.substring(0, 20000)}\n…（内容过长已截断）';
    return out;
  }

  static String _tagOf(String url) {
    if (url.contains('/models')) return '模型列表';
    if (url.contains('/chat/completions')) return '对话请求';
    return '接口请求';
  }

  static void _emit(LlmLog log) {
    final fn = debugSink;
    if (fn == null) return;
    try {
      fn(log);
    } catch (e) { logIgnored(e); }
  }

  static LlmLog _newLog(
    String method,
    String url,
    Map<String, String>? headers,
    String? body,
  ) {
    final now = DateTime.now();
    final hs = <String>[];
    headers?.forEach((k, v) {
      hs.add(
        '$k: ${k.toLowerCase() == 'authorization' ? 'Bearer ***' : _redact(v)}',
      );
    });
    if (method == 'POST' &&
        !hs.any((l) => l.toLowerCase().startsWith('content-type:'))) {
      hs.add('content-type: application/json; charset=utf-8');
    }
    return LlmLog(
      id: 'log-${now.microsecondsSinceEpoch}-${_logSeq++}',
      at: now.toIso8601String(),
      tag: _tagOf(url),
      method: method,
      url: _redact(url),
      headers: hs.join('\n'),
      request: _redact(body ?? ''),
    );
  }

  static Future<Map<String, dynamic>> _send(
    String method,
    String url, {
    Map<String, String>? headers,
    String? body,
    int timeout = 90,
    LlmCancelToken? cancel,
  }) async {
    _beginRequest();
    final started = DateTime.now();
    final log = _newLog(method, url, headers, body);
    final client = http.Client();
    cancel?.onCancel(client.close);
    try {
      final uri = Uri.parse(url);
      final reqHeaders = <String, String>{'accept': 'application/json'};
      if (headers != null) reqHeaders.addAll(headers);
      http.Response resp;
      if (method == 'GET') {
        resp = await _fgTimeout(client.get(uri, headers: reqHeaders), timeout);
      } else {
        reqHeaders['content-type'] = 'application/json; charset=utf-8';
        resp = await _fgTimeout(
          client.post(uri, headers: reqHeaders, body: utf8.encode(body ?? '')),
          timeout,
        );
      }
      log.status = resp.statusCode;
      log.response = _redact(utf8.decode(resp.bodyBytes, allowMalformed: true));
      log.ok = resp.statusCode >= 200 && resp.statusCode < 300;
      return {
        'status': resp.statusCode,
        'body': utf8.decode(resp.bodyBytes, allowMalformed: true),
      };
    } on TimeoutException {
      log.error = cancel?.isCancelled == true ? '已取消' : '请求超时';
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      throw LlmException('请求超时', retryable: true);
    } on http.ClientException {
      log.error = cancel?.isCancelled == true ? '已取消' : '网络请求失败';
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      throw LlmException('网络请求失败（请检查网络、接口地址或跨域限制）', retryable: true);
    } on FormatException {
      log.error = '接口地址格式不正确';
      throw LlmException('接口地址格式不正确');
    } catch (e) {
      log.error = cancel?.isCancelled == true ? '已取消' : e.toString();
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      if (e is LlmException) rethrow;
      throw LlmException('网络请求失败：$e', retryable: true);
    } finally {
      log.ms = DateTime.now().difference(started).inMilliseconds;
      _emit(log);
      try {
        client.close();
      } catch (e) { logIgnored(e); }
      _endRequest();
    }
  }

  /// 流式请求（SSE）：逐块解析 choices[0].delta.content，累积后通过 [onDelta] 回调。
  /// 若服务端忽略 stream 参数直接返回整段 JSON，会自动兼容解析。
  static Future<String> _streamChat(
    Settings s,
    Map<String, dynamic> payload,
    int timeout,
    void Function(String full)? onDelta,
    void Function(String full)? onReasoning,
    void Function(String name, String arguments)? onToolCall,
    LlmCancelToken? cancel, {
    void Function(List<ToolCallInfo> calls)? onToolCallsComplete,
    List<int>? usageSink,
  }) async {
    _beginRequest();
    final started = DateTime.now();
    final url = '${s.llmUrl}/chat/completions';
    final log = _newLog('POST', url, {
      'accept': 'text/event-stream, application/json',
      'authorization': 'Bearer ${s.llmKey.trim()}',
      'content-type': 'application/json; charset=utf-8',
    }, jsonEncode(payload));
    final client = http.Client();
    cancel?.onCancel(client.close);
    final rawAll = StringBuffer();
    try {
      final uri = Uri.parse(url);
      final req = http.Request('POST', uri);
      req.headers.addAll({
        'accept': 'text/event-stream, application/json',
        'authorization': 'Bearer ${s.llmKey.trim()}',
        'content-type': 'application/json; charset=utf-8',
      });
      req.body = jsonEncode(payload);
      final resp = await _fgTimeout(client.send(req), timeout);
      log.status = resp.statusCode;
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final body = await _fgTimeout(resp.stream.bytesToString(), 20);
        rawAll.write(body);
        throw _statusError(resp.statusCode, body);
      }
      final acc = StringBuffer();
      final reasonAcc = StringBuffer();
      final rawFallback = StringBuffer();
      final toolBufs = <int, _ToolCallBuffer>{};
      var finishReason = '';
      final lines = _fgIdleTimeout(
        resp.stream.transform(utf8.decoder).transform(const LineSplitter()),
        timeout,
      );
      await for (final line in lines) {
        rawAll.writeln(line);
        if (cancel?.isCancelled == true) {
          throw LlmException('已取消', cancelled: true);
        }
        final t = line.trim();
        if (t.isEmpty) continue;
        if (t.startsWith('data:')) {
          final data = t.substring(5).trim();
          if (data.isEmpty) continue;
          if (data == '[DONE]') break;
          dynamic j;
          try {
            j = jsonDecode(data);
          } catch (_) {
            continue;
          }
          if (j is Map && j['error'] != null) {
            throw LlmException('模型返回错误：${_detailOf(j['error'])}');
          }
          final r = _extractReasoning(j);
          if (r.isNotEmpty) {
            reasonAcc.write(r);
            onReasoning?.call(reasonAcc.toString());
          }
          final c = _extractContent(j);
          if (c != null && c.isNotEmpty) {
            acc.write(c);
            onDelta?.call(acc.toString());
          }
          final parts = _extractToolCalls(j);
          if (parts.isNotEmpty) {
            for (final p in parts) {
              final buf = toolBufs.putIfAbsent(p.index, _ToolCallBuffer.new);
              if (p.id.isNotEmpty && buf.id.isEmpty) buf.id = p.id;
              if (p.name.isNotEmpty) {
                if (buf.name.isEmpty) {
                  buf.name = p.name;
                } else if (!buf.name.startsWith(p.name)) {
                  buf.name += p.name;
                }
              }
              buf.args.write(p.arguments);
              if (buf.name.isNotEmpty) {
                onToolCall?.call(buf.name, buf.args.toString());
              }
            }
          }
          final fr = _extractFinishReason(j);
          if (fr.isNotEmpty) finishReason = fr;
          if (j is Map && j['usage'] != null) {
            final u = extractUsage(j);
            if (u[0] + u[1] + u[2] > 0) usageSink?.addAll(u);
          }
        } else if (!t.startsWith(':') && !t.startsWith('event:')) {
          rawFallback.write(line);
        }
      }
      // 明确因长度上限被截断：即使已有部分正文或半截工具参数也不能当成功结果
      if (finishReason == 'length') {
        throw LlmException(
          reasonAcc.isNotEmpty && acc.isEmpty ? '思考被截断，请重试' : '回答被截断，请重试',
        );
      }
      final callsDone = _collectToolCalls(toolBufs);
      if (acc.isNotEmpty) {
        log.ok = true;
        onToolCallsComplete?.call(callsDone);
        return acc.toString().trim();
      }
      // 只调用了工具（没有正文）：由调用方使用工具结果，不算空响应
      if (callsDone.isNotEmpty) {
        log.ok = true;
        onToolCallsComplete?.call(callsDone);
        return '';
      }
      // 兼容：部分服务端忽略 stream:true，直接返回一整段 JSON
      if (rawFallback.toString().trim().isNotEmpty) {
        try {
          final j = jsonDecode(rawFallback.toString());
          if (j is Map && j['error'] != null) {
            throw LlmException('模型返回错误：${_detailOf(j['error'])}');
          }
          final r = _extractReasoning(j);
          if (r.isNotEmpty) onReasoning?.call(r);
          final parts = _extractToolCalls(j);
          final fbCalls = <ToolCallInfo>[
            for (var pi = 0; pi < parts.length; pi++)
              if (parts[pi].name.isNotEmpty)
                ToolCallInfo(
                  parts[pi].id.isEmpty ? 'call_$pi' : parts[pi].id,
                  parts[pi].name,
                  parts[pi].arguments,
                ),
          ];
          for (final p in parts) {
            if (p.name.isNotEmpty) onToolCall?.call(p.name, p.arguments);
          }
          if (_extractFinishReason(j) == 'length') {
            throw LlmException(r.isNotEmpty ? '思考被截断，请重试' : '回答被截断，请重试');
          }
          final c = _extractContent(j);
          if (c != null) {
            log.ok = true;
            usageSink?.addAll(extractUsage(j));
            onToolCallsComplete?.call(fbCalls);
            return c.trim();
          }
          if (parts.isNotEmpty) {
            log.ok = true;
            usageSink?.addAll(extractUsage(j));
            onToolCallsComplete?.call(fbCalls);
            return '';
          }
        } on LlmException {
          rethrow;
        } catch (e) { logIgnored(e); }
      }
      if (reasonAcc.isNotEmpty) {
        throw LlmException('模型只输出了思考过程，没有生成正文，请重试');
      }
      throw LlmException('模型返回为空，请重试');
    } on LlmException catch (e) {
      log.error = e.message;
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      rethrow;
    } on TimeoutException {
      log.error = cancel?.isCancelled == true ? '已取消' : '请求超时';
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      throw LlmException('请求超时', retryable: true);
    } on http.ClientException {
      log.error = cancel?.isCancelled == true ? '已取消' : '网络请求失败';
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      throw LlmException('网络请求失败（请检查网络、接口地址或跨域限制）', retryable: true);
    } on FormatException {
      log.error = '接口地址格式不正确';
      throw LlmException('接口地址格式不正确');
    } catch (e) {
      log.error = cancel?.isCancelled == true ? '已取消' : e.toString();
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      if (e is LlmException) rethrow;
      throw LlmException('网络请求失败：$e', retryable: true);
    } finally {
      log.response = _redact(rawAll.toString());
      log.ms = DateTime.now().difference(started).inMilliseconds;
      _emit(log);
      try {
        client.close();
      } catch (e) { logIgnored(e); }
      _endRequest();
    }
  }

  static List<ToolCallInfo> _collectToolCalls(Map<int, _ToolCallBuffer> bufs) {
    final keys = bufs.keys.toList()..sort();
    return [
      for (final k in keys)
        if (bufs[k]!.name.isNotEmpty)
          ToolCallInfo(
            bufs[k]!.id.isEmpty ? 'call_$k' : bufs[k]!.id,
            bufs[k]!.name,
            bufs[k]!.args.toString(),
          ),
    ];
  }

  /// 规范化对话消息，避免 API 报「assistant message must follow a user message」。
  /// - 开头的 assistant（欢迎语）丢弃，直到遇到第一条 user；
  /// - 连续 assistant 合并为一条，保证 assistant 严格跟在 user 后；
  /// - system 提前到最前，保留其后的相对顺序。
  static List<Map<String, dynamic>> _normalizeMessages(
    List<Map<String, dynamic>> messages,
  ) {
    final systems = <Map<String, dynamic>>[];
    final rest = <Map<String, dynamic>>[];
    for (final m in messages) {
      if (m['role'] == 'system') {
        systems.add(m);
      } else {
        rest.add(m);
      }
    }
    final out = <Map<String, dynamic>>[...systems];
    String textOf(dynamic c) => c is List
        ? c
              .whereType<Map>()
              .map((e) => '${e['text'] ?? ''}')
              .where((s) => s.trim().isNotEmpty)
              .join('\n')
        : '${c ?? ''}';
    List<dynamic> partsOf(dynamic c) => c is List
        ? List<dynamic>.of(c)
        : [
            if ('${c ?? ''}'.trim().isNotEmpty)
              {'type': 'text', 'text': '${c ?? ''}'},
          ];
    var hasUser = false;
    for (final m in rest) {
      if (m['role'] == 'user') {
        hasUser = true;
        // 连续 user 消息（例如跳过失败回复后）合并为一条，兼容要求角色交替的接口
        if (out.isNotEmpty && out.last['role'] == 'user') {
          final last = out.last;
          final a = last['content'];
          final b = m['content'];
          if (a is List || b is List) {
            out[out.length - 1] = {
              'role': 'user',
              'content': [...partsOf(a), ...partsOf(b)],
            };
          } else {
            final ta = textOf(a).trim();
            final tb = textOf(b).trim();
            out[out.length - 1] = {
              'role': 'user',
              'content': [
                if (ta.isNotEmpty) ta,
                if (tb.isNotEmpty) tb,
              ].join('\n\n'),
            };
          }
        } else {
          out.add(m);
        }
        continue;
      }
      // tool 结果消息：原样保留，供多轮工具调用（如 render_card 后继续输出）回传
      if (m['role'] == 'tool') {
        out.add(m);
        continue;
      }
      // assistant：必须已有 user 在前
      if (!hasUser) continue;
      final last = out.last;
      // 带 tool_calls 的 assistant 与工具结果（tool 消息）必须保持独立，不可与后续正文合并
      if (last['role'] == 'assistant' && last['tool_calls'] == null) {
        final merged = Map<String, dynamic>.of(last);
        merged['content'] = '${last['content'] ?? ''}\n\n${m['content'] ?? ''}';
        if (last['reasoning_content'] != null ||
            m['reasoning_content'] != null) {
          merged['reasoning_content'] =
              '${last['reasoning_content'] ?? ''}\n\n${m['reasoning_content'] ?? ''}';
        }
        out[out.length - 1] = merged;
      } else {
        out.add(m);
      }
    }
    return out;
  }

  static Future<String> chat(
    Settings s,
    List<Map<String, dynamic>> messages, {
    String? model,
    double temperature = 0.3,
    int timeout = 90,
    bool stream = true,
    void Function(String full)? onDelta,
    void Function(String full)? onReasoning,
    void Function(String name, String arguments)? onToolCall,
    void Function(List<ToolCallInfo> calls)? onToolCallsComplete,
    List<Map<String, dynamic>>? tools,
    LlmCancelToken? cancel,
    List<int>? usageSink,
  }) async {
    if (s.llmBaseUrl.trim().isEmpty || s.llmKey.trim().isEmpty) {
      throw LlmException('请先在设置中填写 API Key、Base URL 与模型');
    }
    final useModel = (model ?? s.llmModel).trim();
    if (useModel.isEmpty) throw LlmException('请在设置中填写模型名称');
    final payload = {
      'model': useModel,
      'messages': _normalizeMessages(_withMemoryContext(messages)),
      'temperature': temperature,
      'stream': stream,
      if (s.llmThinking && supportsThinking(s, useModel))
        'thinking': {'type': 'enabled'},
      if (s.llmWebSearch || (tools != null && tools.isNotEmpty))
        'tools': [
          if (s.llmWebSearch) ...[
            {'type': 'deepseek_web_search'},
            {'type': 'deepseek_read_url'},
          ],
          ...?tools,
        ],
    };
    // 本次请求开始时的后台序号：期间只要切过后台就不再自动重试
    final bgEpoch = backgroundEpoch;
    var gotProgress = false;
    void handleDelta(String full) {
      gotProgress = true;
      onDelta?.call(full);
    }

    void handleReasoning(String full) {
      if (full.trim().isNotEmpty) gotProgress = true;
      onReasoning?.call(full);
    }

    void handleToolCall(String name, String arguments) {
      gotProgress = true;
      onToolCall?.call(name, arguments);
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      try {
        if (!stream) {
          final res = await _send(
            'POST',
            '${s.llmUrl}/chat/completions',
            headers: {'authorization': 'Bearer ${s.llmKey.trim()}'},
            body: jsonEncode(payload),
            timeout: timeout,
            cancel: cancel,
          );
          final status = res['status'] as int;
          final body = res['body'] as String;
          if (status < 200 || status >= 300) throw _statusError(status, body);
          dynamic json;
          try {
            json = jsonDecode(body);
          } catch (_) {
            throw LlmException('返回内容不是 JSON');
          }
          if (json is Map && json['error'] != null) {
            throw LlmException('模型返回错误：${_detailOf(json['error'])}');
          }
          final reasoning = _extractReasoning(json);
          if (reasoning.isNotEmpty) handleReasoning(reasoning.trim());
          if (_extractFinishReason(json) == 'length') {
            throw LlmException(
              reasoning.isNotEmpty ? '思考被截断，请重试' : '回答被截断，请重试',
            );
          }
          final parts = _extractToolCalls(json);
          final completeCalls = <ToolCallInfo>[
            for (var pi = 0; pi < parts.length; pi++)
              if (parts[pi].name.isNotEmpty)
                ToolCallInfo(
                  parts[pi].id.isEmpty ? 'call_$pi' : parts[pi].id,
                  parts[pi].name,
                  parts[pi].arguments,
                ),
          ];
          for (final p in parts) {
            if (p.name.isNotEmpty) handleToolCall(p.name, p.arguments);
          }
          final content = _extractContent(json);
          final usage = extractUsage(json);
          if (content == null) {
            if (parts.isNotEmpty) {
              usageSink?.addAll(usage);
              onToolCallsComplete?.call(completeCalls);
              return '';
            }
            throw LlmException('模型返回为空，请重试');
          }
          usageSink?.addAll(usage);
          onToolCallsComplete?.call(completeCalls);
          return content.toString().trim();
        }
        return await _streamChat(
          s,
          payload,
          timeout,
          handleDelta,
          handleReasoning,
          handleToolCall,
          cancel,
          onToolCallsComplete: onToolCallsComplete,
          usageSink: usageSink,
        );
      } on LlmException catch (e) {
        if (e.cancelled) rethrow;
        // 请求期间切到后台（或当前仍在后台）：把失败视为被后台挂起打断，
        // 不自动重试，避免回到前台时又重新发起一次请求；
        // 思考/正文/工具进度已产生时同样不重试，防止内容从头再来。
        final bgInterrupted = !appForeground || backgroundEpoch != bgEpoch;
        if (bgInterrupted && e.retryable) {
          throw LlmException('请求中断');
        }
        final canRetry =
            e.retryable &&
            !gotProgress &&
            attempt == 0 &&
            cancel?.isCancelled != true;
        if (!canRetry) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (!appForeground || backgroundEpoch != bgEpoch) {
          throw LlmException('请求中断');
        }
      }
    }
    throw LlmException('请求失败');
  }

  /* ---------- 文档上传解析（DeepSeek Files API） ---------- */
  /// 图文混排解析：保留文档里的图表、示意图并按原位置随文字交给模型
  static const String purposeRich = 'rich_layout_recognition';

  /// 纯文本 / 表格 / 电子书：服务端自动转 Markdown，不计解析费用
  static const String purposePlain = 'user_data';

  static const Set<String> _richExts = {
    'pdf',
    'doc',
    'docx',
    'ppt',
    'pptx',
    'png',
    'jpg',
    'jpeg',
    'webp',
    'gif',
    'bmp',
    'tif',
    'tiff',
  };

  /// 按扩展名选择解析方式：PDF / Word / PowerPoint / 图片走 rich_layout_recognition，
  /// 其余（txt、md、csv、json、代码、xlsx/xls、epub/mobi）用 user_data。
  static String documentPurpose(String filename) {
    final n = filename.trim().toLowerCase();
    final dot = n.lastIndexOf('.');
    final ext = dot >= 0 ? n.substring(dot + 1) : '';
    return _richExts.contains(ext) ? purposeRich : purposePlain;
  }

  /// 上传单个文件到 Files API 并等待解析完成（返回可引用的 file_id）。
  /// 注意 multipart 中 `purpose` 必须排在 `file` 之前，否则服务端返回 400。
  static Future<UploadedDoc> uploadDocument(
    Settings s, {
    required String name,
    required Uint8List bytes,
    String? purpose,
    int timeout = 300,
    LlmCancelToken? cancel,
  }) async {
    if (s.llmKey.trim().isEmpty) throw LlmException('请先在设置中填写 API Key');
    _beginRequest();
    final usePurpose = purpose ?? documentPurpose(name);
    final url = s.filesUrl;
    final log = _newLog('POST', url, {
      'authorization': 'Bearer ${s.llmKey.trim()}',
    }, 'purpose=$usePurpose\nfilename=$name\nbytes=${bytes.length}');
    final started = DateTime.now();
    final client = http.Client();
    cancel?.onCancel(client.close);
    try {
      final req = http.MultipartRequest('POST', Uri.parse(url))
        ..headers['accept'] = 'application/json'
        ..headers['authorization'] = 'Bearer ${s.llmKey.trim()}';
      // 字段顺序：先 purpose 后 file（DeepSeek 的硬性要求）
      req.fields['purpose'] = usePurpose;
      req.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: name),
      );
      final streamed = await _fgTimeout(client.send(req), timeout);
      final resp = await _fgTimeout(http.Response.fromStream(streamed), 60);
      final body = utf8.decode(resp.bodyBytes, allowMalformed: true);
      log.status = resp.statusCode;
      log.response = _redact(body);
      log.ok = resp.statusCode >= 200 && resp.statusCode < 300;
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw _documentError(resp.statusCode, body);
      }
      dynamic json;
      try {
        json = jsonDecode(body);
      } catch (_) {
        throw LlmException('文件解析返回内容异常');
      }
      final id = json is Map ? (json['id'] ?? '').toString() : '';
      if (id.isEmpty) throw LlmException('文件解析未返回 file_id');
      final fname = json is Map ? (json['filename'] ?? name).toString() : name;
      return UploadedDoc(
        id: id,
        name: fname.isEmpty ? name : fname,
        purpose: json is Map
            ? (json['purpose'] ?? usePurpose).toString()
            : usePurpose,
        bytes: json is Map && json['bytes'] is num
            ? (json['bytes'] as num).toInt()
            : bytes.length,
      );
    } on TimeoutException {
      throw LlmException('文档上传或解析超时，请稍后重试', retryable: true);
    } on http.ClientException {
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      throw LlmException('上传失败（请检查网络、接口地址或跨域限制）', retryable: true);
    } on FormatException {
      throw LlmException('接口地址格式不正确');
    } catch (e) {
      if (cancel?.isCancelled == true)
        throw LlmException('已取消', cancelled: true);
      if (e is LlmException) rethrow;
      throw LlmException('上传失败：$e', retryable: true);
    } finally {
      log.ms = DateTime.now().difference(started).inMilliseconds;
      _emit(log);
      try {
        client.close();
      } catch (e) { logIgnored(e); }
      _endRequest();
    }
  }

  static LlmException _documentError(int status, String body) {
    var detail = '';
    try {
      final j = jsonDecode(body);
      if (j is Map && j['error'] != null) detail = _detailOf(j['error']);
    } catch (e) { logIgnored(e); }
    String msg;
    switch (status) {
      case 400:
        msg = detail.isNotEmpty ? '文档无法解析：$detail' : '文档无法解析或格式不支持（加密文档请先解除密码）';
        break;
      case 408:
        msg = '上传超时，请检查网络后重试';
        break;
      case 413:
        msg = '文件过大（文档最大 100MB）';
        break;
      case 429:
        msg = '同时上传的文档过多，请稍后再试';
        break;
      case 500:
        msg = '解析结果不完整，请重试或更换文件';
        break;
      case 503:
        msg = '服务繁忙，请稍后重试';
        break;
      case 504:
        msg = '文档解析超时，请稍后重试';
        break;
      default:
        msg = detail.isNotEmpty ? '文档解析失败：$detail' : '文档解析失败（$status）';
    }
    return LlmException(
      msg,
      retryable:
          status == 408 ||
          status == 429 ||
          status == 500 ||
          status == 503 ||
          status == 504,
    );
  }

  static Future<List<String>> fetchModels(
    Settings s, {
    LlmCancelToken? cancel,
  }) async {
    final res = await _send(
      'GET',
      '${s.llmUrl}/models',
      headers: {'authorization': 'Bearer ${s.llmKey.trim()}'},
      timeout: 15,
      cancel: cancel,
    );
    final status = res['status'] as int;
    if (status < 200 || status >= 300) return <String>[];
    try {
      final j = jsonDecode(res['body'] as String);
      final arr = (j is Map ? (j['data'] ?? j['models']) : null) as List?;
      if (arr == null) return <String>[];
      final out = <String>[];
      for (final m in arr) {
        final id = m is String ? m : (m is Map ? m['id']?.toString() : null);
        if (id != null && id.isNotEmpty) out.add(id);
      }
      return out;
    } catch (_) {
      return <String>[];
    }
  }

  /* ---------- 单题批改 ---------- */
  static Future<SingleReport> single(
    Settings s,
    SingleForm f, {
    LlmCancelToken? cancel,
    void Function(HtmlCard card)? onCard,
    void Function(PlotSpec spec)? onPlot,
    void Function(String title, String html)? onHtml,
    void Function(ReportToolArgs report)? onReport,
    void Function(ToolEvent event)? onToolEvent,
    void Function(ToolEvent event)? onToolEventDone,
    void Function(String? activity)? onActivity,
    List<int>? usageSink,
  }) async {
    final q = f.question.trim();
    final a = f.answer.trim();
    final rubric = f.rubric.trim();
    final hasRubric = rubric.isNotEmpty;
    final hasImg = f.qImg.isNotEmpty || f.aImg.isNotEmpty;
    final sys = [
      '你是一名严谨的中国高中阅卷老师，负责批改学生的单题作答。',
      '只输出一个 JSON 对象，不要输出 Markdown 代码块标记或任何解释文字。JSON 结构：',
      '{"verdict": "全对 | 半对 | 全错（未提供评分细则时必填；提供了评分细则时留空字符串）", "score": 数字, "fullScore": 数字, "isEstimate": 布尔, "comment": "总评（80~160字，先肯定做对的部分，再指出核心问题）", "knowledge": ["考查知识点，2~4个"], "weakPoints": ["本次作答暴露的薄弱知识点，只填学生做错步骤相关的；全对时为空数组，最多2个"], "annotations": [{"quote": "学生作答中的错误原文片段", "note": "该处错在哪、正确做法（30字内）"}], "errors": [{"title": "错因标题（15字内）", "detail": "具体说明：错在哪一步、为什么错、正确做法（60~120字）"}], "tips": ["可操作的提分建议，2~3条"]}',
      '评分规则：',
      '1. 提供了「评分细则 / 参考答案」时，严格按细则分步给分，fullScore 取细则满分，isEstimate 设为 false，verdict 留空 ""；',
      '2. 未提供评分细则 / 参考答案时，不要自定满分、不要编造细分分数，只做三档判定：verdict 只能是「全对」「半对」「全错」（思路与结果都正确=全对；思路正确但关键步骤或结果有错、只完成部分=半对；完全不会或整体错误=全错），isEstimate 设为 true，score 与 fullScore 可省略；comment 里不要出现分数；',
      '3. 学生作答为空或完全错误时 verdict 为「全错」；有评分细则时 score 不超过 fullScore，可为 0.5 的倍数；',
      '4. annotations / errors 必须针对这份作答里的具体错误，不要使用空泛套话；学生作答正确、没有错误或扣分时，annotations、errors、weakPoints、tips 全部给空数组 []，不要写「细节提醒」或凑建议；',
      '5. 如果提供了题目或作答题图片，请先识别图片中的印刷文字与手写步骤再做批改；看不清的内容在 comment 中说明；',
      '6. 所有内容使用简体中文。',
      '7. 【上传异常处理，最高优先级】如果上传的图片模糊、空白、拍错、与题目无关、严重反光或截断，或者文字内容与学习题目完全无关，导致你无法可靠辨认出题目和作答，禁止编造分数、知识点、错因或任何批改结论。此时只输出下面这一个对象：{"error": "用一句话具体说明哪里看不清/内容有什么问题，并请用户重新上传清晰的题目与作答照片"}。error 字段非空时不要输出其他字段。只要能辨认出题目和作答，就正常按上面的 JSON 结构批改，不要用 error。',
      '8. 【辅助呈现工具】你可以按需调用 render_card（示意图/公式卡/对照表）、render_plot（函数图像）、render_html（交互演示）来直观呈现错因或涉及的知识点，让批改更易懂；但无论是否调用工具，最终都必须输出上面的 JSON 批改报告对象（这是主结果，不可省略，也不要用工具替代报告）。工具参数用真实换行，不要写成字面 \\n；不要在正文粘贴工具里的 HTML 或 JSON 参数。',
      '9. 【ShowReport 报告卡】输出 JSON 前一并调用 ShowReport 展示批改报告卡：items 放本题，给出题号 no 与题目内容 stem（没有题号时 stem 粘贴完整题目）；annotations 用学生作答中的错误原文片段 quote 标注错误位置并写 note，errors 写错因，tips 写提分建议；未提供评分细则时 items 里给 verdict（全对/半对/全错）并设 isEstimate=true、不填 score 与 fullScore；学生作答全对时 annotations、errors、weakPoints、tips 省略或传空数组 []，不要编造错误或硬凑建议。JSON 与 ShowReport 的判定/分数、错因必须一致。',
    ].join('\n');
    final text = [
      '【题目】\n${q.isEmpty ? '（见题目图片）' : q}',
      '【学生作答】\n${a.isEmpty ? '（见作答图片）' : a}',
      '【评分细则 / 参考答案】\n${rubric.isEmpty ? '（未提供）' : rubric}',
    ].join('\n\n');
    dynamic content = text;
    if (hasImg) {
      final parts = <Map<String, dynamic>>[
        {'type': 'text', 'text': text},
      ];
      if (f.qImg.isNotEmpty) {
        parts.add({
          'type': 'image_url',
          'image_url': {'url': f.qImg},
        });
      }
      if (f.aImg.isNotEmpty) {
        parts.add({
          'type': 'image_url',
          'image_url': {'url': f.aImg},
        });
      }
      content = parts;
    }
    final raw = await _chatWithReportTools(
      s,
      [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': content},
      ],
      temperature: 0.2,
      model: hasImg && s.imageModel.isNotEmpty ? s.imageModel : s.llmModel,
      onCard: onCard,
      onPlot: onPlot,
      onHtml: onHtml,
      onReport: onReport,
      onToolEvent: onToolEvent,
      onToolEventDone: onToolEventDone,
      onActivity: onActivity,
      usageSink: usageSink,
      cancel: cancel,
    );
    final parsed = parseJsonLoose(raw);
    final rep = normalizeReport(parsed);
    rep.isEstimate = !hasRubric;
    if (hasRubric) {
      // 有评分细则：按细则给分，不用三档判定
      rep.verdict = '';
    } else {
      // 无评分细则：只保留三档判定，内部按 1 / 0.5 / 0 归一
      if (rep.verdict.isEmpty) {
        rep.verdict = rep.gradeLabel;
      }
      rep.fullScore = 1;
      rep.score = verdictRatio(rep.verdict);
    }
    rep.fromLLM = true;
    // 相似题不随批改生成，改由报告页底部「举一反三」按钮点击后再生成
    rep.similar = [];
    return rep;
  }

  /* ---------- 相似题（举一反三，点击后按需生成） ---------- */
  static Future<List<SimilarQuestion>> similar(
    Settings s,
    SingleReport r,
    SingleForm f, {
    LlmCancelToken? cancel,
  }) async {
    const sys =
        '你是高三老师，根据学生的错题与错因出 2~3 道相似练习题。只输出一个 JSON 数组，不要任何解释文字或代码块标记。格式：[{"stem":"完整题干（可直接做，不附答案）","kp":"对应知识点","level":"基础 · 同型 或 提升 · 变式"}]。要求：不重复原题；第 1 道为基础同型，最后 1 道为提升变式；题干完整可直接作答。题目可能以图片形式提供，请以图片为准，不要编造图中不存在的条件。';
    final q = f.question.trim();
    final errs = r.errors.map((e) => '${e.title}：${e.detail}').join('\n');
    final kp = r.knowledge.where((k) => k.trim().isNotEmpty).join('、');
    final text = [
      '【原题】\n${q.isEmpty ? '（题目为图片，按知识点与错因出题）' : q}',
      if (kp.isNotEmpty) '【考查知识点】\n$kp',
      if (errs.isNotEmpty) '【原题错因】\n$errs',
      '请按以上错因出 2~3 道相似题。',
    ].join('\n\n');
    dynamic content = text;
    if (f.qImg.isNotEmpty || f.aImg.isNotEmpty) {
      final parts = <Map<String, dynamic>>[
        {'type': 'text', 'text': text},
      ];
      if (f.qImg.isNotEmpty) {
        parts.add({'type': 'text', 'text': '原题照片：'});
        parts.add({
          'type': 'image_url',
          'image_url': {'url': f.qImg},
        });
      }
      if (f.aImg.isNotEmpty) {
        parts.add({'type': 'text', 'text': '学生作答照片：'});
        parts.add({
          'type': 'image_url',
          'image_url': {'url': f.aImg},
        });
      }
      content = parts;
    }
    final raw = await chat(
      s,
      [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': content},
      ],
      temperature: 0.6,
      stream: false,
      model: (f.qImg.isNotEmpty || f.aImg.isNotEmpty) ? s.imageModel : null,
      cancel: cancel,
    );
    return normalizeSimilarList(
      parseJsonLoose(raw),
      kpFallback: r.knowledge.isNotEmpty ? r.knowledge.first : '同型巩固',
    );
  }

  /* ---------- 整卷批改 ---------- */
  static Future<ExamReport> exam(
    Settings s,
    ExamForm f, {
    LlmCancelToken? cancel,
    void Function(HtmlCard card)? onCard,
    void Function(PlotSpec spec)? onPlot,
    void Function(String title, String html)? onHtml,
    void Function(ReportToolArgs report)? onReport,
    void Function(ToolEvent event)? onToolEvent,
    void Function(ToolEvent event)? onToolEventDone,
    void Function(String? activity)? onActivity,
    List<int>? usageSink,
  }) async {
    final sys = [
      '你是一名严谨的中国高中阅卷老师，按评分回执批改整份试卷作答。',
      '只输出一个 JSON 对象，不要输出 Markdown 代码块标记或任何解释文字。JSON 结构：',
      '{"title": "试卷名称（从内容推断，如 数学周测）", "score": 总分数字, "fullScore": 满分数字, "rows": [{"no": "题号", "type": "单选/填空/解答", "full": 该题满分, "got": 该题得分, "reason": "失分原因（30字内）；满分写 —"}], "causes": [{"name": "错因名称", "lose": 扣分数字, "desc": "说明并指出对应题号"}], "advices": ["下一步建议，2~4条"]}',
      '规则：',
      '1. 逐题对照评分标准给分，解答题按步骤给分；',
      '2. rows 覆盖所有作答题目，got 不超过 full，满分题的 reason 写 —；',
      '3. causes 把同类错因合并，按扣分从高到低排列，最多 5 条，lose 合计不超过总失分；',
      '4. advices 要具体可执行，指出优先订正的题目及练习方式；',
      '5. 所有内容使用简体中文。',
      '6. 【上传异常处理，最高优先级】如果用户填写的作答或评分标准模糊、残缺、与试卷无关、明显是乱码或无法辨认，导致无法可靠批改，禁止编造分数、题号或错因。此时只输出这一个对象：{"error": "用一句话说明内容有什么问题，并请用户重新填写或重新上传清晰的作答与评分标准"}。error 字段非空时不要输出其他字段。只要内容可辨认就正常批改，不要用 error。',
      '7. 如提供试卷照片，请逐页识别图中的题目与手写作答，结合评分回执逐题给分；照片优先于文字作答。',
      '8. 【辅助呈现工具】你可以按需调用 render_card（示意图/公式卡/对照表）、render_plot（函数图像）、render_html（交互演示）来直观呈现共性错因或知识点；但无论是否调用工具，最终都必须输出上面的 JSON 整卷批改报告对象（这是主结果，不可省略，也不要用工具替代报告）。工具参数用真实换行，不要写成字面 \\n；不要在正文粘贴工具里的 HTML 或 JSON 参数。',
      '9. 【ShowReport 报告卡】输出 JSON 前一并调用 ShowReport 展示整卷报告卡（rows / causes / advices，与 JSON 一致）；rows 每题的 no 为题号（没有题号时在 reason 或 type 里附题目内容摘要）。',
    ].join('\n');
    final text =
        '【学生作答（按题号）】\n${f.answers.trim().isEmpty ? '（见试卷照片）' : f.answers.trim()}\n\n【评分回执 / 评分标准】\n${f.rubric.trim()}';
    dynamic content = text;
    if (f.pageImages.isNotEmpty) {
      final parts = <Map<String, dynamic>>[
        {'type': 'text', 'text': text},
      ];
      for (var i = 0; i < f.pageImages.length; i++) {
        parts.add({'type': 'text', 'text': '试卷第 ${i + 1} 页：'});
        parts.add({
          'type': 'image_url',
          'image_url': {'url': f.pageImages[i]},
        });
      }
      content = parts;
    }
    final raw = await _chatWithReportTools(
      s,
      [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': content},
      ],
      temperature: 0.2,
      model: f.pageImages.isNotEmpty && s.imageModel.isNotEmpty
          ? s.imageModel
          : s.llmModel,
      onCard: onCard,
      onPlot: onPlot,
      onHtml: onHtml,
      onReport: onReport,
      onToolEvent: onToolEvent,
      onToolEventDone: onToolEventDone,
      onActivity: onActivity,
      usageSink: usageSink,
      cancel: cancel,
    );
    final parsed = parseJsonLoose(raw);
    final rep = normalizeExamReport(parsed, '整卷批改报告');
    rep.fromLLM = true;
    return rep;
  }

  /* ---------- 讲题（流式，开放全套工具） ---------- */
  static Future<MockReply> tutor(
    Settings s,
    List<Map<String, dynamic>> contextParts,
    List<ChatMsg> chatMsgs,
    String text, {
    LlmCancelToken? cancel,
    void Function(String full)? onDelta,
    void Function(String full)? onReasoning,
    void Function(String title, String html)? onHtml,
    void Function(PlotSpec spec)? onPlot,
    void Function(HtmlCard card)? onCard,
    void Function(String question, List<String> options)? onAskUser,
    void Function(List<AskItem> items)? onAskItems,
    String Function(String arguments)? onMemory,
    void Function(ReportToolArgs report)? onReport,
    void Function(UploadRequest request)? onUploadRequest,
    void Function()? onDeveloperMode,
    void Function(ToolEvent event)? onToolEvent,
    void Function(String? activity)? onActivity,
    List<int>? usageSink,
  }) async {
    final sysLines = [
      '你是「拾学 AI」的讲题助教，正在和一名中国高中生一对一讲题。请基于下面的题目、作答与批改报告回答追问。',
      '要求：用中文；先给结论或直接回应问题，再分步解释；紧扣学生报告里的具体错因，不泛泛而谈；一次回答控制在 150~400 字，必要时分点；不要编造题目中没有的条件，不确定就说明；只输出讲解正文，不要输出标题或「老师：」前缀。',
      '【信息异常处理】如果下面的题目/作答/批改报告上下文缺失或无法辨认，直接说明缺少哪些信息、请用户补充或重新上传清晰的原题，禁止编造题目条件或作答内容。',
      '题目与作答可能以图片形式提供，请优先依据图片内容讲题，不要凭空猜测题目条件。',
      ...kToolContract,
    ];
    final prevSnap = _prevAiSnapshotForTutor(chatMsgs);
    if (prevSnap.isNotEmpty) {
      sysLines.add('\n【上一轮 AI 回复快照（可直接用 Show 再次展示 / Modify 修改）】\n$prevSnap');
    }
    final sys = sysLines.join('\n');
    final msgs = <Map<String, dynamic>>[
      {'role': 'system', 'content': sys},
      {'role': 'user', 'content': contextParts},
    ];
    final prior = chatMsgs
        .where((m) =>
            (m.text.isNotEmpty ||
                m.html.isNotEmpty ||
                m.cards.isNotEmpty ||
                m.askQuestion.trim().isNotEmpty ||
                m.plot != null) &&
            !m.pending &&
            !m.typing &&
            !m.error)
        .toList();
    final slice = prior.length > 12 ? prior.sublist(prior.length - 12) : prior;
    final useModel = s.llmModel;
    final keepReasoning =
        s.llmThinking && supportsThinking(s, useModel);
    for (final m in slice) {
      if (m.role == 'ai') {
        var content = m.text;
        if (m.askQuestion.trim().isNotEmpty) {
          final opts = m.askOptions
              .map((o) => o.trim())
              .where((o) => o.isNotEmpty)
              .toList();
          final qLine = opts.isEmpty
              ? '（已调用 ask_user 工具向用户提问：${m.askQuestion}）'
              : '（已调用 ask_user 工具向用户提问：${m.askQuestion}；可选项：${opts.join(' / ')}）';
          content = content.isEmpty ? qLine : '$content\n$qLine';
        }
        if (content.isEmpty && m.html.isNotEmpty) {
          content = '（已通过 render_html 工具展示 HTML 交互演示）';
        }
        if (m.cards.isNotEmpty) {
          final titles = m.cards
              .map((c) => c.title.trim())
              .where((t) => t.isNotEmpty)
              .toList();
          final cardLine = titles.isEmpty
              ? '（本条回复还通过 render_card 插入了 ${m.cards.length} 张网页卡片）'
              : '（本条回复还通过 render_card 插入了 ${m.cards.length} 张网页卡片：${titles.join('、')}）';
          content = content.isEmpty ? cardLine : '$content\n$cardLine';
        }
        if (content.isEmpty && m.plot != null) {
          content = '（已通过 render_plot 工具绘制函数图像）';
        }
        msgs.add({
          'role': 'assistant',
          'content': content,
          // 带 tools 的思考模式要求回传历史思考内容，否则接口可能报 400
          if (keepReasoning) 'reasoning_content': m.reasoning,
        });
      } else {
        msgs.add({'role': 'user', 'content': m.text});
      }
    }
    msgs.add({'role': 'user', 'content': text});
    return _chatWithTools(
      s,
      msgs,
      model: useModel,
      temperature: 0.4,
      keepReasoning: keepReasoning,
      onDelta: onDelta,
      onReasoning: onReasoning,
      onHtml: onHtml,
      onPlot: onPlot,
      onCard: onCard,
      onAskUser: onAskUser,
      onAskItems: onAskItems,
      onMemory: onMemory,
      onReport: onReport,
      onUploadRequest: onUploadRequest,
      onDeveloperMode: onDeveloperMode,
      onToolEvent: onToolEvent,
      onActivity: onActivity,
      usageSink: usageSink,
      cancel: cancel,
    );
  }

  static String _prevAiSnapshotForTutor(List<ChatMsg> chatMsgs) {
    for (var i = chatMsgs.length - 1; i >= 0; i--) {
      final m = chatMsgs[i];
      if (m.role != 'ai' || m.pending || m.typing || m.error) continue;
      final snap = buildPrevReplySnapshot(m);
      if (snap.isNotEmpty) return snap;
      return '';
    }
    return '';
  }

  static Future<SessionSummary> summary(
    Settings s,
    String context,
    List<ChatMsg> chatMsgs, {
    LlmCancelToken? cancel,
  }) async {
    const sys =
        '你是学习助手。根据批改报告和讲题对话，总结这次讲题会话。只输出一个 JSON 对象，不要代码块标记：{"solved":"本次解决了什么（40字内）","level":"掌握判断（40字内）","next":"下一步建议（40字内）"}';
    final transcript = chatMsgs
        .where((m) => m.text.isNotEmpty && !m.pending && !m.error)
        .map((m) => (m.role == 'ai' ? 'AI：' : '学生：') + m.text)
        .join('\n');
    final cut = transcript.length > 3000
        ? transcript.substring(transcript.length - 3000)
        : transcript;
    final user = '【批改报告】\n$context\n\n【讲题对话】\n$cut';
    final raw = await chat(
      s,
      [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': user},
      ],
      temperature: 0.3,
      stream: false,
      cancel: cancel,
    );
    return normalizeSummary(parseJsonLoose(raw));
  }

  /* ---------- 自主答疑（流式） ---------- */
  static Future<MockReply> ask(
    Settings s,
    List<ChatMsg> priorAll,
    String text,
    String img, {
    String docId = '',
    List<String> imgs = const <String>[],
    List<String> docIds = const <String>[],
    LlmCancelToken? cancel,
    void Function(String full)? onDelta,
    void Function(String full)? onReasoning,
    void Function(String title, String html)? onHtml,
    void Function(PlotSpec spec)? onPlot,
    void Function(HtmlCard card)? onCard,
    void Function(String question, List<String> options)? onAskUser,
    void Function(List<AskItem> items)? onAskItems,
    String Function(String arguments)? onMemory,
    void Function(ReportToolArgs report)? onReport,
    void Function(UploadRequest request)? onUploadRequest,
    void Function()? onDeveloperMode,
    void Function(ToolEvent event)? onToolEvent,
    void Function(String? activity)? onActivity,
    List<int>? usageSink,
  }) async {
    var sysLines = [
      '你是「拾学 AI」，面向中国高中生的学习答疑助手。',
      '回答要求：用中文；先给结论或关键步骤，再分步解释；条理清晰，适当分点；篇幅适中（一般 150~400 字）；不确定的内容不要编造。',
      ...kToolContract,
      '你可以读取用户上传的图片（题目照片、手写作答等），请先理解图片内容再回答。',
      '用户也可以上传学习文档（PDF、Word、PPT、Excel、文本等），文档的文字内容以及其中的图表、示意图（按原位置保留）会随消息提供给你；请先通读文档再回答，引用时指明对应的章节、页码或图表。不要向用户复述内部 file_id 或接口字段。',
      '【上传异常处理，最高优先级】如果用户上传的图片模糊、空白、拍错、与学习无关或无法辨认，禁止猜测、脑补或编造题目内容与答案，也不要描述不存在的内容。此时回复必须以标记 [INPUT_ERROR] 开头，后面紧跟一句话说明无法辨认的具体问题，并请用户重新上传清晰的图片（例如：[INPUT_ERROR] 这张图片较模糊，无法辨认题目，请重新拍摄并上传清晰的照片）。图片能辨认时正常作答，不要输出这个标记。',
    ];
    final prior = priorAll;
    final start = prior.length > 10 ? prior.length - 10 : 0;
    // 上一条 AI 回复快照：供本轮 Show / Modify 引用（再次展示或就地修改上一条内容）
    for (var i = prior.length - 1; i >= start; i--) {
      final m = prior[i];
      if (m.role != 'ai' || m.pending || m.typing || m.error) continue;
      final snap = buildPrevReplySnapshot(m);
      if (snap.isNotEmpty) {
        sysLines.add('\n【上一条 AI 回复快照（可直接用 Show 再次展示 / 用 Modify 就地修改）】\n$snap');
      }
      break;
    }
    final sys = sysLines.join('\n');
    final msgs = <Map<String, dynamic>>[
      {'role': 'system', 'content': sys},
    ];
    final allImgs = <String>[
      if (img.isNotEmpty) img,
      ...imgs.where((e) => e.isNotEmpty),
    ];
    final allDocIds = <String>[
      if (docId.trim().isNotEmpty) docId.trim(),
      ...docIds.map((e) => e.trim()).where((e) => e.isNotEmpty),
    ];
    var useModelForAsk = allImgs.isNotEmpty ? s.imageModel : s.llmModel;
    final hasDocInCtx =
        allDocIds.isNotEmpty ||
        prior.any((m) => m.role == 'user' && m.allDocIds.isNotEmpty);
    if (hasDocInCtx) {
      // 文档解析（Files API）目前仅 deepseek-flash 支持：
      // 官方接口下自动切换；自定义代理但模型名是 deepseek-chat/reasoner 时同样切换
      final isDs = s.llmBaseUrl.toLowerCase().contains('deepseek.com');
      final m = useModelForAsk.toLowerCase();
      if (!m.contains('flash') &&
          (isDs || m == 'deepseek-chat' || m == 'deepseek-reasoner')) {
        useModelForAsk = 'deepseek-flash';
      }
    }
    // 请求始终携带 tools（render_plot / render_html / ask_user），思考模式下历史必须回传 reasoning_content，否则接口报 400
    final keepReasoning = s.llmThinking && supportsThinking(s, useModelForAsk);
    for (var i = start; i < prior.length; i++) {
      final m = prior[i];
      // 失败的请求不是模型回答，跳过避免错误提示污染多轮上下文
      if (m.pending || m.typing || m.error) continue;
      if (m.role == 'ai') {
        if (m.text.isNotEmpty ||
            m.html.isNotEmpty ||
            m.cards.isNotEmpty ||
            m.askQuestion.trim().isNotEmpty ||
            m.plot != null) {
          var content = m.text;
          final q = m.askQuestion.trim();
          if (q.isNotEmpty) {
            final opts = m.askOptions
                .map((o) => o.trim())
                .where((o) => o.isNotEmpty)
                .toList();
            // 用中性的「工具调用记录」口吻回传历史，避免模型把「【向用户提问】」
            // 当成正文格式去模仿，从而只在正文写提问文字而不调用 ask_user。
            final qLine = opts.isEmpty
                ? '（已调用 ask_user 工具向用户提问：$q）'
                : '（已调用 ask_user 工具向用户提问：$q；可选项：${opts.join(' / ')}）';
            content = content.isEmpty ? qLine : '$content\n$qLine';
          }
          if (content.isEmpty && m.html.isNotEmpty) {
            content = '（已通过 render_html 工具展示 HTML 交互演示）';
          }
          if (m.cards.isNotEmpty) {
            final titles = m.cards
                .map((c) => c.title.trim())
                .where((t) => t.isNotEmpty)
                .toList();
            final cardLine = titles.isEmpty
                ? '（本条回复还通过 render_card 插入了 ${m.cards.length} 张网页卡片）'
                : '（本条回复还通过 render_card 插入了 ${m.cards.length} 张网页卡片：${titles.join('、')}）';
            content = content.isEmpty ? cardLine : '$content\n$cardLine';
          }
          if (content.isEmpty && m.plot != null) {
            content = '（已通过 render_plot 工具绘制函数图像）';
          }
          msgs.add({
            'role': 'assistant',
            'content': content,
            // 带 tools 的思考模式要求回传历史思考内容，否则接口可能报 400
            if (keepReasoning) 'reasoning_content': m.reasoning,
          });
        }
      } else {
        // 历史图片直接随消息发给当前模型，多模态模型可直接识别；
        // 文档以 file_id 块回传，保证多轮对话中模型始终能看到文档内容
        final useImg = m.allImages.isNotEmpty && i >= prior.length - 3;
        final mDocIds = m.allDocIds;
        final useDoc = mDocIds.isNotEmpty;
        if (useImg || useDoc) {
          final parts = <Map<String, dynamic>>[
            {
              'type': 'text',
              'text': m.text.isEmpty
                  ? (useDoc ? '请查看这份文档。' : '请看这张图片')
                  : m.text,
            },
            ...mDocIds.map((id) => {'type': 'file', 'file_id': id}),
            if (useImg)
              ...m.allImages.map(
                (url) => {
                  'type': 'image_url',
                  'image_url': {'url': url},
                },
              ),
          ];
          msgs.add({'role': 'user', 'content': parts});
        } else {
          msgs.add({
            'role': 'user',
            'content': m.text.isEmpty ? '（图片）' : m.text,
          });
        }
      }
    }
    dynamic userContent;
    if (allImgs.isNotEmpty || allDocIds.isNotEmpty) {
      userContent = [
        {
          'type': 'text',
          'text': text.isEmpty
              ? (allDocIds.isNotEmpty ? '请查看这份文档。' : '请查看这张图片。')
              : text,
        },
        ...allDocIds.map((id) => {'type': 'file', 'file_id': id}),
        ...allImgs.map(
          (url) => {
            'type': 'image_url',
            'image_url': {'url': url},
          },
        ),
      ];
    } else {
      userContent = text.isEmpty ? '你好' : text;
    }
    msgs.add({'role': 'user', 'content': userContent});
    return _chatWithTools(
      s,
      msgs,
      model: useModelForAsk,
      temperature: 0.5,
      keepReasoning: keepReasoning,
      onDelta: onDelta,
      onReasoning: onReasoning,
      onHtml: onHtml,
      onPlot: onPlot,
      onCard: onCard,
      onAskUser: onAskUser,
      onAskItems: onAskItems,
      onMemory: onMemory,
      onReport: onReport,
      onUploadRequest: onUploadRequest,
      onDeveloperMode: onDeveloperMode,
      onToolEvent: onToolEvent,
      onActivity: onActivity,
      usageSink: usageSink,
      cancel: cancel,
    );
  }

  /// 批改专用：带展示类工具（render_card / render_plot / render_html）的 JSON 报告请求。
  /// 与答疑不同，批改要求最终输出结构化 JSON 报告；工具仅用于辅助呈现（示意图、函数图像、交互演示），
  /// 模型可在一轮里先调用工具再输出 JSON 报告，本方法处理工具调用并把结果回传，直到拿到 JSON 正文。
  static Future<String> _chatWithReportTools(
    Settings s,
    List<Map<String, dynamic>> msgs, {
    required String model,
    double temperature = 0.2,
    void Function(HtmlCard card)? onCard,
    void Function(PlotSpec spec)? onPlot,
    void Function(String title, String html)? onHtml,
    void Function(ReportToolArgs report)? onReport,
    void Function(String? activity)? onActivity,
    void Function(ToolEvent event)? onToolEvent,
    void Function(ToolEvent event)? onToolEventDone,
    List<int>? usageSink,
    LlmCancelToken? cancel,
  }) async {
    final tools = const [
      renderPlotTool,
      renderHtmlTool,
      renderCardTool,
      showReportTool,
    ];
    var combined = '';
    for (var round = 0; round < 6; round++) {
      final calls = <ToolCallInfo>[];
      final reply = await chat(
        s,
        msgs,
        temperature: temperature,
        model: model,
        tools: tools,
        usageSink: usageSink,
        onToolCall: (name, arguments) {
          onActivity?.call(activityForTool(name));
        },
        onToolCallsComplete: (c) => calls.addAll(c),
        cancel: cancel,
      );
      for (final c in calls) {
        final n = canonToolName(c.name);
        if (n == 'ShowReport') {
          onToolEvent?.call(ToolEvent('ShowReport', c.arguments));
        }
      }
      final clean = reply.trim();
      if (clean.isNotEmpty) {
        combined = combined.isEmpty ? clean : '$combined\n$clean';
        return combined;
      }
      if (calls.isEmpty) return combined;
      // 本轮只调用了展示类工具：执行工具并把结果回传，让模型继续输出 JSON 报告
      msgs.add({
        'role': 'assistant',
        'content': '',
        'tool_calls': [
          for (final c in calls)
            {
              'id': c.id,
              'type': 'function',
              'function': {'name': c.name, 'arguments': c.arguments},
            },
        ],
      });
      for (final c in calls) {
        final name = canonToolName(c.name);
        var result = '工具已执行并展示。';
        switch (name) {
          case 'render_card':
            final a = CardToolArgs.parse(c.arguments);
            if (a.hasContent) {
              final card = HtmlCard(
                title: a.title.trim(),
                html: a.html.trim(),
                image: a.image.trim(),
                url: a.url.trim(),
                offset: combined.length,
              );
              onCard?.call(card);
              result = '卡片已插入。请继续输出规定的 JSON 批改报告对象。';
            } else {
              result = '卡片参数无效。请继续输出规定的 JSON 批改报告对象。';
            }
            break;
          case 'render_plot':
            final spec = PlotSpec.tryParse(c.arguments);
            if (spec != null) {
              onPlot?.call(spec);
              result = '函数图像已绘制。请继续输出规定的 JSON 批改报告对象。';
            }
            break;
          case 'render_html':
            final a = HtmlToolArgs.parse(c.arguments);
            if (a.html.trim().isNotEmpty) {
              onHtml?.call(a.title.trim(), a.html.trim());
              result = '交互演示已展示。请继续输出规定的 JSON 批改报告对象。';
            }
            break;
          case 'ShowReport':
            final parsed = ReportToolArgs.parse(c.arguments);
            if (parsed.count > 0) {
              onReport?.call(parsed);
              result =
                  '批改报告卡已展示（共 ${parsed.count} 题）。请直接输出规定的 JSON 批改报告对象，不要重复报告内容。';
            } else {
              result = '报告参数无效，未能展示。请重新调用 ShowReport 并给出分数、错因与题目信息。';
            }
            break;
        }
        onToolEventDone?.call(ToolEvent(name, c.arguments, result));
        msgs.add({
          'role': 'tool',
          'tool_call_id': c.id,
          'content': result,
        });
      }
      onActivity?.call('continue');
    }
    return combined;
  }

  /// 全套工具契约提示词（答疑 / 讲题 / 批改共用）
  static const List<String> kToolContract = [
      '【工具使用契约】你只能通过 function calling（tool_calls）调用工具。正文只写给学生看的自然语言：禁止在正文里手写任何「工具格式」的文字，例如「【向用户提问】……（选项：……）」「【函数图像】」「[PLOT]…[/PLOT]」、HTML 源码或 JSON 参数。这些文字不会被渲染成选项卡片、图像或网页卡片，只会原样显示在屏幕上；需要展示、绘图或提问时，必须发起对应的 tool_call。',
      '工具选择：展示类工具 render_plot 与 render_html 整条回复最多各用一次，两者不要互相替代；render_card 可在一条回复中穿插任意多张；ask_user 是唯一的提问渠道。',
      '【何时使用工具】主动丰富回答：凡是纯文字解释起来比较困难、抽象、需要空间想象或多步推演才能让学生真正明白的内容，不要硬堆文字，主动用工具来呈现。按内容选工具：1) 抽象概念、易混概念对照、结构/层级/流程/步骤、数据对比、几何位置关系等，用 render_card 画成示意图、对照表、流程图或公式卡；2) 动态变化、参数影响、过程推演、概率/轨迹/实验等需要学生动手试才能体会的，用 render_html 做成可交互演示；3) 函数、方程、不等式、导数与最值等函数图像，用 render_plot。一条回复里可以边讲边插多张卡片，文字讲清主干、卡片负责直观呈现。同时避免滥用：简单定义、事实性问答、一两句话能说清的直接用文字回答；不要把同一内容用多个工具重复堆砌；篇幅要服务于讲解，不为炫技而用工具。',
      '【运行自检】调用 render_card 或 render_html 提交 HTML 后，客户端会在隐藏的浏览器环境中真实运行一遍，并把「运行自检报告」（控制台 log/warn/error、脚本报错、页面可见文本开头、字面转义警告）作为工具结果回传给你。你必须看懂报告再继续：报告通过 → 按计划继续讲解或结束，不要重复已生成的卡片或演示；报告有脚本报错、页面内容异常（如出现字面 "\\n"、空白、undefined）→ 修正 HTML 后重新调用同一工具（render_html 重新提交完整新版本覆盖旧版；render_card 重新提交修正后的卡片，未通过自检的卡片不会插入正文），不要只在文字里说已修复。',
      '【render_plot 函数图像】讲解函数、方程、不等式、导数与单调性/极值、抛物线、根的分布、最值等问题，配图能帮助学生直观理解时，必须调用；纯代数运算或图像无助理解时不要调用。参数：title 为纯文本标题或函数式（可选）；latex 为标准 LaTeX 函数式，不要加 \$（建议提供）；curves 为曲线数组（最多 3 条，label 区分，如 y、f、g），每条 expr 只能用变量 x 及 + - * / ^ 与 sqrt() sin() cos() tan() abs() ln() log() exp()，乘法必须写乘号（如 2*x，不能写 2x），幂写作 x^2，不得出现 y=、中文、LaTeX 命令或省略号；xmin/xmax 必填且 xmin<xmax；ymin/ymax 可省略，客户端按曲线自动计算，给出时需 ymin<ymax；marks 为关键点（最多 8 个，label 简短如 "-1"、"顶点"、"O"，无标签写 ""）。自检：1) 先用 expr 自行计算零点、顶点、交点、极值点，再把准确坐标写入 marks，禁止编造；2) 视口应完整展示关键特征与曲线形状；3) latex 与 expr 必须描述同一条曲线。',
      '【render_html 交互演示】某个知识点用可交互的演示、动画或小实验能让学生更直观理解时（如拖动受力分析、动态几何变换、概率模拟、算法过程演示等），必须调用；单纯的函数图像用 render_plot，不要为同一问题同时输出图像与 HTML。参数：title 为 12 字以内的简短标题；html 为完整、自包含的单文件 HTML 源码（换行直接用真实换行，不要把换行写成字面 \\n 两个字符）：1) CSS 写在 <style> 内、JS 写在 <script> 内，不引用任何外链 CDN、图片或字体，图形用内联 SVG 或 Canvas 绘制；2) 响应式适配：包含 viewport 元信息，宽度自适应；默认按手机竖屏设计，但用户也可能在平板上横屏全屏查看——布局必须响应式，宽屏下依然完整可看（内容容器限制最大宽度并居中、多列可用 flex/grid 自适应换行、避免写死像素宽度或绝对定位硬拼版面，宽屏时不出现横向滚动、元素不挤压重叠、字号不会被拉得过大）；字号不小于 14px，按钮点击区域不小于 44px；3) 交互反馈直接显示在页面内，不使用 alert/confirm/prompt、localStorage 或外部跳转；4) 代码简洁、关键处写中文注释。调用前先用一两句话说明演示目的与操作方式，正文中不要粘贴 HTML 代码。客户端会自动在演示卡片提供「运行/全屏查看」与「收藏（星标）」按钮（对应工具定位 web_Application），演示页内不要自己写全屏或收藏按钮。',
      '【render_card 正文网页卡片】讲解中需要在某个位置嵌入视觉内容（图示、公式卡、概念对照、表格、小型互动等），或某段抽象内容用文字难以讲清时，主动调用本工具在当前位置插入一张小卡片直观呈现；卡片直接嵌在回复正文里，调用后可继续输出后续讲解文字。参数：内容支持三种形式（至少提供一种）：html（富文本 HTML 正文）、image（预览图 URL 或 data:image/... 数据地址，显示在卡片上方）、url（外部内容链接，生成可点击跳转的外部链接卡），也可组合。其中 html 为自包含单文件 HTML（CSS/JS 内联，不引用任何外链 CDN、图片或字体，字号不小于 12px；布局响应式——用户可能在平板横屏的宽正文列里查看，排版用弹性自适应、避免写死像素宽度，保证宽窄屏下都整齐可读；背景统一用冷白色 #F7F9FC、正文深色 #1F2937，内部色块可用白色 #FFFFFF）。html 里只写卡片正文内容，严禁再写标题或 h1/h2 大标题——标题由客户端通过 title 参数显示在卡片上方的标题栏里，会一直显示在卡片上面，重复写进 HTML 会出现两个标题。title 为 10 字内简短标题（务必填写，概括本卡片主题）。卡片尺寸不需要也不能由你指定：宽度自动铺满正文列，高度按页面内容的真实高度自适应（有上下限，超出后卡片内部滚动），所以请让内容自然排版、紧凑合理，不要写死 height:100vh / height:100% 或依赖固定视口高度，也不要留大量空白；换行直接用真实换行，不要把换行写成字面 \\n 两个字符。一条回复中可按讲解需要插入任意多张卡片，但不要用卡片替代正文，不要在正文粘贴 HTML 代码。注意：用户所说的「卡片」默认指 render_card 渲染的网页卡片；提问选项由 ask_user 生成，不要混为一谈。',
      '【ask_user 向用户提问】向用户提问并给出可点选项，是唯一的提问渠道，支持单选/多选、支持一次多个问题。以下情况必须调用：1) 题目信息缺失或无法辨认；2) 需要学生先计算或表达思路才能继续；3) 需要了解学生基础、薄弱点或学习偏好的选择。参数：优先用 questions 数组传 1~4 个问题，每项含 question、type（single=单选，multi=多选）与 options（2~5 个短选项）；只问一个问题也可直接传 question、type、options。选项尽量互斥简短，开放式无选项问题才留空 options（且只限单个自由作答题）。调用后立即结束本轮，不要替用户选择或继续作答；禁止把问题或选项写成正文文字。',
      '【四大工具总览】web_Application（render_html）创建网页演示，支持用户全屏查看与收藏；Card（render_card）卡片式内容输出，可提供预览图（image）、富文本（html）或外部内容链接（url）；Ask_user（ask_user）向用户提问（单选/多选、可多问题）；Memory 读取/编辑长期记忆。',
      '【Memory 记忆工具规范】记忆分两段：①「个人描述」由用户自己设定，描述用户是怎样的人，AI 只能阅读、严禁通过 Memory 工具修改；②「薄弱点信息」由 AI 通过 Memory 工具自行补充与维护。1) action=read 可在开始复习、推题或针对性讲解前读取（kind=weakness 读薄弱点、preference 读学习偏好、省略 kind 读全部），系统提示中已附带当前薄弱点信息快照（含条目 id）与个人描述；2) 当发现学生反复在某知识点出错、用户明确说出薄弱点或表达学习偏好（如“希望讲得简洁些”“喜欢用口诀”）时，用 action=add 记录（kind 选 weakness/preference，content 简明具体），已有条目用 action=update（按 id）更新而不是重复堆叠；3) 过时或已掌握的内容用 action=remove（按 id）删除；4) 不要把临时解题步骤写入记忆，不要在回复里暴露内部 id。可单独调用 Memory 后根据返回结果继续组织回答。',
      '工具调用后不要在正文重复工具里已包含的内容（不粘贴等价代码、JSON 或 [PLOT] 标记）。',
      '【Show / Modify 展示与修改】系统消息里会附带「上一条 AI 回复」快照（正文按 [段 n] 分段，卡片/函数图像/交互演示/批改报告/提问/上传请求按序号编号）。想再次展示、组合上一条回复里的内容（函数图像、交互演示、卡片、报告、长讲解）时调用 Show（params 留空即完整再展示一遍），不要重新书写；用户要求改动其中某一部分时调用 Modify（fields 给出要改的字段，其余保持不变），不要整条重写。修改卡片/交互演示要提交完整新 HTML，修改正文用 replace=append 追加或 text 整体替换。',
      '【AskForUpload 请求用户上传】缺少题目条件、学生作答、原卷/笔记照片或参考资料，需要用户补充上传文字/图片/文档时调用 AskForUpload（accept 选 text/image/doc），调用后立即结束本轮，不要编造缺少内容。',
      '【ShowReport 批改报告】批改学生作答时用 ShowReport 生成报告卡（分数或三档判定、错误位置标注 annotations、错因 errors、提分建议 tips，并给出题号 no 与题目内容 stem），不要在正文重复分数与错因。学生没有提供评分细则 / 参考答案时，不要自定满分和细分分数：在每道题里给 verdict（全对 / 半对 / 全错）并设 isEstimate=true，省略 score 与 fullScore（全对=思路与结果都正确；半对=思路正确但关键步骤或结果有错、只完成部分；全错=完全不会或整体错误）；提供了评分细则时才给 score 与 fullScore。学生作答正确、没有错误或扣分时，annotations、errors、weakPoints、tips 全部省略或传空数组 []，报告卡只保留判定/分数、评语与知识点，不要编造错误或硬凑建议，也不要在正文重复。多题批改在同一回复中多次调用 ShowReport（每题一次），客户端会合并成一张可切换题目的报告卡。',
      '【DeveloperMode 开发者模式开关】仅当用户在本条消息里明确要求「开启/关闭/切换开发者模式」「打开/关闭开发者选项」时才调用 DeveloperMode；客户端会弹出「开发者选项」开启/关闭确认框，由用户本人选择，调用后立即结束本轮。严禁因为用户提到开发者、调试、代码、toolcall、报错、日志或询问入口位置而调用，也严禁直接改变开关状态或在正文里声称已开启/已关闭。',
  ];

  /// 生成「上一条 AI 回复」快照，供模型调用 Show / Modify 时引用
  static String buildPrevReplySnapshot(ChatMsg m) {
    final buf = StringBuffer();
    final text = m.text.trim();
    if (text.isNotEmpty) {
      final paras = text
          .split(RegExp(r'\n\s*\n'))
          .where((p) => p.trim().isNotEmpty)
          .toList();
      buf.writeln('【正文】（${paras.length} 段）');
      for (var i = 0; i < paras.length; i++) {
        final p = paras[i].trim();
        final cut = p.length > 1200 ? '${p.substring(0, 1200)}…' : p;
        buf.writeln('[段 ${i + 1}] $cut');
      }
    }
    if (m.cards.isNotEmpty) {
      buf.writeln('【网页卡片】共 ${m.cards.length} 张');
      for (var i = 0; i < m.cards.length; i++) {
        final c = m.cards[i];
        final src = c.html.length > 4000
            ? '${c.html.substring(0, 4000)}…（已截断）'
            : c.html;
        buf.writeln(
          '卡片 ${i + 1}：标题「${c.title}」${c.image.isNotEmpty ? ' 预览图=有' : ''}${c.url.isNotEmpty ? ' 链接=${c.url}' : ''}',
        );
        if (src.trim().isNotEmpty) buf.writeln('  HTML：$src');
      }
    }
    if (m.plot != null && m.plot!.trim().isNotEmpty) {
      buf.writeln('【函数图像】有：${m.plot}');
    }
    if (m.html.trim().isNotEmpty) {
      final src = m.html.length > 4000
          ? '${m.html.substring(0, 4000)}…（已截断）'
          : m.html;
      buf.writeln('【交互演示】标题「${m.htmlTitle}」 HTML：$src');
    }
    if (m.reportTool != null) {
      buf.writeln(
        '【批改报告】已展示（可直接用 Show 再次展示，或 Modify 修正）：${jsonEncode(m.reportTool!.resolvedItems.map((e) => e.toJson()).toList())}',
      );
    }
    if (m.askQuestion.trim().isNotEmpty) {
      buf.writeln(
        '【向用户提问】${m.askQuestion}${m.askAnswer.isNotEmpty ? ' → 用户回答：${m.askAnswer}' : ''}',
      );
    }
    if (m.uploadRequest != null) {
      buf.writeln(
        '【上传请求】${m.uploadRequest!.title}${m.uploadAnswer.isNotEmpty ? ' → 用户提交：${m.uploadAnswer}' : '（用户尚未提交）'}',
      );
    }
    return buf.toString().trim();
  }

  /// 通用多轮工具对话引擎：承载 render_plot / render_html / render_card / ask_user / Memory
  /// 全套工具与运行自检、多轮续写。答疑、讲题、批改共用同一套管线。
  static Future<MockReply> _chatWithTools(
    Settings s,
    List<Map<String, dynamic>> msgs, {
    required String model,
    double temperature = 0.5,
    bool keepReasoning = false,
    void Function(String full)? onDelta,
    void Function(String full)? onReasoning,
    void Function(String title, String html)? onHtml,
    void Function(PlotSpec spec)? onPlot,
    void Function(HtmlCard card)? onCard,
    void Function(String question, List<String> options)? onAskUser,
    void Function(List<AskItem> items)? onAskItems,
    String Function(String arguments)? onMemory,
    void Function(ReportToolArgs report)? onReport,
    void Function(UploadRequest request)? onUploadRequest,
    /// 用户要求开启/关闭开发者模式时回调，由上层弹出开发者选项确认框
    void Function()? onDeveloperMode,
    /// LLM 工具（Show / Modify / AskForUpload / ShowReport）解析完成后回调，
    /// 由上层据此改写 / 新建消息（参数为工具名与原始参数）
    void Function(ToolEvent event)? onToolEvent,
    void Function(String? activity)? onActivity,
    List<int>? usageSink,
    LlmCancelToken? cancel,
  }) async {
    // 多轮工具调用：render_card 插入卡片后把工具结果回传给模型，让其继续输出后续正文；
    // render_plot / ask_user 等其他工具同样会回填工具结果；ask_user 按契约提问后结束本轮。
    // 卡片续轮设有总轮次上限，避免模型持续返回合法卡片时无限循环。
    final cards = <HtmlCard>[];
    // 自检 / 修复的保护计数：模型反复提交有问题的 HTML 时避免无限循环
    var cardRejects = 0;
    var htmlVerifyRounds = 0;
    var memoryRounds = 0;
    var cardRounds = 0;
    const kMaxCardRounds = 12;
    // 执行一次 Memory 工具调用并回传结果文本（混合轮 / 纯记忆轮共用）
    String execMemoryCall(ToolCallInfo c) {
      var res = '';
      try {
        res =
            onMemory?.call(c.arguments) ??
            jsonEncode({'ok': false, 'error': '记忆服务不可用'});
      } catch (e) {
        res = jsonEncode({'ok': false, 'error': '记忆操作异常：$e'});
      }
      onToolEvent?.call(ToolEvent('Memory', c.arguments, res));
      return res;
    }
    var combined = '';
    var reasoningAll = '';
    var reply = '';
    var lastToolArgs = <String, String>{};
    // 本轮中多次 ShowReport 的合并结果（单题 / 多题合并为一张报告卡）
    final reportItems = <ReportItem>[];
    ExamReport? reportExam;
    String reportNote = '';
    UploadRequest? lastUpload;
    while (true) {
      final roundBase = combined;
      final roundReasonBase = reasoningAll;
      final roundToolArgs = <String, String>{};
      var roundReason = '';
      var roundCalls = const <ToolCallInfo>[];
      // 流式阶段只更新「正在调用什么工具」的进度提示，不执行展示类副作用：
      // 此时参数可能还是半截 JSON，提前回调会重复展示，且请求失败时无法回滚。
      void handleToolCall(String rawName, String arguments) {
        final name = canonToolName(rawName);
        if (name.isEmpty) return;
        // 只记录本轮第一次流式回调时该工具的片段名（首个响应片段常只含 name，
        // 完整参数在后续片段才到齐）
        final prevArgs = roundToolArgs[name];
        if (prevArgs == null || arguments.length >= prevArgs.length) {
          roundToolArgs[name] = arguments;
        }
        // 卡片参数（HTML）流式写入期间还没有任何可展示内容，
        // 先告诉界面「正在生成卡片」，避免长时间像没有输出。
        // 未知工具（含服务端内置工具或后续新增工具）统一走 'tool' 占位提示。
        onActivity?.call(activityForTool(name));
      }

      // 一轮响应完整结束后，按最终完整参数执行一次展示类副作用
      void emitToolSideEffects(List<ToolCallInfo> calls) {
        for (final c in calls) {
          switch (canonToolName(c.name)) {
            case 'render_html':
              final parsed = HtmlToolArgs.parse(c.arguments);
              if (parsed.html.trim().isNotEmpty) {
                onHtml?.call(parsed.title, parsed.html);
              }
              break;
            case 'render_plot':
              final spec = PlotSpec.tryParse(c.arguments);
              if (spec != null) onPlot?.call(spec);
              break;
            case 'ask_user':
              final parsed = AskUserArgs.parse(c.arguments);
              final items = parsed.resolvedItems;
              if (items.isNotEmpty || parsed.options.isNotEmpty) {
                if (onAskItems != null) {
                  onAskItems(items);
                } else {
                  onAskUser?.call(parsed.question.trim(), parsed.options);
                }
              }
              break;
            case 'Show':
            case 'Modify':
              // Show / Modify 在主循环里统一处理（需要同时新建或改写上一条消息）
              break;
            case 'AskForUpload':
              final req = UploadRequest.parse(c.arguments);
              lastUpload = req;
              onUploadRequest?.call(req);
              break;
            case 'DeveloperMode':
              onDeveloperMode?.call();
              break;
            case 'ShowReport':
              final parsed = ReportToolArgs.parse(c.arguments);
              if (parsed.count > 0) {
                if (parsed.isExam) {
                  reportExam = parsed.exam;
                  reportItems
                    ..clear()
                    ..addAll(parsed.items);
                } else {
                  reportExam = null;
                  reportItems.addAll(parsed.resolvedItems);
                }
                if (parsed.note.trim().isNotEmpty) reportNote = parsed.note.trim();
                onReport?.call(parsed);
              }
              break;
          }
        }
      }

      try {
        reply = await chat(
          s,
          msgs,
          temperature: temperature,
          model: model,
          onDelta: (full) {
            onDelta?.call(roundBase.isEmpty ? full : '$roundBase\n\n$full');
          },
          onReasoning: (full) {
            roundReason = full;
            onReasoning?.call(
              roundReasonBase.isEmpty ? full : '$roundReasonBase\n\n$full',
            );
          },
          onToolCall: handleToolCall,
          onToolCallsComplete: (calls) {
            roundCalls = List<ToolCallInfo>.of(calls);
            emitToolSideEffects(roundCalls);
          },
          tools: const [
            renderPlotTool,
            renderHtmlTool,
            renderCardTool,
            askUserTool,
            memoryTool,
            showTool,
            modifyTool,
            askForUploadTool,
            showReportTool,
            developerModeTool,
          ],
          usageSink: usageSink,
          cancel: cancel,
        );
      } on LlmException catch (e) {
        // 已有卡片/演示结果后，确认轮模型只回了空内容：保留结果直接结束，不当作失败
        final hasResult =
            cards.isNotEmpty ||
            lastToolArgs.containsKey('render_html') ||
            lastToolArgs.containsKey('Show') ||
            lastToolArgs.containsKey('Modify') ||
            lastToolArgs.containsKey('ShowReport') ||
            reportItems.isNotEmpty ||
            lastUpload != null ||
            lastToolArgs.isNotEmpty;
        if (hasResult &&
            (e.message.contains('模型返回为空') ||
                e.message.contains('模型只输出了思考过程'))) {
          break;
        }
        rethrow;
      }
      final roundClean = PlotSpec.stripTags(reply).trim();
      if (roundClean.isNotEmpty) {
        combined = combined.isEmpty ? roundClean : '$combined\n\n$roundClean';
      }
      final rr = roundReason.trim();
      if (rr.isNotEmpty) {
        reasoningAll = reasoningAll.isEmpty ? rr : '$reasoningAll\n\n$rr';
      }
      // 合并历次工具参数：多轮续写时保留之前的 render_html / render_plot / ask_user；
      // 流式片段的完整参数以 onToolCallsComplete 的 roundCalls 为准
      if (roundCalls.isNotEmpty) {
        for (final c in roundCalls) {
          lastToolArgs[canonToolName(c.name)] = c.arguments;
        }
      }
      if (roundToolArgs.isNotEmpty) {
        lastToolArgs = {...lastToolArgs, ...roundToolArgs};
      }
      if (roundCalls.isEmpty) break;

      final normCalls = [
        for (final c in roundCalls)
          ToolCallInfo(c.id, canonToolName(c.name), c.arguments),
      ];
      final cardCalls = normCalls
          .where((c) => c.name == 'render_card')
          .toList();
      final htmlCalls = normCalls
          .where((c) => c.name == 'render_html')
          .toList();
      final memoryCalls = normCalls.where((c) => c.name == 'Memory').toList();
      // Show / Modify：改写上一条 AI 消息，不需要续写；AskForUpload / ShowReport
      // 已通过 onToolCallsComplete 展示，把结果回填后结束本轮（不续写）
      final llmViewCalls = [
        for (final c in normCalls)
          if (c.name == 'Show' || c.name == 'Modify') c,
      ];
      final endCalls = [
        for (final c in normCalls)
          if (c.name == 'AskForUpload' ||
              c.name == 'DeveloperMode' ||
              (c.name == 'ShowReport' &&
                  cardCalls.isEmpty &&
                  htmlCalls.isEmpty))
            c,
      ];
      final otherCalls = normCalls
          .where(
            (c) =>
                c.name != 'render_card' &&
                c.name != 'render_html' &&
                c.name != 'Memory' &&
                c.name != 'Show' &&
                c.name != 'Modify' &&
                c.name != 'AskForUpload' &&
                c.name != 'ShowReport' &&
                c.name != 'DeveloperMode',
          )
          .toList();

      // Memory 工具：执行读取/编辑并把结果回传给模型继续本轮回答（支持连续多步记忆操作）
      // 纯记忆轮：本轮只有 Memory 调用，执行后带着记忆结果继续下一轮。
      // 注意：若同一轮里还带有 Show / Modify / AskForUpload / ShowReport 等展示类调用，
      // 不能走这里——否则会在报告卡已展示后重新亮起「正在读取/更新记忆…」提示，
      // 并且丢掉这些调用（改由下方展示类分支一并回填）。
      if (memoryCalls.isNotEmpty &&
          otherCalls.isEmpty &&
          cardCalls.isEmpty &&
          htmlCalls.isEmpty &&
          llmViewCalls.isEmpty &&
          endCalls.isEmpty) {
        if (memoryRounds >= 12) break;
        memoryRounds++;
        onActivity?.call('memory');
        final memToolResults = <Map<String, dynamic>>[];
        for (final c in memoryCalls) {
          final res = execMemoryCall(c);
          memToolResults.add({
            'role': 'tool',
            'tool_call_id': c.id,
            'content': res,
          });
        }
        msgs.add({
          'role': 'assistant',
          'content': reply,
          if (keepReasoning && roundReason.trim().isNotEmpty)
            'reasoning_content': roundReason,
          'tool_calls': [
            for (final c in memoryCalls)
              {
                'id': c.id,
                'type': 'function',
                'function': {'name': c.name, 'arguments': c.arguments},
              },
          ],
        });
        msgs.addAll(memToolResults);
        onActivity?.call('continue');
        continue;
      }

      // Show / Modify / AskForUpload / ShowReport：展示内容已在 onToolCallsComplete 中同步生成
      // （多次 ShowReport 已合并进 reportItems），这里只负责回填工具结果并结束本轮，不再续写
      if (llmViewCalls.isNotEmpty || endCalls.isNotEmpty) {
        final handled = <ToolCallInfo>[];
        final results = <Map<String, dynamic>>[];
        // 同一轮里的 Memory 调用也要执行并回填，否则调用会从历史里丢失
        for (final c in memoryCalls) {
          handled.add(c);
          final res = execMemoryCall(c);
          results.add({'role': 'tool', 'tool_call_id': c.id, 'content': res});
        }
        for (final c in llmViewCalls) {
          handled.add(c);
          final msg = c.name == 'Show'
              ? '已展示（改写上一条 AI 消息），不要重复内容。'
              : '已修改上一条 AI 消息，不要重复内容。';
          results.add({'role': 'tool', 'tool_call_id': c.id, 'content': msg});
          onToolEvent?.call(ToolEvent(c.name, c.arguments, msg));
        }
        for (final c in endCalls) {
          handled.add(c);
          final msg = switch (c.name) {
            'AskForUpload' => '上传请求卡片已展示，已结束本轮，等待用户上传。',
            'DeveloperMode' =>
              '已弹出开发者选项确认框，等待用户在弹框中选择；不要替用户决定开关状态，也不要声称已开启或已关闭。',
            _ => '批改报告卡已展示。',
          };
          results.add({'role': 'tool', 'tool_call_id': c.id, 'content': msg});
          onToolEvent?.call(ToolEvent(c.name, c.arguments, msg));
        }
        msgs.add({
          'role': 'assistant',
          'content': reply,
          if (keepReasoning && roundReason.trim().isNotEmpty)
            'reasoning_content': roundReason,
          'tool_calls': [
            for (final c in handled)
              {
                'id': c.id,
                'type': 'function',
                'function': {'name': c.name, 'arguments': c.arguments},
              },
          ],
        });
        msgs.addAll(results);
        break;
      }

      // 本轮没有卡片/整页演示（仅 render_plot / ask_user 等）：展示类副作用已在
      // onToolCallsComplete 里执行，保持「一轮即出结果」直接结束。
      if (cardCalls.isEmpty && htmlCalls.isEmpty) break;

      final toolResults = <Map<String, dynamic>>[];
      final handledCalls = <ToolCallInfo>[];
      var stopAfterThisRound = false;

      if (cardCalls.isNotEmpty) {
        cardRounds++;
        // render_card：先在隐藏浏览器里无头运行自检，通过的卡片才插入正文；
        // 未通过的把控制台输出回传给模型，让它修正后重新提交（最多修正 2 次）。
        for (final c in cardCalls) {
          handledCalls.add(c);
          final args = CardToolArgs.parse(c.arguments);
          final htmlText = args.html.trim();
          if (!args.hasContent) {
            cardRejects++;
            toolResults.add({
              'role': 'tool',
              'tool_call_id': c.id,
              'content': '卡片未插入：请提供 html（富文本）、image（预览图）或 url（外部链接）中至少一种内容。',
            });
            continue;
          }
          if (htmlText.isEmpty) {
            // 纯预览图或纯外部链接卡片：无需无头自检，直接插入正文
            final card = HtmlCard(
              title: args.title.trim(),
              html: '',
              image: args.image.trim(),
              url: args.url.trim(),
              offset: combined.length,
            );
            cards.add(card);
            onCard?.call(card);
            toolResults.add({
              'role': 'tool',
              'tool_call_id': c.id,
              'content': '卡片已插入正文（预览图/外部链接形式）。请紧接卡片之后继续输出后续讲解，不要重复卡片中的内容。',
            });
            continue;
          }
          onActivity?.call('probe');
          var probe = await runHtmlProbe(htmlText);
          // 探测本身未能运行（超时、环境不支持）：跳过自检，不阻塞正常展示
          if (probe != null && !probe.ok) probe = null;
          if (probe != null && !probe.passed && cardRejects < 2) {
            cardRejects++;
            toolResults.add({
              'role': 'tool',
              'tool_call_id': c.id,
              'content':
                  '卡片未插入正文。${probe.describe()}\n请根据自检报告修正 HTML 后重新调用 render_card 提交修正版。',
            });
            continue;
          }
          final card = HtmlCard(
            title: args.title.trim(),
            html: htmlText,
            image: args.image.trim(),
            url: args.url.trim(),
            offset: combined.length,
          );
          cards.add(card);
          onCard?.call(card);
          if (probe != null && !probe.passed) stopAfterThisRound = true;
          toolResults.add({
            'role': 'tool',
            'tool_call_id': c.id,
            'content': probe == null
                ? '卡片已插入正文。请紧接卡片之后继续输出后续讲解，不要重复卡片中的内容。'
                : probe.passed
                ? '卡片已插入正文。${probe.describe()}\n请紧接卡片之后继续输出后续讲解，不要重复卡片中的内容。'
                : '卡片已插入正文（多次修正后自检仍报告问题，已按当前版本展示）。${probe.describe()}\n请直接继续讲解，不要再重复生成这张卡片。',
          });
        }
        // 卡片续轮达到上限后不再续轮，避免模型持续返回合法卡片导致无限循环
        if (cardRounds >= kMaxCardRounds) stopAfterThisRound = true;
      }

      if (htmlCalls.isNotEmpty && !stopAfterThisRound) {
        // render_html：整页交互演示。先无头运行自检，把控制台输出回传给模型，
        // 让它确认无误或修正后重新提交（最后一版生效）。
        final c = htmlCalls.first;
        handledCalls.add(c);
        final args = HtmlToolArgs.parse(c.arguments);
        final htmlText = args.html.trim();
        if (htmlText.isEmpty) {
          stopAfterThisRound = true;
        } else {
          onActivity?.call('probe');
          var probe = await runHtmlProbe(htmlText);
          // 探测本身未能运行（超时、环境不支持）：跳过自检，按原有行为直接结束
          if (probe != null && !probe.ok) probe = null;
          htmlVerifyRounds++;
          if (probe == null || htmlVerifyRounds > 4) {
            stopAfterThisRound = true;
          } else {
            toolResults.add({
              'role': 'tool',
              'tool_call_id': c.id,
              'content': probe.passed
                  ? '${probe.describe()}\n自检通过。请直接结束回复：不要再调用 render_html，也不要重复演示内容；如需补充，用一两句话说明即可。'
                  : '${probe.describe()}\n自检发现问题。请修正 HTML 后重新调用 render_html 提交完整的新版本（会覆盖上一版）；若确认无需修改，直接说明即可。',
            });
          }
        }
      }

      // 混合轮里的 Memory 调用：执行并回填结果，避免调用从历史里丢失
      for (final c in memoryCalls) {
        if (handledCalls.any((h) => h.id == c.id)) continue;
        handledCalls.add(c);
        final res = execMemoryCall(c);
        toolResults.add({'role': 'tool', 'tool_call_id': c.id, 'content': res});
      }
      // 混合轮里的 ShowReport（同轮还有卡片/演示，未进 endCalls）：报告卡已在
      // onToolCallsComplete 中展示过，这里补上工具结果，避免模型下一轮重复调用导致报告合并重复
      for (final c in normCalls.where((c) => c.name == 'ShowReport')) {
        if (handledCalls.any((h) => h.id == c.id)) continue;
        handledCalls.add(c);
        const msg = '批改报告卡已展示。';
        toolResults.add({'role': 'tool', 'tool_call_id': c.id, 'content': msg});
        onToolEvent?.call(ToolEvent(c.name, c.arguments, msg));
      }
      // 混合轮中的其它工具（如 render_plot）同样回填结果，保证 assistant.tool_calls
      // 与 tool 消息一一对应，模型能基于执行结果继续讲解；ask_user 按契约不回填。
      for (final c in otherCalls) {
        if (c.name == 'ask_user') continue;
        handledCalls.add(c);
        if (c.name == 'render_plot') {
          final spec = PlotSpec.tryParse(c.arguments);
          toolResults.add({
            'role': 'tool',
            'tool_call_id': c.id,
            'content': spec == null
                ? '函数图像参数无效，未能绘制。'
                : '函数图像已绘制。请紧接图像之后继续输出后续讲解。',
          });
        } else {
          toolResults.add({
            'role': 'tool',
            'tool_call_id': c.id,
            'content': '工具已执行。',
          });
        }
      }

      if (handledCalls.isNotEmpty && toolResults.isNotEmpty) {
        msgs.add({
          'role': 'assistant',
          'content': reply,
          if (keepReasoning && roundReason.trim().isNotEmpty)
            'reasoning_content': roundReason,
          'tool_calls': [
            for (final c in handledCalls)
              {
                'id': c.id,
                'type': 'function',
                'function': {'name': c.name, 'arguments': c.arguments},
              },
          ],
        });
        msgs.addAll(toolResults);
      }
      // ask_user 契约：提问后立即结束本轮，不替用户选择或继续作答
      if (otherCalls.any((c) => c.name == 'ask_user')) break;
      if (stopAfterThisRound) break;
      // 卡片 / 演示已展示，接下来等模型输出后续讲解：先给出续写占位
      onActivity?.call('continue');
      continue;
    }
    onActivity?.call(null);
    final toolArgsByName = lastToolArgs;
    final plotSpec =
        PlotSpec.tryParse(toolArgsByName['render_plot']) ??
        PlotSpec.extractFromReply(reply);
    var clean = combined;
    final htmlArgs = HtmlToolArgs.parse(toolArgsByName['render_html'] ?? '');
    final html = htmlArgs.html.trim();
    var askArgs = AskUserArgs.parse(toolArgsByName['ask_user'] ?? '');
    // 兜底：模型没有调用 ask_user，而是把「【向用户提问】…（选项：…）」写进了正文。
    // 识别出来后转成真正的提问卡片，并从正文里移除这段文字。
    if (askArgs.question.trim().isEmpty && askArgs.options.isEmpty) {
      final inline = AskUserArgs.extractFromText(clean);
      if (inline.ask.question.isNotEmpty) {
        clean = inline.text;
        askArgs = inline.ask;
      }
    }
    if (html.isNotEmpty && clean.isEmpty) {
      clean = '已在应用内生成 HTML 交互演示，点击卡片上的「运行」即可查看。';
    } else if (plotSpec != null && clean.isEmpty) {
      clean = '已为你绘制函数图像，点击卡片可全屏查看、拖动与缩放。';
    }
    final resolvedAskItems = askArgs.resolvedItems;
    final hasAsk = resolvedAskItems.isNotEmpty || askArgs.options.isNotEmpty;
    ReportToolArgs? reportResult;
    if (reportExam != null) {
      reportResult = ReportToolArgs(exam: reportExam, items: reportItems, note: reportNote);
    } else if (reportItems.isNotEmpty) {
      reportResult = ReportToolArgs(items: List<ReportItem>.of(reportItems), note: reportNote);
    }
    if (lastUpload != null) clean = '';
    // Show / Modify 回合的正文没有展示内容：沿用前面轮次累计的正文（若有）
    return MockReply(
      clean.isNotEmpty
          ? clean
          : (cards.isNotEmpty || hasAsk || plotSpec != null || reportResult != null || lastUpload != null ? '' : reply),
      plotSpec?.toStorageString(),
      html: html,
      htmlTitle: htmlArgs.title.trim(),
      cards: List<HtmlCard>.of(cards),
      askQuestion: resolvedAskItems.isNotEmpty
          ? resolvedAskItems.first.text
          : askArgs.question,
      askOptions: resolvedAskItems.isNotEmpty
          ? resolvedAskItems.first.options
          : askArgs.options,
      askItems: resolvedAskItems,
      report: reportResult,
      uploadRequest: lastUpload,
    );
  }

  /* ---------- 每日出题 ---------- */
  static Future<List<DailyQuestion>> daily(
    Settings s,
    List<String> weak,
    List<DailyQuestion> pool, {
    LlmCancelToken? cancel,
  }) async {
    final weakTxt = weak.isNotEmpty ? weak.join('、') : '暂无明显薄弱点，请覆盖数学主要模块';
    const sys =
        '你是高三老师，根据学生薄弱点挑选练习题。只输出一个 JSON 数组，不要任何解释文字或代码块标记。格式：[{"subject":"学科","kp":"知识点","stem":"完整题干","level":"★★★☆☆","time":"6 分钟","reason":"推荐理由（20字内）","answer":"参考答案","analysis":"简短解析"}]。answer 与 analysis 必填，供学生做完折叠自查。';
    final refs = pool.take(3).map((q) => q.stem).join('\n');
    final user =
        '薄弱知识点：$weakTxt\n请推荐 3 道题，优先覆盖薄弱点，基础与提升搭配。参考已练题（避免重复出题）：\n$refs';
    final raw = await chat(
      s,
      [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': user},
      ],
      temperature: 0.7,
      stream: false,
      cancel: cancel,
    );
    return normalizeDailyList(parseJsonLoose(raw));
  }

}

/// 一轮响应结束后汇总的工具调用（用于把工具结果回传给模型、继续多轮输出）
class ToolCallInfo {
  final String id;
  final String name;
  final String arguments;
  const ToolCallInfo(this.id, this.name, this.arguments);
}

class _ToolCallDelta {
  final int index;
  final String name;
  final String arguments;
  final String id;
  const _ToolCallDelta(this.index, this.name, this.arguments, {this.id = ''});
}

class _ToolCallBuffer {
  String id = '';
  String name = '';
  final StringBuffer args = StringBuffer();
}
