import 'dart:async';
import 'safe_log.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'models.dart';
import 'new_tools.dart';
import 'perf.dart';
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
      } catch (e) { logIgnored(e); }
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
                decoration: BoxDecoration(
                  color: app.accent.hex,
                  borderRadius: BorderRadius.circular(17),
                ),
                child: Text(
                  '拾',
                  style: ts(
                    26,
                    w: FontWeight.w700,
                    color: app.accent.ink,
                  ).copyWith(fontFamily: 'serif'),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '拾学 AI',
                style: ts(19, w: FontWeight.w700, color: C.strong),
              ),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                rippleRadius: const BorderRadius.vertical(
                  top: Radius.circular(18),
                ),
                ripple: true,
                onTap: () async {
                  if (!app.tapVersion()) return;
                  final v = await showChoiceSheet(
                    context,
                    title: '开发者选项',
                    subtitle: '开启后可查看请求日志并调试 AI 回复',
                    options: const [
                      MapEntry('关闭', 'off'),
                      MapEntry('开启', 'on'),
                    ],
                    value: app.devMode ? 'on' : 'off',
                  );
                  if (v != null) app.toggleDevMode(value: v == 'on');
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                  rippleRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(18),
                  ),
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
              '开启后可查看请求日志，并长按 AI 回复查看调试信息。',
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                rippleRadius: const BorderRadius.vertical(
                  top: Radius.circular(18),
                ),
                ripple: true,
                onTap: () => app.openSheet('devLogs'),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                key: const ValueKey('dev-demo-row'),
                icon: LucideIcons.flaskConical,
                title: '演示模式',
                value: app.demoMode ? '已开启' : '已关闭',
                valueColor: app.demoMode ? app.accent.soft : null,
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '演示模式',
                    subtitle: '未接入模型或请求失败时使用本地示例数据，仅用于开发调试',
                    options: const [
                      MapEntry('关闭', 'off'),
                      MapEntry('开启', 'on'),
                    ],
                    value: app.demoMode ? 'on' : 'off',
                  );
                  if (v != null) app.setDemoMode(v == 'on');
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                key: const ValueKey('dev-pc-mode-row'),
                icon: LucideIcons.monitorSmartphone,
                title: '电脑模式',
                value: app.pcActive ? '已开启' : '已关闭',
                valueColor: app.pcActive ? app.accent.soft : null,
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '电脑模式',
                    subtitle:
                        '开启后不识别设备信息：拍照 / 相册 / 文档走本地选择，另提供「手机联动」扫码入口（同 WiFi），侧边栏出现「手机联动」入口，设备能力表按电脑端展示；关闭后恢复手机端行为。设置会保留',
                    options: const [
                      MapEntry('关闭', 'off'),
                      MapEntry('开启', 'on'),
                    ],
                    value: app.pcActive ? 'on' : 'off',
                  );
                  if (v != null) app.setPcMode(v == 'on');
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                key: const ValueKey('dev-force-landscape-row'),
                icon: LucideIcons.rotateCw,
                title: '强制横屏',
                value: app.settings.forceLandscape ? '已开启' : '已关闭',
                valueColor: app.settings.forceLandscape
                    ? app.accent.soft
                    : null,
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '强制横屏',
                    subtitle:
                        '开启后强制横屏运行（词典笔等设备建议开启）；默认关闭跟随系统传感器自动旋转（设置会保留）',
                    options: const [
                      MapEntry('关闭（自动旋转，默认）', 'off'),
                      MapEntry('开启（强制横屏）', 'on'),
                    ],
                    value: app.settings.forceLandscape ? 'on' : 'off',
                  );
                  if (v != null) app.setForceLandscape(v == 'on');
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                key: const ValueKey('dev-force-portrait-row'),
                icon: LucideIcons.rotateCcw,
                title: '强制竖屏',
                value: app.settings.forcePortrait ? '已开启' : '已关闭',
                valueColor: app.settings.forcePortrait
                    ? app.accent.soft
                    : null,
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '强制竖屏',
                    subtitle:
                        '开启后强制竖屏运行（手机端布局）；与强制横屏互斥，开启任一项会自动关闭另一项；关闭后跟随系统传感器自动旋转（设置会保留）',
                    options: const [
                      MapEntry('关闭（自动旋转，默认）', 'off'),
                      MapEntry('开启（强制竖屏）', 'on'),
                    ],
                    value: app.settings.forcePortrait ? 'on' : 'off',
                  );
                  if (v != null) app.setForcePortrait(v == 'on');
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                key: const ValueKey('dev-perf-mode-row'),
                icon: LucideIcons.zap,
                title: '性能模式',
                value: app.settings.perfMode ? '已开启' : '已关闭',
                valueColor: app.settings.perfMode ? app.accent.soft : null,
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '性能模式',
                    subtitle:
                        '开启后关闭毛玻璃高斯模糊等重特效（顶栏 / 底栏 / 胶囊改用纯渐变半透明遮罩），显著降低每帧离屏合成开销，适合词典笔等低性能设备；关闭后恢复单层渐变毛玻璃（设置会保留）',
                    options: const [
                      MapEntry('关闭（毛玻璃）', 'off'),
                      MapEntry('开启（高性能）', 'on'),
                    ],
                    value: app.settings.perfMode ? 'on' : 'off',
                  );
                  if (v != null) app.setPerfMode(v == 'on');
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Divider1(),
              ),
              ListRow(
                key: const ValueKey('dev-perf-row'),
                icon: LucideIcons.gauge,
                title: '性能监控浮窗',
                value: app.devFps ? '已开启' : '已关闭',
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '性能监控浮窗',
                    subtitle:
                        '实时显示 FPS、CPU / GPU 与内存分解：整机 CPU 受限时直接显示本应用占用，内存按本应用 / 其他应用和系统 / 空闲三色横条展示具体大小；不开放 GPU 节点时按光栅耗时估算（带 ~）',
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
                key: const ValueKey('dev-perf-compact-row'),
                icon: LucideIcons.minimize2,
                title: '紧凑模式',
                value: app.devPerfCompact ? '已开启' : '已关闭',
                valueColor: app.devPerfCompact ? app.accent.soft : null,
                trailing: LucideIcons.chevronsUpDown,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '紧凑模式',
                    subtitle:
                        '开启后性能监控浮窗缩小为精简布局（FPS 单独一行，CPU 与 GPU 百分比同一行，内存显示本应用使用量），减少屏幕遮挡；双击浮窗即可切换紧凑 / 标准模式，设置会保留',
                    options: const [
                      MapEntry('关闭（标准浮窗）', 'off'),
                      MapEntry('开启（迷你浮窗）', 'on'),
                    ],
                    value: app.devPerfCompact ? 'on' : 'off',
                  );
                  if (v != null) app.setDevPerfCompact(v == 'on');
                },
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                rippleRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(18),
                ),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                rippleRadius: const BorderRadius.vertical(
                  top: Radius.circular(18),
                ),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                rippleRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(18),
                ),
                ripple: true,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '开发者选项',
                    subtitle: '开启后可查看请求日志并调试 AI 回复',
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
            '开启后长按 AI 回复，可查看该回复对应的请求与响应。',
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
            child: Text(
              '暂无请求日志。开启开发者选项并发起一次 AI 请求后将自动记录。',
              textAlign: TextAlign.center,
              style: ts(12.5, color: C.text3, h: 1.7),
            ),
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: log.ok
                            ? app.accent.a(0.14)
                            : const Color(0x22FF5E57),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        log.ok ? '成功' : '失败',
                        style: ts(
                          10.5,
                          w: FontWeight.w700,
                          color: log.ok ? app.accent.soft : C.redSoft,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${log.tag} · ${log.method}',
                            style: ts(13.5, w: FontWeight.w600, color: C.text),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${log.timeLabel} · ${log.status == 0 ? log.error : log.status} · ${log.ms}ms',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ts(11, color: C.text3),
                          ),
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
            Expanded(
              child: CtaBtn('复制全部', ghost: true, onTap: app.copyAllDevLogs),
            ),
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
        child: Text(
          '该日志已不存在，可能已被清空',
          textAlign: TextAlign.center,
          style: ts(12.5, color: C.text3),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: C.fill,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${log.tag} · ${log.method}',
                style: ts(15, w: FontWeight.w700, color: C.strong),
              ),
              const SizedBox(height: 5),
              Text(
                log.url,
                style: ts(
                  11,
                  color: app.accent.soft,
                  h: 1.5,
                ).copyWith(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 5),
              Text(
                '${log.timeLabel} · 状态 ${log.status == 0 ? log.error : log.status} · ${log.ms}ms',
                style: ts(11.5, color: C.text2),
              ),
            ],
          ),
        ),
        _block('请求头', log.headers),
        _block('请求体', log.request),
        _responseBlock('响应数据', log.response.isEmpty ? log.error : log.response),
        const SizedBox(height: 4),
        CtaBtn(
          '复制完整日志（密钥已脱敏）',
          ghost: true,
          onTap: () => app.copyDevLog(log.id),
        ),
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
          Text(
            label,
            style: ts(12.5, w: FontWeight.w700, color: widget.app.accent.soft),
          ),
          const SizedBox(height: 8),
          SelectableText(
            text.isEmpty ? '（空）' : text,
            style: ts(
              11,
              color: C.body,
              h: 1.6,
            ).copyWith(fontFamily: 'monospace'),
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
              Text(
                label,
                style: ts(12.5, w: FontWeight.w700, color: app.accent.soft),
              ),
              const Spacer(),
              GestureDetector(
                key: const ValueKey('dev-response-view'),
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  final v = await showChoiceSheet(
                    context,
                    title: '响应数据展示方式',
                    subtitle: '选择响应数据的呈现格式',
                    options: const [
                      MapEntry('整合内容', 'merged'),
                      MapEntry('原始数据', 'raw'),
                    ],
                    value: _responseView,
                    iconOf: (v) => v == 'merged'
                        ? LucideIcons.sparkles
                        : LucideIcons.braces,
                  );
                  if (v != null && mounted) setState(() => _responseView = v);
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      merged ? LucideIcons.sparkles : LucideIcons.braces,
                      size: 14,
                      color: app.accent.soft,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      viewLabel,
                      style: ts(
                        11.5,
                        w: FontWeight.w600,
                        color: app.accent.soft,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      LucideIcons.chevronsUpDown,
                      size: 12,
                      color: app.accent.soft,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (merged) ...[
            if (parsed.reasoning.trim().isNotEmpty) ...[
              Text(
                '思考过程',
                style: ts(11, w: FontWeight.w700, color: C.text3),
              ),
              const SizedBox(height: 4),
              SelectableText(
                parsed.reasoning.trim(),
                key: const ValueKey('dev-response-reasoning'),
                style: ts(11, color: C.text2, h: 1.6),
              ),
              const SizedBox(height: 10),
            ],
            if (parsed.answer.trim().isNotEmpty) ...[
              Text(
                '回答内容',
                style: ts(11, w: FontWeight.w700, color: C.text3),
              ),
              const SizedBox(height: 4),
              SelectableText(
                parsed.answer.trim(),
                key: const ValueKey('dev-response-answer'),
                style: ts(11.5, color: C.body, h: 1.65),
              ),
            ],
            if (parsed.error.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('错误：${parsed.error}', style: ts(11.5, color: C.red, h: 1.5)),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '由 ${parsed.chunks} 个数据块整合',
                  style: ts(10.5, color: C.text3),
                ),
                const Spacer(),
                GestureDetector(
                  key: const ValueKey('dev-response-copy'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => app.copyText(parsed.fullText, '已复制'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.copy, size: 13, color: app.accent.soft),
                      const SizedBox(width: 4),
                      Text(
                        '复制整合内容',
                        style: ts(
                          11,
                          w: FontWeight.w600,
                          color: app.accent.soft,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ] else
            SelectableText(
              text.isEmpty ? '（空）' : text,
              key: const ValueKey('dev-response-raw'),
              style: ts(
                11,
                color: C.body,
                h: 1.6,
              ).copyWith(fontFamily: 'monospace'),
            ),
        ],
      ),
    );
  }
}

class DevMessageSheet extends StatefulWidget {
  final AppState app;
  const DevMessageSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<DevMessageSheet> createState() => _DevMessageSheetState();
}

class _DevMessageSheetState extends State<DevMessageSheet> {
  /// 响应数据展示方式：merged=整合内容（默认），raw=原始数据（完整、不截断）
  String _responseView = 'merged';

  AppState get app => widget.app;

  @override
  Widget build(BuildContext context) {
    final m = app.devSelectedMsg;
    if (m == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 60),
        child: Text(
          '未选中消息',
          textAlign: TextAlign.center,
          style: ts(12.5, color: C.text3),
        ),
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
          decoration: BoxDecoration(
            color: C.fill,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '消息调试',
                style: ts(15, w: FontWeight.w700, color: C.strong),
              ),
              const SizedBox(height: 6),
              Text(
                '角色：${m.role} · 字数：${m.text.length} · 图片：${m.image.isEmpty ? '无' : '有'}',
                style: ts(11.5, color: C.text2),
              ),
              if (m.hasTokens) ...[
                const SizedBox(height: 4),
                Text(
                  'Tokens：输入 ${m.tokPrompt} · 输出 ${m.tokCompletion}'
                  '${m.tokReasoning > 0 ? ' · 思考 ${m.tokReasoning}' : ''}'
                  ' · 估算 ${app.estimateCostText(m)}',
                  key: const ValueKey('dev-msg-tokens'),
                  style: ts(11.5, color: C.text2),
                ),
              ],
              if (m.toolEvents.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  '工具调用：${m.toolEvents.map((e) => e.name).join('、')}',
                  style: ts(11.5, color: C.text2),
                ),
              ],
              if (m.note.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('附注：${m.note}', style: ts(11.5, color: C.amberSoft)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (linked != null) ...[
          Row(
            children: [
              Text(
                '这条回复对应的请求',
                style: ts(13, w: FontWeight.w700, color: C.text),
              ),
              const Spacer(),
              _viewToggle(),
            ],
          ),
          const SizedBox(height: 8),
          _logCard(linked),
          if (_responseView == 'merged' || linked.response.isNotEmpty)
            _responsePreview(linked),
        ] else ...[
          Text(
            '该回复未关联本次启动后的请求日志（示例回复或历史记录）。以下为最近请求：',
            style: ts(11.5, color: C.text3, h: 1.6),
          ),
          const SizedBox(height: 10),
          if (recent.isEmpty)
            Text('暂无请求日志', style: ts(12, color: C.text3))
          else
            for (final l in recent) ...[_logCard(l), const SizedBox(height: 8)],
        ],
        if (m.toolEvents.isNotEmpty) ...[
          const SizedBox(height: 2),
          ToolEventsCard(m),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 6),
        CtaBtn(
          '复制消息文本',
          ghost: true,
          onTap: () => app.copyText(m.text, '已复制消息'),
        ),
      ],
    );
  }

  Widget _viewToggle() {
    final merged = _responseView == 'merged';
    return GestureDetector(
      key: const ValueKey('dev-msg-response-view'),
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _responseView = merged ? 'raw' : 'merged'),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            merged ? '整合内容' : '完整响应',
            style: ts(11.5, w: FontWeight.w600, color: app.accent.soft),
          ),
          const SizedBox(width: 2),
          Icon(LucideIcons.chevronsUpDown, size: 12, color: app.accent.soft),
        ],
      ),
    );
  }

  /// 响应内容：整合内容（思考/回答完整拼接，不截断）或完整原始响应
  Widget _responsePreview(LlmLog l) {
    final raw = l.response;
    final parsed = integrateResponseText(raw);
    final merged = _responseView == 'merged' && parsed.hasContent;
    final Widget body;
    if (merged) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (parsed.reasoning.trim().isNotEmpty) ...[
            Text('思考过程（完整）', style: ts(11, w: FontWeight.w700, color: C.text3)),
            const SizedBox(height: 4),
            SelectableText(
              parsed.reasoning.trim(),
              key: const ValueKey('dev-msg-reasoning'),
              style: ts(11, color: C.text2, h: 1.6),
            ),
            const SizedBox(height: 10),
          ],
          if (parsed.answer.trim().isNotEmpty) ...[
            Text('回答内容（完整）', style: ts(11, w: FontWeight.w700, color: C.text3)),
            const SizedBox(height: 4),
            SelectableText(
              parsed.answer.trim(),
              key: const ValueKey('dev-msg-answer'),
              style: ts(11.5, color: C.body, h: 1.65),
            ),
          ],
          if (parsed.error.isNotEmpty) ...[
            const SizedBox(height: 8),
            SelectableText('错误：${parsed.error}', style: ts(11.5, color: C.red, h: 1.5)),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Text('由 ${parsed.chunks} 个数据块整合', style: ts(10.5, color: C.text3)),
              const Spacer(),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => app.copyText(parsed.fullText, '已复制'),
                child: Text(
                  '复制整合内容',
                  style: ts(11, w: FontWeight.w600, color: app.accent.soft),
                ),
              ),
            ],
          ),
        ],
      );
    } else {
      body = SelectableText(
        raw.isEmpty ? (l.error.isEmpty ? '（空）' : l.error) : raw,
        key: const ValueKey('dev-msg-raw'),
        style: ts(11, color: C.body, h: 1.6).copyWith(fontFamily: 'monospace'),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      constraints: const BoxConstraints(maxHeight: 360),
      decoration: BoxDecoration(
        color: C.fill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.lineSoft),
      ),
      child: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        child: SizedBox(width: double.infinity, child: body),
      ),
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
                  Text(
                    '${l.tag} · ${l.timeLabel} · ${l.ms}ms',
                    style: ts(12.5, w: FontWeight.w600, color: C.text),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    l.ok ? '成功 · ${l.status}' : l.error,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ts(11, color: l.ok ? app.accent.soft : C.redSoft),
                  ),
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

