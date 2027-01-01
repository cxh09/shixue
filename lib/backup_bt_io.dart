import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'native.dart';
import 'state.dart';
import 'theme.dart';

/// 蓝牙分享备份弹层（Android）：
/// 两台手机都打开本弹层，接收方点「接收备份」等待，发送方点「发送备份」后
/// 在已配对设备列表中选择接收方即可；传输内容为完整备份（含图片与演示源码）。
Future<void> showBackupBluetoothDialog(BuildContext context, AppState app) {
  if (!Platform.isAndroid) {
    return showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1D1E23),
        title: Text('蓝牙分享备份', style: ts(16, w: FontWeight.w700, color: Colors.white)),
        content: Text(
          '蓝牙互传仅支持 Android 手机之间使用；当前设备请使用二维码或文件备份。',
          style: ts(13, color: Colors.white70, h: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('知道了', style: ts(13, w: FontWeight.w600, color: Colors.white)),
          ),
        ],
      ),
    );
  }
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierColor: const Color(0x80000000),
    builder: (_) => _BackupBtDialog(app: app),
  );
}

String _fmtBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${i == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)} ${units[i]}';
}

String _maskAddress(String addr) {
  final a = addr.trim();
  if (a.length <= 4) return a;
  return '…${a.substring(a.length - 4)}';
}

String _errText(Object e) {
  if (e is PlatformException) {
    final m = (e.message ?? '').trim();
    if (m.isNotEmpty) return m;
  }
  final s = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
  return s.isEmpty ? '蓝牙通信失败，请重试' : s;
}

class _BtDevice {
  final String name;
  final String address;
  const _BtDevice(this.name, this.address);
}

class _BackupBtDialog extends StatefulWidget {
  final AppState app;
  const _BackupBtDialog({Key? key, required this.app}) : super(key: key);

  @override
  State<_BackupBtDialog> createState() => _BackupBtDialogState();
}

