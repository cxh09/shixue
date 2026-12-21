import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'models.dart';
import 'state.dart';
import 'theme.dart';
import 'widgets.dart';

/* ============================================================
 * 开发者选项：关于软件、请求日志、长按 AI 消息调试、性能浮层
 * 所有网络日志在采集时已对 API Key / Token 打码
 * ============================================================ */

/* ---------------- 响应数据内容整合（展示层聚合，不改动原始日志） ---------------- */

/// 把 SSE 流式响应 / 单段 JSON 解析聚合后的结果。
class IntegratedResponse {
  /// 拼接后的回答正文（choices[].delta.content / message.content / text）
  final String answer;

  /// 拼接后的思考过程（deepseek / qwen 等推理模型的 reasoning_content）
  final String reasoning;

  /// 响应中携带的错误信息
  final String error;

  /// 参与整合的数据块数量
  final int chunks;

  const IntegratedResponse({
    this.answer = '',
    this.reasoning = '',
    this.error = '',
    this.chunks = 0,
  });

  bool get hasContent =>
      answer.trim().isNotEmpty ||
      reasoning.trim().isNotEmpty ||
      error.trim().isNotEmpty;

  /// 便于复制的整段文本，按「思考过程 / 回答内容 / 错误」分段。
  String get fullText {
    final buf = StringBuffer();
    if (reasoning.trim().isNotEmpty) {
      buf.writeln('【思考过程】');
      buf.writeln(reasoning.trim());
      buf.writeln();
    }
    if (answer.trim().isNotEmpty) {
      buf.writeln('【回答内容】');
      buf.writeln(answer.trim());
    }
    if (error.isNotEmpty) {
      if (buf.isNotEmpty) buf.writeln();
      buf.writeln('【错误】');
      buf.writeln(error);
    }
    return buf.toString().trim();
  }
}

String _piecesToText(dynamic v) {
  if (v == null) return '';
  if (v is String) return v;
  if (v is List) {
    final buf = StringBuffer();
    for (final p in v) {
      if (p is String) {
        buf.write(p);
      } else if (p is Map && p['text'] != null) {
        buf.write(p['text'].toString());
      }
    }
    return buf.toString();
  }
  return v.toString();
}

/// 把 [raw]（SSE 逐行 `data:` 块，或一整段 JSON）整合成完整内容。
/// 该函数只做展示层聚合，原始日志 [LlmLog.response] 不会被修改。
IntegratedResponse integrateResponseText(String raw) {
  final answer = StringBuffer();
  final reasoning = StringBuffer();
  final error = StringBuffer();
  var chunks = 0;

  void absorb(dynamic j) {
    if (j is! Map) return;
    final e = j['error'];
    if (e != null) {
      final msg = e is Map ? (e['message'] ?? e.toString()) : e.toString();
      if (msg.toString().trim().isNotEmpty) {
        error.writeln(msg.toString().trim());
      }
    }
    final choices = j['choices'];
    if (choices is! List || choices.isEmpty) return;
    for (final c in choices) {
      if (c is! Map) continue;
      final d = c['delta'] ?? c['message'];
      if (d is! Map) continue;
      final a = _piecesToText(d['content'] ?? c['text']);
      final r = _piecesToText(d['reasoning_content'] ?? d['reasoning']);
      if (a.isNotEmpty) answer.write(a);
      if (r.isNotEmpty) reasoning.write(r);
    }
  }

  final lines = raw.split(RegExp(r'\r?\n'));
  final isSse = lines.any((l) => l.trimLeft().startsWith('data:'));
  if (isSse) {
    for (final line in lines) {
      final t = line.trim();
      if (!t.startsWith('data:')) continue;
      final payload = t.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      dynamic j;
      try {
        j = jsonDecode(payload);
      } catch (_) {
        continue;
      }
      absorb(j);
      chunks++;
    }
  } else {
    final t = raw.trim();
    if (t.isNotEmpty) {
      dynamic j;
      try {
        j = jsonDecode(t);
      } catch (_) {}
      if (j != null) {
        absorb(j);
        chunks = 1;
      }
    }
  }

  return IntegratedResponse(
    answer: answer.toString(),
    reasoning: reasoning.toString(),
    error: error.toString().trim(),
    chunks: chunks,
  );
}

