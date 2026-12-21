import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'engine.dart';
import 'models.dart';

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

/// 网络请求取消令牌：取消时关闭底层 http.Client，立刻中断在途请求
class LlmCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void onCancel(void Function() fn) {
    if (_cancelled) {
      try {
        fn();
      } catch (_) {}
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
      } catch (_) {}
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

/* OpenAI 兼容 / Dify Workflow 客户端 */
class Llm {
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
      (_statusMap[status] ?? 'HTTP $status') + (detail.isNotEmpty ? '：$detail' : ''),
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
            .map((p) => p is Map && p['text'] != null ? p['text'].toString() : '')
            .join();
      }
    } catch (_) {}
    return null;
  }

  /// 开发者选项开启后，网络层把每次请求/响应（已脱敏）回传到这里
  static void Function(LlmLog)? debugSink;
  static int _logSeq = 0;

  static String _redact(String s) {
    var out = s;
    // JSON 字段中的 key / token / secret 值统一打码
    out = out.replaceAllMapped(
      RegExp(r'("[^"]*(?:key|token|secret|authorization)[^"]*"\s*:\s*)"[^"]*"', caseSensitive: false),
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
    if (url.contains('/workflows')) return 'Dify 工作流';
    if (url.contains('/chat/completions')) return '对话请求';
    return '接口请求';
  }

  static void _emit(LlmLog log) {
    final fn = debugSink;
    if (fn == null) return;
    try {
      fn(log);
    } catch (_) {}
  }

  static LlmLog _newLog(String method, String url, Map<String, String>? headers, String? body) {
    final now = DateTime.now();
    final hs = <String>[];
    headers?.forEach((k, v) {
      hs.add('$k: ${k.toLowerCase() == 'authorization' ? 'Bearer ***' : _redact(v)}');
    });
    if (method == 'POST' && !hs.any((l) => l.toLowerCase().startsWith('content-type:'))) {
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
        resp = await client
            .get(uri, headers: reqHeaders)
            .timeout(Duration(seconds: timeout));
      } else {
        reqHeaders['content-type'] = 'application/json; charset=utf-8';
        resp = await client
            .post(uri, headers: reqHeaders, body: utf8.encode(body ?? ''))
            .timeout(Duration(seconds: timeout));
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
      if (cancel?.isCancelled == true) throw LlmException('已取消', cancelled: true);
      throw LlmException('请求超时', retryable: true);
    } on http.ClientException {
      log.error = cancel?.isCancelled == true ? '已取消' : '网络请求失败';
      if (cancel?.isCancelled == true) throw LlmException('已取消', cancelled: true);
      throw LlmException('网络请求失败（请检查网络、接口地址或跨域限制）', retryable: true);
    } on FormatException {
      log.error = '接口地址格式不正确';
      throw LlmException('接口地址格式不正确');
    } catch (e) {
      log.error = cancel?.isCancelled == true ? '已取消' : e.toString();
      if (cancel?.isCancelled == true) throw LlmException('已取消', cancelled: true);
      if (e is LlmException) rethrow;
      throw LlmException('网络请求失败：$e', retryable: true);
    } finally {
      log.ms = DateTime.now().difference(started).inMilliseconds;
      _emit(log);
      try {
        client.close();
      } catch (_) {}
    }
  }

  /// 流式请求（SSE）：逐块解析 choices[0].delta.content，累积后通过 [onDelta] 回调。
  /// 若服务端忽略 stream 参数直接返回整段 JSON，会自动兼容解析。
  static Future<String> _streamChat(
    Settings s,
    Map<String, dynamic> payload,
    int timeout,
    void Function(String full)? onDelta,
    LlmCancelToken? cancel,
  ) async {
    final started = DateTime.now();
    final url = '${s.llmUrl}/chat/completions';
    final log = _newLog(
      'POST',
      url,
      {
        'accept': 'text/event-stream, application/json',
        'authorization': 'Bearer ${s.llmKey.trim()}',
        'content-type': 'application/json; charset=utf-8',
      },
      jsonEncode(payload),
    );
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
      final resp = await client.send(req).timeout(Duration(seconds: timeout));
      log.status = resp.statusCode;
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final body = await resp.stream
            .bytesToString()
            .timeout(const Duration(seconds: 20));
        rawAll.write(body);
        throw _statusError(resp.statusCode, body);
      }
      final acc = StringBuffer();
      final rawFallback = StringBuffer();
      final lines = resp.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(Duration(seconds: timeout));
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
          final c = _extractContent(j);
          if (c != null && c.isNotEmpty) {
            acc.write(c);
            onDelta?.call(acc.toString());
          }
        } else if (!t.startsWith(':') && !t.startsWith('event:')) {
          rawFallback.write(line);
        }
      }
      if (acc.isNotEmpty) {
        log.ok = true;
        return acc.toString().trim();
      }
      // 兼容：部分服务端忽略 stream:true，直接返回一整段 JSON
      if (rawFallback.toString().trim().isNotEmpty) {
        try {
          final j = jsonDecode(rawFallback.toString());
          if (j is Map && j['error'] != null) {
            throw LlmException('模型返回错误：${_detailOf(j['error'])}');
          }
          final c = _extractContent(j);
          if (c != null) {
            log.ok = true;
            return c.trim();
          }
        } on LlmException {
          rethrow;
        } catch (_) {}
      }
      throw LlmException('模型返回为空');
    } on LlmException catch (e) {
      log.error = e.message;
      if (cancel?.isCancelled == true) throw LlmException('已取消', cancelled: true);
      rethrow;
    } on TimeoutException {
      log.error = cancel?.isCancelled == true ? '已取消' : '请求超时';
      if (cancel?.isCancelled == true) throw LlmException('已取消', cancelled: true);
      throw LlmException('请求超时', retryable: true);
    } on http.ClientException {
      log.error = cancel?.isCancelled == true ? '已取消' : '网络请求失败';
      if (cancel?.isCancelled == true) throw LlmException('已取消', cancelled: true);
      throw LlmException('网络请求失败（请检查网络、接口地址或跨域限制）', retryable: true);
    } on FormatException {
      log.error = '接口地址格式不正确';
      throw LlmException('接口地址格式不正确');
    } catch (e) {
      log.error = cancel?.isCancelled == true ? '已取消' : e.toString();
      if (cancel?.isCancelled == true) throw LlmException('已取消', cancelled: true);
      if (e is LlmException) rethrow;
      throw LlmException('网络请求失败：$e', retryable: true);
    } finally {
      log.response = _redact(rawAll.toString());
      log.ms = DateTime.now().difference(started).inMilliseconds;
      _emit(log);
      try {
        client.close();
      } catch (_) {}
    }
  }

  /// 规范化对话消息，避免 API 报「assistant message must follow a user message」。
  /// - 开头的 assistant（欢迎语）丢弃，直到遇到第一条 user；
  /// - 连续 assistant 合并为一条，保证 assistant 严格跟在 user 后；
  /// - system 提前到最前，保留其后的相对顺序。
  static List<Map<String, dynamic>> _normalizeMessages(
      List<Map<String, dynamic>> messages) {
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
    var hasUser = false;
    for (final m in rest) {
      if (m['role'] == 'user') {
        hasUser = true;
        out.add(m);
        continue;
      }
      // assistant：必须已有 user 在前
      if (!hasUser) continue;
      final last = out.last;
      if (last['role'] == 'assistant') {
        final merged = Map<String, dynamic>.of(last);
        merged['content'] = '${last['content'] ?? ''}\n\n${m['content'] ?? ''}';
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
    int maxTokens = 2048,
    int timeout = 90,
    bool stream = true,
    void Function(String full)? onDelta,
    LlmCancelToken? cancel,
  }) async {
    if (s.llmBaseUrl.trim().isEmpty || s.llmKey.trim().isEmpty) {
      throw LlmException('请先在设置中填写 API Key、Base URL 与模型');
    }
    final useModel = (model ?? s.llmModel).trim();
    if (useModel.isEmpty) throw LlmException('请在设置中填写模型名称');
    final payload = {
      'model': useModel,
      'messages': _normalizeMessages(messages),
      'temperature': temperature,
      'max_tokens': maxTokens,
      'stream': stream,
      if (s.llmWebSearch)
        'tools': [
          {'type': 'deepseek_web_search'},
          {'type': 'deepseek_read_url'},
        ],
    };
    var gotDelta = false;
    void handleDelta(String full) {
      gotDelta = true;
      onDelta?.call(full);
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      if (cancel?.isCancelled == true) throw LlmException('已取消', cancelled: true);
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
          final content = _extractContent(json);
          if (content == null) {
            throw LlmException('模型返回格式异常（缺少 choices[0].message.content）');
          }
          return content.toString().trim();
        }
        return await _streamChat(s, payload, timeout, handleDelta, cancel);
      } on LlmException catch (e) {
        if (e.cancelled) rethrow;
        final canRetry = e.retryable &&
            !gotDelta &&
            attempt == 0 &&
            cancel?.isCancelled != true;
        if (!canRetry) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }
    throw LlmException('请求失败');
  }

  static Future<List<String>> fetchModels(Settings s,
      {LlmCancelToken? cancel}) async {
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
  }) async {
    final q = f.question.trim();
    final a = f.answer.trim();
    final rubric = f.rubric.trim();
    final hasRubric = rubric.isNotEmpty;
    final hasImg = f.qImg.isNotEmpty || f.aImg.isNotEmpty;
    final sys = [
      '你是一名严谨的中国高中阅卷老师，负责批改学生的单题作答。',
      '只输出一个 JSON 对象，不要输出 Markdown 代码块标记或任何解释文字。JSON 结构：',
      '{"score": 数字, "fullScore": 数字, "isEstimate": 布尔, "comment": "总评（80~160字，先肯定做对的部分，再指出核心问题）", "knowledge": ["考查知识点，2~4个"], "weakPoints": ["本次作答暴露的薄弱知识点，只填学生做错步骤相关的；全对时为空数组，最多2个"], "errors": [{"title": "错因标题（15字内）", "detail": "具体说明：错在哪一步、为什么错、正确做法（60~120字）"}], "tips": ["可操作的提分建议，2~3条"]}',
      '评分规则：',
      '1. 提供了「评分细则 / 参考答案」时，严格按细则分步给分，fullScore 取细则满分，isEstimate 设为 false；',
      '2. 未提供细则时，按该题常见高考满分标准（如 12 分、15 分）自行设定 fullScore 并评分，isEstimate 设为 true；',
      '3. 学生作答为空或完全错误时 score 可为 0；score 不超过 fullScore，可为 0.5 的倍数；',
      '4. errors 必须针对这份作答里的具体错误，不要使用空泛套话；若几乎全对，给 1 条「细节提醒」；',
      '5. 如果提供了题目或作答题图片，请先识别图片中的印刷文字与手写步骤再做批改；看不清的内容在 comment 中说明；',
      '6. 所有内容使用简体中文。',
      '7. 【上传异常处理，最高优先级】如果上传的图片模糊、空白、拍错、与题目无关、严重反光或截断，或者文字内容与学习题目完全无关，导致你无法可靠辨认出题目和作答，禁止编造分数、知识点、错因或任何批改结论。此时只输出下面这一个对象：{"error": "用一句话具体说明哪里看不清/内容有什么问题，并请用户重新上传清晰的题目与作答照片"}。error 字段非空时不要输出其他字段。只要能辨认出题目和作答，就正常按上面的 JSON 结构批改，不要用 error。',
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
        parts.add({'type': 'image_url', 'image_url': {'url': f.qImg}});
      }
      if (f.aImg.isNotEmpty) {
        parts.add({'type': 'image_url', 'image_url': {'url': f.aImg}});
      }
      content = parts;
    }
    final raw = await chat(
      s,
      [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': content},
      ],
      maxTokens: 2400,
      temperature: 0.2,
      model: hasImg ? s.imageModel : null,
      cancel: cancel,
    );
    final parsed = parseJsonLoose(raw);
    final rep = normalizeReport(parsed);
    rep.isEstimate = !hasRubric;
    rep.fromLLM = true;
    // 相似题不随批改生成，改由报告页底部「举一反三」按钮点击后再生成
    rep.similar = [];
    if (rep.errors.isEmpty) {
      rep.errors = [
        ReportError(title: '细节提醒', detail: '整体思路正确，注意书写规范与关键步骤的依据说明。')
      ];
    }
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
        parts.add({'type': 'image_url', 'image_url': {'url': f.qImg}});
      }
      if (f.aImg.isNotEmpty) {
        parts.add({'type': 'text', 'text': '学生作答照片：'});
        parts.add({'type': 'image_url', 'image_url': {'url': f.aImg}});
      }
      content = parts;
    }
    final raw = await chat(
      s,
      [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': content},
      ],
      maxTokens: 1400,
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
  static Future<ExamReport> exam(Settings s, ExamForm f,
      {LlmCancelToken? cancel}) async {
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
          'image_url': {'url': f.pageImages[i]}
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
      maxTokens: 3200,
      temperature: 0.2,
      model: f.pageImages.isNotEmpty ? s.imageModel : null,
      cancel: cancel,
    );
    final parsed = parseJsonLoose(raw);
    final rep = normalizeExamReport(parsed, '整卷批改报告');
    rep.fromLLM = true;
    return rep;
  }

  /* ---------- 讲题（流式） ---------- */
  static Future<String> tutor(
    Settings s,
    List<Map<String, dynamic>> contextParts,
    List<ChatMsg> chatMsgs,
    String text, {
    LlmCancelToken? cancel,
    void Function(String full)? onDelta,
  }) async {
    final sys = [
      '你是「拾学 AI」的讲题助教，正在和一名中国高中生一对一讲题。请基于下面的题目、作答与批改报告回答追问。',
      '要求：用中文；先给结论或直接回应问题，再分步解释；紧扣学生报告里的具体错因，不泛泛而谈；一次回答控制在 150~400 字，必要时分点；不要编造题目中没有的条件，不确定就说明；只输出讲解正文，不要输出标题或「老师：」前缀。',
      '【信息异常处理】如果下面的题目/作答/批改报告上下文缺失或无法辨认，直接说明缺少哪些信息、请用户补充或重新上传清晰的原题，禁止编造题目条件或作答内容。',
      '题目与作答可能以图片形式提供，请优先依据图片内容讲题，不要凭空猜测题目条件。',
    ].join('\n');
    final msgs = <Map<String, dynamic>>[
      {'role': 'system', 'content': sys},
      {'role': 'user', 'content': contextParts},
    ];
    final prior = chatMsgs
        .where((m) => m.text.isNotEmpty && !m.pending && !m.typing)
        .toList();
    final slice =
        prior.length > 12 ? prior.sublist(prior.length - 12) : prior;
    for (final m in slice) {
      msgs.add(
          {'role': m.role == 'ai' ? 'assistant' : 'user', 'content': m.text});
    }
    msgs.add({'role': 'user', 'content': text});
    return Llm.chat(s, msgs,
        maxTokens: 1400,
        temperature: 0.4,
        onDelta: onDelta,
        cancel: cancel);
  }

  static Future<SessionSummary> summary(
      Settings s, String context, List<ChatMsg> chatMsgs,
      {LlmCancelToken? cancel}) async {
    const sys =
        '你是学习助手。根据批改报告和讲题对话，总结这次讲题会话。只输出一个 JSON 对象，不要代码块标记：{"solved":"本次解决了什么（40字内）","level":"掌握判断（40字内）","next":"下一步建议（40字内）"}';
    final transcript = chatMsgs
        .where((m) => m.text.isNotEmpty && !m.pending)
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
      maxTokens: 500,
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
    LlmCancelToken? cancel,
    void Function(String full)? onDelta,
  }) async {
    final sys = [
      '你是「拾学 AI」，面向中国高中生的学习答疑助手。',
      '要求：用中文回答；先给结论或答案，再分步解释；条理清晰，适当分点；篇幅适中（一般 150~400 字）；不要编造不确定的事实。',
      '如果需要画函数图像，可以在回答最后另起一行输出 [PLOT:quad]（对应 y=x²−2x−3）或 [PLOT:cubic]（对应 y=x³−3x²）来附带示意图；其他情况不要输出这个标记。',
      '你可以读取用户上传的图片（题目照片、手写作答等），请先理解图片内容再回答。',
      '【上传异常处理，最高优先级】如果用户上传的图片模糊、空白、拍错、与学习无关或无法辨认，禁止猜测、脑补或编造题目内容与答案，也不要描述不存在的内容。此时回复必须以标记 [INPUT_ERROR] 开头，后面紧跟一句话说明无法辨认的具体问题，并请用户重新上传清晰的图片（例如：[INPUT_ERROR] 这张图片较模糊，无法辨认题目，请重新拍摄并上传清晰的照片）。图片能辨认时正常作答，不要输出这个标记。',
    ].join('\n');
    final msgs = <Map<String, dynamic>>[
      {'role': 'system', 'content': sys},
    ];
    final prior = priorAll.length >= 2
        ? priorAll.sublist(0, priorAll.length - 2)
        : <ChatMsg>[];
    final start = prior.length > 10 ? prior.length - 10 : 0;
    for (var i = start; i < prior.length; i++) {
      final m = prior[i];
      if (m.pending || m.typing) continue;
      if (m.role == 'ai') {
        if (m.text.isNotEmpty) {
          msgs.add({'role': 'assistant', 'content': m.text});
        }
      } else {
        // 历史图片直接随消息发给当前模型，多模态模型可直接识别
        final useImg = m.image.isNotEmpty && i >= prior.length - 3;
        if (useImg) {
          msgs.add({
            'role': 'user',
            'content': [
              {
                'type': 'text',
                'text': m.text.isEmpty ? '请看这张图片' : m.text
              },
              {
                'type': 'image_url',
                'image_url': {'url': m.image}
              },
            ],
          });
        } else {
          msgs.add({
            'role': 'user',
            'content': m.text.isEmpty ? '（图片）' : m.text
          });
        }
      }
    }
    dynamic userContent;
    if (img.isNotEmpty) {
      userContent = [
        {'type': 'text', 'text': text.isEmpty ? '请查看这张图片。' : text},
        {
          'type': 'image_url',
          'image_url': {'url': img}
        },
      ];
    } else {
      userContent = text.isEmpty ? '你好' : text;
    }
    msgs.add({'role': 'user', 'content': userContent});
    final reply = await chat(
      s,
      msgs,
      maxTokens: 1600,
      temperature: 0.5,
      model: img.isNotEmpty ? s.imageModel : null,
      onDelta: onDelta,
      cancel: cancel,
    );
    String? plot;
    final m = RegExp(r'\[PLOT:\s*(quad|cubic)\s*\]', caseSensitive: false)
        .firstMatch(reply);
    if (m != null) plot = m.group(1)!.toLowerCase();
    final clean = reply
        .replaceAll(
            RegExp(r'\[PLOT:\s*(quad|cubic)\s*\]', caseSensitive: false), '')
        .trim();
    return MockReply(clean.isEmpty ? reply : clean, plot);
  }

  /* ---------- 每日出题 ---------- */
  static Future<List<DailyQuestion>> daily(
      Settings s, List<String> weak, List<DailyQuestion> pool,
      {LlmCancelToken? cancel}) async {
    final weakTxt =
        weak.isNotEmpty ? weak.join('、') : '暂无明显薄弱点，请覆盖数学主要模块';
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
      maxTokens: 1200,
      temperature: 0.7,
      stream: false,
      cancel: cancel,
    );
    return normalizeDailyList(parseJsonLoose(raw));
  }

  /* ---------- Dify Workflow（单题批改，仅文字） ---------- */
  static Future<SingleReport> dify(Settings s, SingleForm f,
      {LlmCancelToken? cancel}) async {
    if (f.qImg.isNotEmpty || f.aImg.isNotEmpty) {
      throw LlmException('Dify 工作流不支持图片，请切换到大模型 API，或移除照片后重试');
    }
    final base = s.difyUrl;
    final res = await _send(
      'POST',
      '$base/workflows/run',
      headers: {'authorization': 'Bearer ${s.workflowKey.trim()}'},
      body: jsonEncode({
        'inputs': {
          'question': f.question,
          'answer': f.answer,
          'rubric': f.rubric,
        },
        'response_mode': 'blocking',
        'user': 'shixue-mvp',
      }),
      timeout: 90,
      cancel: cancel,
    );
    final status = res['status'] as int;
    final body = res['body'] as String;
    if (status < 200 || status >= 300) throw _statusError(status, body);
    dynamic json;
    try {
      json = jsonDecode(body);
    } catch (_) {
      throw LlmException('Dify 返回内容不是 JSON');
    }
    final outputs =
        (json is Map && json['data'] is Map && json['data']['outputs'] is Map)
            ? Map<String, dynamic>.from(json['data']['outputs'])
            : <String, dynamic>{};
    dynamic parsed = outputs['result'];
    if (parsed is String) parsed = parseJsonLoose(parsed);
    if (parsed is! Map) parsed = outputs;
    return normalizeReport(parsed);
  }
}