class _BackupBtDialogState extends State<_BackupBtDialog>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _needPerm = false;
  bool _supported = true;
  bool _enabled = false;
  String _localName = '';
  List<_BtDevice> _devices = const [];

  /// null | 'send' | 'receive'
  String? _role;
  bool _transferring = false;
  bool _done = false;
  String _phase = 'idle';
  String _message = '';
  String _peer = '';
  int _sent = 0;
  int _total = 0;
  String? _error;
  String _summary = '';

  Timer? _pollTimer;
  bool _polling = false;
  bool _importing = false;
  bool _imported = false;
  String _phaseSince = '';
  int _lastProgress = -1;
  String _lastProgressPhase = '';
  DateTime _progressAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prepare();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _pollTimer = null;
    Native.btCancel();
    Native.keepScreenOn(false);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统蓝牙设置返回后刷新开关与配对列表
    if (state == AppLifecycleState.resumed &&
        !_transferring &&
        _role == null) {
      _refreshInfo();
    }
  }

  Future<void> _prepare() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _needPerm = false;
        _error = null;
      });
    }
    final ok = await Native.btEnsurePermission();
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _loading = false;
        _needPerm = true;
      });
      return;
    }
    await _refreshInfo();
  }

  Future<void> _refreshInfo() async {
    final info = await Native.btInfo();
    if (!mounted) return;
    final rawDevices = info['devices'];
    final devices = <_BtDevice>[];
    if (rawDevices is List) {
      for (final d in rawDevices) {
        if (d is Map) {
          final addr = (d['address'] ?? '').toString();
          if (addr.isEmpty) continue;
          final name = (d['name'] ?? '').toString().trim();
          devices.add(_BtDevice(name.isEmpty ? '未命名设备' : name, addr));
        }
      }
    }
    setState(() {
      _loading = false;
      _needPerm = info['permission'] != true;
      _supported = info['supported'] == true;
      _enabled = info['enabled'] == true;
      _localName = (info['name'] ?? '').toString();
      _devices = devices;
    });
  }

  void _resetTransfer() {
    _pollTimer?.cancel();
    _pollTimer = null;
    Native.btCancel();
    Native.keepScreenOn(false);
    if (!mounted) return;
    setState(() {
      _transferring = false;
      _done = false;
      _phase = 'idle';
      _message = '';
      _peer = '';
      _sent = 0;
      _total = 0;
      _error = null;
      _summary = '';
      _importing = false;
      _imported = false;
      _phaseSince = '';
      _lastProgress = -1;
      _lastProgressPhase = '';
      _progressAt = DateTime.now();
    });
  }

  void _selectSend() {
    setState(() {
      _role = 'send';
      _error = null;
    });
    _refreshInfo();
  }

  void _backToRoles() {
    _resetTransfer();
    setState(() {
      _role = null;
      _error = null;
    });
    _refreshInfo();
  }

  Future<void> _beginSend(_BtDevice d) async {
    _pollTimer?.cancel();
    final content = widget.app.buildBackupJson();
    if (!mounted) return;
    setState(() {
      _role = 'send';
      _transferring = true;
      _done = false;
      _error = null;
      _summary = '';
      _phase = 'preparing';
      _phaseSince = 'preparing';
      _message = '正在准备备份…';
      _peer = d.name;
      _sent = 0;
      _total = content.length;
      _importing = false;
      _imported = false;
    });
    try {
      await Native.keepScreenOn(true);
      // 原生端会先 gzip 再发送（含图片的备份体积可降到约 1/3），这里传原文即可
      await Native.btSend(d.address, content);
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      Native.keepScreenOn(false);
      setState(() {
        _transferring = false;
        _error = _errText(e);
      });
    }
  }

  Future<void> _beginReceive() async {
    _pollTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _role = 'receive';
      _transferring = true;
      _done = false;
      _error = null;
      _summary = '';
      _phase = 'listening';
      _phaseSince = 'listening';
      _message = '等待发送方连接…';
      _peer = '';
      _sent = 0;
      _total = 0;
      _importing = false;
      _imported = false;
    });
    try {
      await Native.keepScreenOn(true);
      await Native.btReceiveStart();
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      Native.keepScreenOn(false);
      setState(() {
        _transferring = false;
        _error = _errText(e);
      });
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _poll(),
    );
    _poll();
  }

  Future<void> _poll() async {
    if (_polling || !_transferring) return;
    _polling = true;
    try {
      final p = await Native.btPoll();
      if (!mounted || !_transferring) return;
      final phase = (p['phase'] ?? 'idle').toString();
      final msg = (p['message'] ?? '').toString();
      final peer = (p['peer'] ?? '').toString();
      final sent = (p['sent'] as num?)?.toInt() ?? 0;
      final total = (p['total'] as num?)?.toInt() ?? 0;
      final hasReceived = p['hasReceived'] == true;

      if (phase != _phase || sent != _lastProgress || phase != _lastProgressPhase) {
        _phase = phase;
        _phaseSince = DateTime.now().toIso8601String();
        _lastProgress = sent;
        _lastProgressPhase = phase;
        _progressAt = DateTime.now();
      }
      if (mounted) {
        setState(() {
          _message = msg.isNotEmpty ? msg : _message;
          if (peer.isNotEmpty) _peer = peer;
          _sent = sent;
          _total = total;
        });
      }

      // 等待连接 / 建连超时，避免无限转圈
      final since = DateTime.tryParse(_phaseSince);
      final waited = since == null
          ? Duration.zero
          : DateTime.now().difference(since);
      if (phase == 'listening' && waited > const Duration(seconds: 120)) {
        await Native.btCancel();
        if (!mounted) return;
        _pollTimer?.cancel();
        Native.keepScreenOn(false);
        setState(() {
          _transferring = false;
          _error = '等待超时：请确认对方已点击「发送备份」并选择本机后重试';
        });
        return;
      }
      if (phase == 'connecting' && waited > const Duration(seconds: 30)) {
        await Native.btCancel();
        if (!mounted) return;
        _pollTimer?.cancel();
        Native.keepScreenOn(false);
        setState(() {
          _transferring = false;
          _error = '连接超时：请确认接收方已点击「接收备份」且两台手机距离较近';
        });
        return;
      }
      // 长时间没有任何进度变化（对端消失 / 蓝牙链路卡死）：主动中止，
      // 避免「连接中 / 传输中」永远转圈（原生 socket 无读超时）
      if ((phase == 'sending' || phase == 'receiving' || phase == 'connecting') &&
          DateTime.now().difference(_progressAt) > const Duration(seconds: 100)) {
        await Native.btCancel();
        if (!mounted) return;
        _pollTimer?.cancel();
        Native.keepScreenOn(false);
        setState(() {
          _transferring = false;
          _error = '传输超时：请让两台手机靠近并停留在当前页面后重试';
        });
        return;
      }

      if (phase == 'error') {
        _pollTimer?.cancel();
        Native.keepScreenOn(false);
        if (mounted) {
          setState(() {
            _transferring = false;
            _error = msg.isNotEmpty ? msg : '蓝牙传输失败，请重试';
          });
        }
        return;
      }

      if (phase == 'done') {
        if (_role == 'receive' && !_imported && !_importing) {
          if (!hasReceived) return;
          _importing = true;
          await _finishReceive();
          return;
        }
        if (_role == 'send') {
          _pollTimer?.cancel();
          Native.keepScreenOn(false);
          if (mounted) {
            setState(() {
              _transferring = false;
              _done = true;
              _message = '发送完成';
            });
          }
        }
      }
    } catch (_) {
      // 轮询偶发失败不打断，等待下一次
    } finally {
      _polling = false;
    }
  }

  Future<void> _finishReceive() async {
    String? text;
    try {
      text = await Native.btTakeReceived();
    } catch (_) {
      text = null;
    }
    if (text == null || text.isEmpty) {
      _pollTimer?.cancel();
      Native.keepScreenOn(false);
      if (mounted) {
        setState(() {
          _transferring = false;
          _importing = false;
          _error = '接收到的备份为空或已失效，请重试';
        });
      }
      return;
    }
    // 追加一次最小结构校验：原生只检查了 magis/crc，这里确认是拾学备份 JSON
    if (!text.contains('"shixue-ai"') && !text.contains('shixue-ai')) {
      _pollTimer?.cancel();
      Native.keepScreenOn(false);
      if (mounted) {
        setState(() {
          _transferring = false;
          _importing = false;
          _error = '备份校验失败，未写入本机数据';
        });
      }
      return;
    }
    final ok = await widget.app.importBackupText(text);
    _imported = true;
    _pollTimer?.cancel();
    Native.keepScreenOn(false);
    if (!mounted) return;
    if (ok) {
      setState(() {
        _transferring = false;
        _done = true;
        _importing = false;
        _message = '备份已恢复';
        _summary =
            '批改记录 ${widget.app.history.length} 条 · '
            '答疑会话 ${widget.app.askSessions.length} 个 · '
            '演示收藏 ${widget.app.htmlFavs.length} 个';
      });
    } else {
      setState(() {
        _transferring = false;
        _importing = false;
        _error = '备份校验失败，未写入本机数据';
      });
    }
  }

  Widget _header() {
    return Row(
      children: [
        const Icon(LucideIcons.bluetooth, size: 19, color: Colors.white70),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '蓝牙分享备份',
            style: ts(16, w: FontWeight.w700, color: Colors.white),
          ),
        ),
        GestureDetector(
          key: const ValueKey('backup-bt-close'),
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).pop(),
          child: const Padding(
            padding: EdgeInsets.all(4),
            child: Icon(LucideIcons.circleX, size: 20, color: Colors.white54),
          ),
        ),
      ],
    );
  }

  Widget _note(String text) => Text(
    text,
    textAlign: TextAlign.center,
    style: ts(11.5, color: Colors.white38, h: 1.55),
  );

  Widget _primaryBtn({
    required String label,
    required VoidCallback? onTap,
    Key? key,
    bool ghost = false,
  }) {
    final enabled = onTap != null;
    return SizedBox(
      width: double.infinity,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: ghost
                ? Colors.white.withOpacity(0.06)
                : Colors.white.withOpacity(enabled ? 0.92 : 0.35),
            borderRadius: BorderRadius.circular(12),
            border: ghost ? Border.all(color: Colors.white24) : null,
          ),
          child: Text(
            label,
            style: ts(
              13.5,
              w: FontWeight.w700,
              color: ghost
                  ? Colors.white70
                  : (enabled
                        ? const Color(0xFF17181C)
                        : const Color(0x8817181C)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _roleTile({
    required Key key,
    required IconData icon,
    required String title,
    required String sub,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 18, color: Colors.white),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: ts(14, w: FontWeight.w700, color: Colors.white)),
                  const SizedBox(height: 2),
                  Text(sub, style: ts(11.5, color: Colors.white54, h: 1.4)),
                ],
              ),
            ),
            const Icon(LucideIcons.chevronRight, size: 17, color: Colors.white38),
          ],
        ),
      ),
    );
  }

  List<Widget> _body() {
    if (_loading) {
      return const [
        SizedBox(height: 10),
        Center(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 36),
            child: SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
          ),
        ),
      ];
    }
    if (_needPerm) {
      return [
        const SizedBox(height: 8),
        const Icon(LucideIcons.circleAlert, size: 36, color: Colors.white38),
        const SizedBox(height: 10),
        Text(
          '需要附近设备权限（蓝牙）才能使用蓝牙互传',
          key: const ValueKey('backup-bt-need-perm'),
          textAlign: TextAlign.center,
          style: ts(13, color: Colors.white70, h: 1.5),
        ),
        const SizedBox(height: 12),
        _primaryBtn(
          key: const ValueKey('backup-bt-retry-perm'),
          label: '授予权限',
          onTap: _prepare,
        ),
      ];
    }
    if (!_supported) {
      return [
        const SizedBox(height: 8),
        const Icon(LucideIcons.bluetooth, size: 36, color: Colors.white38),
        const SizedBox(height: 10),
        Text(
          '当前设备不支持蓝牙互传，请使用二维码或文件备份。',
          key: const ValueKey('backup-bt-unsupported'),
          textAlign: TextAlign.center,
          style: ts(13, color: Colors.white70, h: 1.5),
        ),
      ];
    }
    if (!_enabled) {
      return [
        const SizedBox(height: 8),
        const Icon(LucideIcons.bluetooth, size: 36, color: Colors.white38),
        const SizedBox(height: 10),
        Text(
          '蓝牙未开启，请先打开系统蓝牙后再继续。',
          key: const ValueKey('backup-bt-disabled'),
          textAlign: TextAlign.center,
          style: ts(13, color: Colors.white70, h: 1.5),
        ),
        const SizedBox(height: 12),
        _primaryBtn(
          key: const ValueKey('backup-bt-open-settings'),
          label: '打开蓝牙设置',
          onTap: () async {
            await Native.btOpenSettings();
          },
        ),
      ];
    }

    if (_done) {
      return [
        const SizedBox(height: 8),
        const Icon(LucideIcons.circleCheck, size: 40, color: Color(0xFF5CD693)),
        const SizedBox(height: 10),
        Text(
          _role == 'receive' ? '备份已恢复' : '发送完成',
          key: const ValueKey('backup-bt-done'),
          textAlign: TextAlign.center,
          style: ts(15, w: FontWeight.w700, color: Colors.white),
        ),
        if (_summary.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            _summary,
            key: const ValueKey('backup-bt-summary'),
            textAlign: TextAlign.center,
            style: ts(12.5, color: Colors.white70, h: 1.5),
          ),
        ],
        const SizedBox(height: 8),
        _note('备份已写入本机存储；API Key 保留本机原有配置。'),
        const SizedBox(height: 14),
        _primaryBtn(
          key: const ValueKey('backup-bt-done-close'),
          label: '完成',
          onTap: () => Navigator.of(context).pop(),
        ),
      ];
    }

    if (_transferring) {
      final double? ratio = _total > 0
          ? (_sent / _total).clamp(0.0, 1.0).toDouble()
          : null;
      final label = _phase == 'listening'
          ? '等待发送方连接…'
          : _phase == 'connecting'
          ? '正在连接…'
          : _message.isNotEmpty
          ? _message
          : '传输中…';
      return [
        const SizedBox(height: 6),
        Icon(
          _role == 'receive' ? LucideIcons.download : LucideIcons.upload,
          size: 34,
          color: Colors.white70,
        ),
        const SizedBox(height: 10),
        Text(
          label,
          key: const ValueKey('backup-bt-phase'),
          textAlign: TextAlign.center,
          style: ts(14, w: FontWeight.w700, color: Colors.white),
        ),
        if (_peer.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            _role == 'send' ? '接收方：$_peer' : '发送方：$_peer',
            style: ts(12, color: Colors.white54),
          ),
        ],
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            key: const ValueKey('backup-bt-progress'),
            value: _role == 'receive' && _phase == 'listening' ? null : ratio,
            minHeight: 6,
            backgroundColor: Colors.white.withOpacity(0.10),
            valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
          ),
        ),
        const SizedBox(height: 8),
        if (_total > 0)
          Text(
            '已传输 ${_fmtBytes(_sent)} / ${_fmtBytes(_total)}'
            '${ratio != null ? ' · ${(ratio * 100).round()}%' : ''}',
            key: const ValueKey('backup-bt-bytes'),
            textAlign: TextAlign.center,
            style: ts(12, color: Colors.white60),
          ),
        const SizedBox(height: 8),
        _note(
          _role == 'receive'
              ? (_localName.isNotEmpty
                    ? '本机名称「$_localName」；请让另一台手机选择「发送备份」，并在设备列表中选择本机。两台手机需先在系统蓝牙中完成配对。'
                    : '请让另一台手机选择「发送备份」，并在设备列表中选择本机。两台手机需先在系统蓝牙中完成配对。')
              : '请保持两台手机靠近并停留在当前页面；备份含图片与演示源码，传输期间请勿锁屏。',
        ),
        const SizedBox(height: 12),
        _primaryBtn(
          key: const ValueKey('backup-bt-cancel'),
          label: '取消',
          ghost: true,
          onTap: _resetTransfer,
        ),
      ];
    }

    if (_error != null) {
      return [
        const SizedBox(height: 8),
        const Icon(LucideIcons.circleAlert, size: 36, color: Color(0xFFFF7B75)),
        const SizedBox(height: 10),
        Text(
          _error!,
          key: const ValueKey('backup-bt-error'),
          textAlign: TextAlign.center,
          style: ts(13, color: Colors.white70, h: 1.5),
        ),
        const SizedBox(height: 14),
        _primaryBtn(
          key: const ValueKey('backup-bt-retry'),
          label: '重试',
          onTap: () {
            final role = _role;
            final err = _error;
            _error = null;
            // 发送失败回到设备列表重新选设备；接收失败直接重新监听
            if (role == 'receive') {
              _beginReceive();
            } else {
              setState(() {});
              if (err != null) _refreshInfo();
            }
          },
        ),
        const SizedBox(height: 8),
        _primaryBtn(
          key: const ValueKey('backup-bt-back-roles'),
          label: '返回选择其他方式',
          ghost: true,
          onTap: _backToRoles,
        ),
      ];
    }

    if (_role == null) {
      return [
        const SizedBox(height: 4),
        _note(
          '两台手机都需安装拾学 AI、打开蓝牙并先在系统蓝牙中完成配对。'
          '备份始终包含图片与 HTML 演示源码（不含 API Key），体积较大时传输需稍等。',
        ),
        const SizedBox(height: 14),
        _roleTile(
          key: const ValueKey('backup-bt-send-role'),
          icon: LucideIcons.upload,
          title: '发送备份',
          sub: '从本机已配对设备中选择接收方并发送完整备份',
          onTap: _selectSend,
        ),
        const SizedBox(height: 10),
        _roleTile(
          key: const ValueKey('backup-bt-receive-role'),
          icon: LucideIcons.download,
          title: '接收备份',
          sub: '本机开始等待，接收另一台手机发来的备份并恢复',
          onTap: _beginReceive,
        ),
        if (_devices.isEmpty) ...[
          const SizedBox(height: 10),
          _note('当前没有已配对设备：请到系统蓝牙设置中与另一台手机配对，完成后返回本页。'),
          const SizedBox(height: 8),
          _primaryBtn(
            key: const ValueKey('backup-bt-open-settings-2'),
            label: '打开蓝牙设置',
            ghost: true,
            onTap: () async {
              await Native.btOpenSettings();
            },
          ),
        ],
      ];
    }

    if (_role == 'send') {
      return [
        Row(
          children: [
            GestureDetector(
              key: const ValueKey('backup-bt-send-back'),
              behavior: HitTestBehavior.opaque,
              onTap: _backToRoles,
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(LucideIcons.chevronLeft, size: 18, color: Colors.white70),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '选择接收方（已配对设备）',
              style: ts(13.5, w: FontWeight.w700, color: Colors.white),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_devices.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Column(
              children: [
                const Icon(LucideIcons.bluetoothSearching, size: 34, color: Colors.white38),
                const SizedBox(height: 10),
                Text(
                  '没有已配对设备',
                  key: const ValueKey('backup-bt-no-devices'),
                  style: ts(13.5, w: FontWeight.w600, color: Colors.white70),
                ),
                const SizedBox(height: 6),
                _note('请先到系统蓝牙设置中与另一台手机完成配对，再回来刷新。'),
                const SizedBox(height: 12),
                _primaryBtn(
                  key: const ValueKey('backup-bt-open-settings-3'),
                  label: '打开蓝牙设置',
                  ghost: true,
                  onTap: () async {
                    await Native.btOpenSettings();
                  },
                ),
              ],
            ),
          )
        else ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _devices.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final d = _devices[i];
                return GestureDetector(
                  key: ValueKey('backup-bt-device-${d.address}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _beginSend(d),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.05),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      children: [
                        const Icon(LucideIcons.bluetooth, size: 18, color: Colors.white70),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                d.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ts(13.5, w: FontWeight.w600, color: Colors.white),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '已配对设备 ${_maskAddress(d.address)}',
                                style: ts(11.5, color: Colors.white38),
                              ),
                            ],
                          ),
                        ),
                        const Icon(LucideIcons.chevronRight, size: 17, color: Colors.white38),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          _primaryBtn(
            key: const ValueKey('backup-bt-refresh'),
            label: '刷新已配对设备',
            ghost: true,
            onTap: _refreshInfo,
          ),
        ],
        const SizedBox(height: 8),
        _note('请先在接收方点击「接收备份」开始等待，再在这里选择接收方。'),
      ];
    }

    // role == 'receive' 未处于传输/错误/完成时（理论上直接进入 transferring）
    return [
      const SizedBox(height: 8),
      _primaryBtn(
        key: const ValueKey('backup-bt-receive-start'),
        label: '开始等待接收',
        onTap: _beginReceive,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        decoration: BoxDecoration(
          color: const Color(0xFF1D1E23),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white12),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(),
              const SizedBox(height: 12),
              ..._body(),
            ],
          ),
        ),
      ),
    );
  }
}