class AboutSheet extends StatelessWidget {
  final AppState app;
  const AboutSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardBox(
          padding: const EdgeInsets.symmetric(vertical: 26),
          child: Column(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: app.accent.hex, borderRadius: BorderRadius.circular(17)),
                child: Text('拾',
                    style: ts(26, w: FontWeight.w700, color: app.accent.ink)
                        .copyWith(fontFamily: 'serif')),
              ),
              const SizedBox(height: 12),
              Text('拾学 AI', style: ts(19, w: FontWeight.w700, color: C.strong)),
              const SizedBox(height: 4),
              Text('错题批改 · 学习伙伴', style: ts(12, color: C.text2)),
            ],
          ),
        ),
        CardBox(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListRow(
                key: const ValueKey('about-version'),
                icon: LucideIcons.tag,
                title: '版本号',
                value: 'v$kAppVersion',
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                rippleRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                ripple: true,
                onTap: () async {
                  if (!app.tapVersion()) return;
                  final v = await showChoiceSheet(
                    context,
                    title: '开发者选项',
                    options: const [
                      MapEntry('关闭', 'off'),
                      MapEntry('开启', 'on'),
                    ],
                    value: 'on',
                  );
                  if (v == 'on') app.toggleDevMode(value: true);
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                icon: LucideIcons.package,
                title: '包名',
                value: 'com.cxh09.shixue',
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              ),
              // 未开启开发者选项时不展示该入口
              if (app.devMode) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Divider1(),
                ),
                ListRow(
                  key: const ValueKey('about-dev-entry'),
                  icon: LucideIcons.terminal,
                  title: '开发者选项',
                  value: '已开启',
                  trailing: LucideIcons.chevronRight,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                  rippleRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
                  ripple: true,
                  onTap: () => app.openSheet('dev'),
                ),
              ],
            ],
          ),
        ),
        if (app.devMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
            child: Text(
              '开启后可查看请求日志、长按 AI 回复查看调试信息。',
              style: ts(11.5, color: app.accent.soft, h: 1.6),
            ),
          ),
      ],
    );
  }
}

class DevSheet extends StatelessWidget {
  final AppState app;
  const DevSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardBox(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListRow(
                icon: LucideIcons.scrollText,
                title: '请求日志',
                value: '${app.devLogs.length} 条',
                trailing: LucideIcons.chevronRight,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                rippleRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                ripple: true,
                onTap: () => app.openSheet('devLogs'),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                icon: LucideIcons.activity,
                title: '性能浮层（FPS）',
                value: app.devFps ? '已开启' : '已关闭',
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '性能浮层（FPS）',
                    subtitle: '开启后，左上角会固定一个fps浮窗。',
                    options: const [
                      MapEntry('关闭', 'off'),
                      MapEntry('开启', 'on'),
                    ],
                    value: app.devFps ? 'on' : 'off',
                  );
                  if (v != null) app.setDevFps(v == 'on');
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                icon: LucideIcons.clipboardCopy,
                title: '复制最近一条日志',
                value: '密钥已脱敏',
                trailing: LucideIcons.chevronRight,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                ripple: true,
                onTap: () => app.copyDevLog(),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                icon: LucideIcons.trash2,
                title: '清空请求日志',
                value: app.devLogs.isEmpty ? '暂无' : '${app.devLogs.length} 条',
                trailing: LucideIcons.chevronRight,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                rippleRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
                ripple: true,
                onTap: app.clearDevLogs,
              ),
            ],
          ),
        ),
        CardBox(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListRow(
                icon: LucideIcons.monitor,
                title: '设备检测',
                trailing: LucideIcons.chevronRight,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                rippleRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                ripple: true,
                onTap: () => app.openSheet('device'),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                icon: LucideIcons.logOut,
                title: '开发者选项',
                value: app.devMode ? '已开启' : '已关闭',
                danger: true,
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                rippleRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '开发者选项',
                    options: const [
                      MapEntry('关闭', 'off'),
                      MapEntry('开启', 'on'),
                    ],
                    value: app.devMode ? 'on' : 'off',
                  );
                  if (v != null) app.toggleDevMode(value: v == 'on');
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            '提示：开启后长按任意 AI 回复，可查看这条回复对应的请求与响应。',
            style: ts(11.5, color: C.text3, h: 1.6),
          ),
        ),
      ],
    );
  }
}

class DevLogsSheet extends StatelessWidget {
  final AppState app;
  const DevLogsSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (app.devLogs.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 60),
            child: Text('暂无请求日志。开启开发者选项后发起一次 AI 请求即可记录。',
                textAlign: TextAlign.center, style: ts(12.5, color: C.text3, h: 1.7)),
          )
        else
          for (final log in app.devLogs)
            GestureDetector(
              key: ValueKey('dev-log-${log.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => app.openDevLog(log.id),
              child: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: C.fill,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: C.lineSoft),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: log.ok ? app.accent.a(0.14) : const Color(0x22FF5E57),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(log.ok ? '成功' : '失败',
                          style: ts(10.5, w: FontWeight.w700,
                              color: log.ok ? app.accent.soft : C.redSoft)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${log.tag} · ${log.method}',
                              style: ts(13.5, w: FontWeight.w600, color: C.text)),
                          const SizedBox(height: 3),
                          Text('${log.timeLabel} · ${log.status == 0 ? log.error : log.status} · ${log.ms}ms',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ts(11, color: C.text3)),
                        ],
                      ),
                    ),
                    Icon(LucideIcons.chevronRight, size: 16, color: C.text3),
                  ],
                ),
              ),
            ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(child: CtaBtn('复制全部', ghost: true, onTap: app.copyAllDevLogs)),
            const SizedBox(width: 10),
            Expanded(child: CtaBtn('清空日志', onTap: app.clearDevLogs)),
          ],
        ),
      ],
    );
  }
}