/// 性能监控浮窗：实时显示 FPS、UI/光栅帧耗时、CPU/GPU 占用率与内存占用分解
/// （Flutter 页面 / WebView / 其他应用及系统）。浮窗整体可拖动，右上角可关闭。
/// 仅在开发者选项开启且用户手动打开时挂载。
class DevFpsOverlay extends StatefulWidget {
  const DevFpsOverlay({Key? key}) : super(key: key);

  @override
  State<DevFpsOverlay> createState() => _DevFpsOverlayState();
}

class _DevFpsOverlayState extends State<DevFpsOverlay> {
  static const double _panelWidth = 218;

  /// 紧凑浮窗宽度：需要完整放下「CPU 8%（本应用）· GPU 36%」这一行，
  /// 宽度不足时该行会被省略号截断，这里给足宽度（同时按屏幕宽度自适应收缩）。
  static const double _compactWidth = 216;

  /// 浮动面板估算高度（含内存三色横条与三行图例），用于限制拖动下边界
  static const double _panelHeight = 268;
  static const double _compactHeight = 62;

  /// 记住拖动后的位置：关闭再打开时停留在上次位置
  static Offset? _lastPos;

  int _frames = 0;
  int _lastTickMs = 0;
  double _fps = 0;

  /// FPS 累计统计：平均值与最低值（low），从浮窗打开起累计
  double _fpsSum = 0;
  double _fpsLow = 0;
  int _fpsSamples = 0;