class DevLogDetailSheet extends StatefulWidget {
  final AppState app;
  const DevLogDetailSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<DevLogDetailSheet> createState() => _DevLogDetailSheetState();
}

class _DevLogDetailSheetState extends State<DevLogDetailSheet> {
  /// 响应数据展示方式：merged=整合内容（默认），raw=原始数据逐行显示
  String _responseView = 'merged';

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final log = app.devLog(app.devSelectedLogId);
    if (log == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 60),
        child: Text('这条日志已不存在（可能被清空）',
            textAlign: TextAlign.center, style: ts(12.5, color: C.text3)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(14)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${log.tag} · ${log.method}', style: ts(15, w: FontWeight.w700, color: C.strong)),
              const SizedBox(height: 5),
              Text(log.url, style: ts(11, color: app.accent.soft, h: 1.5).copyWith(fontFamily: 'monospace')),
              const SizedBox(height: 5),
              Text('${log.timeLabel} · 状态 ${log.status == 0 ? log.error : log.status} · ${log.ms}ms',
                  style: ts(11.5, color: C.text2)),
            ],
          ),
        ),
        _block('请求头', log.headers),
        _block('请求体', log.request),
        _responseBlock('响应数据', log.response.isEmpty ? log.error : log.response),
        const SizedBox(height: 4),
        CtaBtn('复制完整日志（密钥已脱敏）',
            ghost: true, onTap: () => app.copyDevLog(log.id)),
      ],
    );
  }

  Widget _block(String label, String text) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: C.field,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: ts(12.5, w: FontWeight.w700, color: widget.app.accent.soft)),
          const SizedBox(height: 8),
          SelectableText(
            text.isEmpty ? '（空）' : text,
            style: ts(11, color: C.body, h: 1.6).copyWith(fontFamily: 'monospace'),
          ),
        ],
      ),
    );
  }

  Widget _responseBlock(String label, String text) {
    final app = widget.app;
    final parsed = integrateResponseText(text);
    // 无法解析出任何内容时（例如纯文本错误）自动回退原始展示。
    final merged = _responseView == 'merged' && parsed.hasContent;
    final viewLabel = merged ? '整合内容' : '原始数据';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: C.field,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(label, style: ts(12.5, w: FontWeight.w700, color: app.accent.soft)),
              const Spacer(),
              GestureDetector(
                key: const ValueKey('dev-response-view'),
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '响应数据展示方式',
                    options: const [
                      MapEntry('整合内容', 'merged'),
                      MapEntry('原始数据', 'raw'),
                    ],
                    value: _responseView,
                    iconOf: (v) => v == 'merged' ? LucideIcons.sparkles : LucideIcons.braces,
                  );
                  if (v != null && mounted) setState(() => _responseView = v);
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(merged ? LucideIcons.sparkles : LucideIcons.braces,
                        size: 14, color: app.accent.soft),
                    const SizedBox(width: 4),
                    Text(viewLabel,
                        style: ts(11.5, w: FontWeight.w600, color: app.accent.soft)),
                    const SizedBox(width: 2),
                    Icon(LucideIcons.chevronsUpDown, size: 12, color: app.accent.soft),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (merged) ...[
            if (parsed.reasoning.trim().isNotEmpty) ...[
              Text('思考过程', style: ts(11, w: FontWeight.w700, color: C.text3)),
              const SizedBox(height: 4),
              SelectableText(
                parsed.reasoning.trim(),
                key: const ValueKey('dev-response-reasoning'),
                style: ts(11, color: C.text2, h: 1.6),
              ),
              const SizedBox(height: 10),
            ],
            if (parsed.answer.trim().isNotEmpty) ...[
              Text('回答内容', style: ts(11, w: FontWeight.w700, color: C.text3)),
              const SizedBox(height: 4),
              SelectableText(
                parsed.answer.trim(),
                key: const ValueKey('dev-response-answer'),
                style: ts(11.5, color: C.body, h: 1.65),
              ),
            ],
            if (parsed.error.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('错误：${parsed.error}',
                  style: ts(11.5, color: C.red, h: 1.5)),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Text('由 ${parsed.chunks} 个数据块整合', style: ts(10.5, color: C.text3)),
                const Spacer(),
                GestureDetector(
                  key: const ValueKey('dev-response-copy'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => app.copyText(parsed.fullText, '已复制整合内容'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.copy, size: 13, color: app.accent.soft),
                      const SizedBox(width: 4),
                      Text('复制整合内容',
                          style: ts(11, w: FontWeight.w600, color: app.accent.soft)),
                    ],
                  ),
                ),
              ],
            ),
          ] else
            SelectableText(
              text.isEmpty ? '（空）' : text,
              key: const ValueKey('dev-response-raw'),
              style: ts(11, color: C.body, h: 1.6).copyWith(fontFamily: 'monospace'),
            ),
        ],
      ),
    );
  }
}

class DevMessageSheet extends StatelessWidget {
  final AppState app;
  const DevMessageSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final m = app.devSelectedMsg;
    if (m == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 60),
        child: Text('未选中消息', textAlign: TextAlign.center, style: ts(12.5, color: C.text3)),
      );
    }
    final linked = m.logId.isEmpty ? null : app.devLog(m.logId);
    final recent = linked == null ? app.devLogs.take(3).toList() : <LlmLog>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('dev-msg-card'),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(14)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('消息调试', style: ts(15, w: FontWeight.w700, color: C.strong)),
              const SizedBox(height: 6),
              Text('角色：${m.role} · 字数：${m.text.length} · 图片：${m.image.isEmpty ? '无' : '有'}',
                  style: ts(11.5, color: C.text2)),
              if (m.note.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('附注：${m.note}', style: ts(11.5, color: C.amberSoft)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (linked != null) ...[
          Text('这条回复对应的请求', style: ts(13, w: FontWeight.w700, color: C.text)),
          const SizedBox(height: 8),
          _logCard(linked),
        ] else ...[
          Text(
            '这条回复没有关联到本次启动的请求日志（示例回复或历史记录）。以下是最近请求：',
            style: ts(11.5, color: C.text3, h: 1.6),
          ),
          const SizedBox(height: 10),
          if (recent.isEmpty)
            Text('暂无请求日志', style: ts(12, color: C.text3))
          else
            for (final l in recent) ...[
              _logCard(l),
              const SizedBox(height: 8),
            ],
        ],
        const SizedBox(height: 6),
        CtaBtn('复制消息文本', ghost: true, onTap: () => app.copyText(m.text, '已复制消息')),
      ],
    );
  }

  Widget _logCard(LlmLog l) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => app.openDevLog(l.id),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
        decoration: BoxDecoration(
          color: C.field,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: C.lineSoft),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${l.tag} · ${l.timeLabel} · ${l.ms}ms',
                      style: ts(12.5, w: FontWeight.w600, color: C.text)),
                  const SizedBox(height: 3),
                  Text(l.ok ? '成功 · ${l.status}' : l.error,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: ts(11, color: l.ok ? app.accent.soft : C.redSoft)),
                ],
              ),
            ),
            Icon(LucideIcons.chevronRight, size: 16, color: C.text3),
          ],
        ),
      ),
    );
  }
}

/// 轻量 FPS 浮层：仅开发者选项开启且手动打开时挂载
class DevFpsOverlay extends StatefulWidget {
  const DevFpsOverlay({Key? key}) : super(key: key);

  @override
  State<DevFpsOverlay> createState() => _DevFpsOverlayState();
}

class _DevFpsOverlayState extends State<DevFpsOverlay> {
  int _frames = 0;
  Duration? _last;
  double _fps = 0;

  @override
  void initState() {
    super.initState();
    // 只登记「下一帧」的一次性回调：回调内再登记下一帧，
    // 保证同一时刻只有一个待执行回调。切勿用 addPersistentFrameCallback
    // 又在回调里重复登记——那会让回调数逐帧翻倍，占满主线程导致画面卡死。
    SchedulerBinding.instance.scheduleFrameCallback(_onFrame);
  }

  void _onFrame(Duration ts) {
    // 卸载后不再续接回调链
    if (!mounted) return;
    _frames++;
    _last ??= ts;
    final elapsedMs = ts.inMilliseconds - _last!.inMilliseconds;
    if (elapsedMs >= 1000) {
      final fps = _frames * 1000.0 / elapsedMs;
      _frames = 0;
      _last = ts;
      if (_fps != fps) setState(() => _fps = fps);
    }
    // 重新登记下一帧（一次性回调，不会累积）
    SchedulerBinding.instance.scheduleFrameCallback(_onFrame);
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topLeft,
        child: Container(
          margin: const EdgeInsets.fromLTRB(10, 46, 0, 0),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xCC0B0B0D),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0x55FFFFFF)),
          ),
          child: Text('${_fps.toStringAsFixed(0)} FPS',
              style: ts(11, w: FontWeight.w700, color: const Color(0xFF04D99A))),
        ),
      ),
    );
  }
}