  double _uiMs = 0;
  double _rasterMs = 0;
  double _uiSum = 0;
  double _rasterSum = 0;
  int _timingCount = 0;

  PerfSnapshot? _snap;
  Timer? _timer;
  bool _sampling = false;
  Offset? _pos;
  DateTime? _lastTapAt;
  Offset? _lastTapPos;

  @override
  void initState() {
    super.initState();
    _pos = _lastPos;
    // 用 addTimingsCallback 统计每秒帧数，而不是自己 scheduleFrameCallback 每帧
    // 登记下一帧：后者会让浮窗在空闲时也持续唤醒帧管线，等于测 FPS 的工具自己
    // 拖着 FPS（120Hz 下额外一帧约 1ms）。
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    WidgetsBinding.instance.addPostFrameCallback((_) => _tick());
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      _uiSum += t.buildDuration.inMicroseconds / 1000.0;
      _rasterSum += t.rasterDuration.inMicroseconds / 1000.0;
      _timingCount++;
      _frames++;
    }
  }

  void _tick() {
    if (!mounted) return;
    final ui = _timingCount > 0 ? _uiSum / _timingCount : _uiMs;
    final raster = _timingCount > 0 ? _rasterSum / _timingCount : _rasterMs;
    // 用 1 秒窗口内的帧数算 FPS（addTimingsCallback 累计的 _frames）
    final now = DateTime.now();
    final elapsedMs = _lastTickMs == 0
        ? 1000.0
        : (now.millisecondsSinceEpoch - _lastTickMs).toDouble();
    _lastTickMs = now.millisecondsSinceEpoch;
    if (_frames > 0 && elapsedMs > 0) {
      final fps = _frames * 1000.0 / elapsedMs;
      _frames = 0;
      _fps = fps;
      _fpsSum += fps;
      _fpsSamples++;
      if (_fpsSamples == 1 || fps < _fpsLow) _fpsLow = fps;
    }
    _uiSum = 0;
    _rasterSum = 0;
    _timingCount = 0;
    _sample(ui, raster);
  }

  Future<void> _sample(double ui, double raster) async {
    if (_sampling) return;
    _sampling = true;
    try {
      final snap = await PerfService.sample(
        fps: _fps,
        uiMs: ui,
        rasterMs: raster,
      );
      if (!mounted) return;
      setState(() {
        _uiMs = ui;
        _rasterMs = raster;
        _snap = snap;
      });
    } catch (_) {
    } finally {
      _sampling = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    super.dispose();
  }

  String _bytes(int? v) => v == null ? '--' : formatBytes(v);

  @override
  Widget build(BuildContext context) {
    final compact = AppScope.of(context).devPerfCompact;
    final mq = MediaQuery.of(context);
    // 浮窗宽度自适应：不超过屏幕可用宽度，避免小屏上被裁掉
    final panelWidth = math.min(
      compact ? _compactWidth : _panelWidth,
      math.max(120.0, mq.size.width - 8),
    );
    final panelHeight = compact ? _compactHeight : _panelHeight;
    final topSafe = mq.padding.top;
    final maxX = math.max(4.0, mq.size.width - panelWidth - 4);
    final maxY = math.max(topSafe + 4, mq.size.height - panelHeight - 4);
    final cur = _pos ?? Offset(10, topSafe + 8);
    final pos = Offset(
      cur.dx.clamp(4.0, maxX).toDouble(),
      cur.dy.clamp(topSafe + 4, maxY).toDouble(),
    );

    final snap = _snap;
    final fpsText = _fps > 0 ? _fps.toStringAsFixed(0) : '--';
    final fpsAvgText = _fpsSamples > 0
        ? (_fpsSum / _fpsSamples).toStringAsFixed(0)
        : '--';
    final fpsLowText = _fpsSamples > 0 ? _fpsLow.toStringAsFixed(0) : '--';
    // 整机 CPU 受系统限制读不到时，主行直接显示本应用 CPU 占用，不再展示「系统限制」
    final cpuRestricted =
        snap != null &&
        snap.hasNative &&
        snap.cpuPercent == null &&
        snap.appCpuPercent != null;
    final appCpuText = snap?.appCpuPercent == null
        ? '--'
        : '${snap!.appCpuPercent!.toStringAsFixed(0)}%';
    final cpuText = (snap == null || !snap.hasNative)
        ? '--'
        : (snap.cpuPercent != null
              ? '${snap.cpuPercent!.toStringAsFixed(0)}%${snap.cpuEstimated ? '~' : ''}'
              : appCpuText);
    final cpuSubText = cpuRestricted ? '本应用占用' : '本应用 $appCpuText';
    final gpuText = snap?.gpuPercent == null
        ? '--'
        : '${snap!.gpuPercent!.toStringAsFixed(0)}%${snap.gpuEstimated ? '~' : ''}';
    final memTitle = (snap?.totalMem != null && snap?.usedMem != null)
        ? '${formatBytes(snap!.usedMem!)} / ${formatBytes(snap.totalMem!)}'
        : '--';

    const labelColor = Color(0xFF8E8E99);
    const valueColor = Color(0xFFF2F2F5);
    const subColor = Color(0xFF9B9BA3);
    const accent = Color(0xFF04D99A);
    const otherMemColor = Color(0xFFFFA94D);
    const freeMemColor = Color(0xFF687386);

    // 内存三段：本应用（PSS）、其他应用和系统（已用 - 本应用）、空闲（可用内存 = 总量 - 已用）
    final totalMem = snap?.totalMem;
    final usedMem = snap?.usedMem;
    final appMem = snap?.appBytes;
    final otherMem = snap?.otherSystemBytes;
    final freeMem = (totalMem != null && usedMem != null)
        ? (totalMem - usedMem).clamp(0, totalMem).toInt()
        : null;

    Widget metric(
      String label,
      String value, {
      Color? color,
      String? sub,
      double top = 4,
    }) {
      return Padding(
        padding: EdgeInsets.only(top: top),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            SizedBox(
              width: 46,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ts(10.5, w: FontWeight.w500, color: labelColor),
              ),
            ),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: ts(11.5, w: FontWeight.w700, color: color ?? valueColor),
              ),
            ),
            if (sub != null) ...[
              const SizedBox(width: 5),
              Text(
                sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ts(9.5, color: subColor),
              ),
            ],
          ],
        ),
      );
    }

    Widget memLegendRow(String label, String value, Color dotColor) => Padding(
      padding: const EdgeInsets.only(top: 3.5),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ts(10, color: subColor),
            ),
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: ts(10.5, w: FontWeight.w600, color: valueColor),
          ),
        ],
      ),
    );

    Widget memBar([double barHeight = 9]) {
      if (totalMem == null || totalMem <= 0 || usedMem == null) {
        return Container(
          height: barHeight,
          decoration: BoxDecoration(
            color: const Color(0xFF26262C),
            borderRadius: BorderRadius.circular(barHeight / 2),
          ),
        );
      }
      final a = math.max(0, appMem ?? 0);
      final b = math.max(0, otherMem ?? 0);
      final f = math.max(0, freeMem ?? 0);
      final sum = a + b + f;
      return LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          if (w <= 0 || sum <= 0) return SizedBox(height: barHeight);
          final wa = (w * a / sum).clamp(0.0, w);
          final wb = (w * b / sum).clamp(0.0, w - wa);
          final wf = math.max(0.0, w - wa - wb);
          return ClipRRect(
            borderRadius: BorderRadius.circular(barHeight / 2),
            child: SizedBox(
              key: const ValueKey('dev-mem-bar'),
              width: w,
              height: barHeight,
              child: Row(
                children: [
                  if (wa > 0)
                    Container(
                      key: const ValueKey('dev-mem-seg-app'),
                      width: wa,
                      height: barHeight,
                      color: accent,
                    ),
                  if (wb > 0)
                    Container(
                      key: const ValueKey('dev-mem-seg-other'),
                      width: wb,
                      height: barHeight,
                      color: otherMemColor,
                    ),
                  if (wf > 0)
                    Container(
                      key: const ValueKey('dev-mem-seg-free'),
                      width: wf,
                      height: barHeight,
                      color: freeMemColor,
                    ),
                ],
              ),
            ),
          );
        },
      );
    }

    Widget closeBtn({double pad = 4, double iconSize = 13}) => Semantics(
      button: true,
      label: '关闭性能监控',
      child: GestureDetector(
        key: const ValueKey('dev-perf-close'),
        behavior: HitTestBehavior.opaque,
        onTap: () => AppScope.read(context).setDevFps(false),
        child: Padding(
          padding: EdgeInsets.all(pad),
          child: Icon(LucideIcons.x, size: iconSize, color: subColor),
        ),
      ),
    );

    return Positioned(
      left: pos.dx,
      top: pos.dy,
      width: panelWidth,
      // Listener 不参与手势竞技场：双击检测不会与拖动竞争，不吞拖动位移
      child: Listener(
        onPointerDown: (e) {
          final now = DateTime.now();
          final last = _lastTapAt;
          final lastPos = _lastTapPos;
          if (last != null &&
              lastPos != null &&
              now.difference(last) <= const Duration(milliseconds: 320) &&
              (e.localPosition - lastPos).distance <= 28) {
            _lastTapAt = null;
            _lastTapPos = null;
            final scope = AppScope.read(context);
            scope.setDevPerfCompact(!scope.devPerfCompact);
          } else {
            _lastTapAt = now;
            _lastTapPos = e.localPosition;
          }
        },
        child: GestureDetector(
          key: const ValueKey('dev-perf-overlay'),
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) {
            // 真正拖动时作废待判定的首次点击，避免「拖一下再点」被误判为双击
            _lastTapAt = null;
            _lastTapPos = null;
            final base = _pos ?? pos;
            final next = Offset(
              (base.dx + d.delta.dx).clamp(4.0, maxX).toDouble(),
              (base.dy + d.delta.dy).clamp(topSafe + 4, maxY).toDouble(),
            );
            setState(() {
              _pos = next;
              _lastPos = next;
            });
          },
          child: Container(
            key: ValueKey('dev-perf-panel-$compact'),
            padding: compact
                ? const EdgeInsets.fromLTRB(9, 5, 5, 7)
                : const EdgeInsets.fromLTRB(11, 8, 8, 10),
            decoration: BoxDecoration(
              color: const Color(0xFF0B0B0D),
              borderRadius: BorderRadius.circular(compact ? 10 : 12),
              border: Border.all(color: const Color(0x66FFFFFF), width: 1),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 16,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: compact
                  ? [
                      Row(
                        children: [
                          Text(
                            'FPS $fpsText',
                            maxLines: 1,
                            style: ts(10, w: FontWeight.w700, color: accent),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '平均 $fpsAvgText · Low $fpsLowText',
                                maxLines: 1,
                                style: ts(
                                  8.5,
                                  w: FontWeight.w500,
                                  color: subColor,
                                ),
                              ),
                            ),
                          ),
                          closeBtn(pad: 2, iconSize: 11),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 2, right: 4),
                        child: FittedBox(
                          // 宽度不够时整行等比缩小，绝不出现省略号截断
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: RichText(
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            text: TextSpan(
                              style: ts(
                                9.5,
                                w: FontWeight.w600,
                                color: valueColor,
                              ),
                              children: [
                                TextSpan(text: 'CPU $cpuText'),
                                // 整机 CPU 读不到、只能拿到本应用 CPU 时，百分比后小字标注
                                if (cpuRestricted)
                                  TextSpan(
                                    text: '（本应用）',
                                    style: ts(7.5, color: subColor),
                                  ),
                                TextSpan(
                                  text: ' · GPU $gpuText',
                                  style: ts(9, color: subColor),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 4, right: 4),
                        child: Row(
                          children: [
                            Text(
                              'RAM',
                              style: ts(
                                9,
                                w: FontWeight.w600,
                                color: labelColor,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Expanded(child: memBar(3.5)),
                            const SizedBox(width: 5),
                            Text(
                              _bytes(appMem),
                              style: ts(
                                9.5,
                                w: FontWeight.w600,
                                color: valueColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (snap != null && !snap.hasNative)
                        Padding(
                          padding: const EdgeInsets.only(top: 3, right: 4),
                          child: Text(
                            '仅 Android 支持完整指标',
                            textAlign: TextAlign.right,
                            style: ts(8.5, color: subColor),
                          ),
                        ),
                    ]
                  : [
                      Row(
                        children: [
                          const Icon(
                            LucideIcons.gauge,
                            size: 13,
                            color: accent,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              '性能监控',
                              style: ts(
                                11.5,
                                w: FontWeight.w700,
                                color: valueColor,
                              ),
                            ),
                          ),
                          Text('可拖动', style: ts(9, color: subColor)),
                          const SizedBox(width: 2),
                          Semantics(
                            button: true,
                            label: '关闭性能监控',
                            child: GestureDetector(
                              key: const ValueKey('dev-perf-close'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () =>
                                  AppScope.read(context).setDevFps(false),
                              child: const Padding(
                                padding: EdgeInsets.all(4),
                                child: Icon(
                                  LucideIcons.x,
                                  size: 13,
                                  color: subColor,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      metric('FPS', fpsText, color: accent, top: 6),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          'UI ${_uiMs.toStringAsFixed(1)}ms · 光栅 ${_rasterMs.toStringAsFixed(1)}ms',
                          textAlign: TextAlign.right,
                          style: ts(9.5, color: subColor),
                        ),
                      ),
                      metric('CPU', cpuText, color: accent, top: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          cpuSubText,
                          style: ts(9.5, color: subColor),
                        ),
                      ),
                      metric('GPU', gpuText, color: accent, top: 4),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Divider(
                          height: 1,
                          thickness: 0.6,
                          color: Color(0x26FFFFFF),
                        ),
                      ),
                      metric('内存', memTitle, top: 0),
                      const SizedBox(height: 5),
                      memBar(),
                      const SizedBox(height: 1),
                      memLegendRow('本应用', _bytes(appMem), accent),
                      memLegendRow('其他应用和系统', _bytes(otherMem), otherMemColor),
                      memLegendRow('空闲', _bytes(freeMem), freeMemColor),
                      if (snap != null && !snap.hasNative)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(
                            'CPU / GPU / 内存仅 Android 端支持',
                            textAlign: TextAlign.right,
                            style: ts(9, color: subColor),
                          ),
                        ),
                    ],
            ),
          ),
        ),
      ),
    );
  }
}
