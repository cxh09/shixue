import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'state.dart';
import 'theme.dart';
import 'widgets.dart';

/// 「设备类型」设置页：电脑模式开关（与开发者选项里的电脑模式是同一个开关）。
class DeviceTypeSheet extends StatelessWidget {
  final AppState app;
  const DeviceTypeSheet(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    final on = app.pcActive;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CardBox(
          key: const ValueKey('device-type-card'),
          padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.a(0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  LucideIcons.monitorSmartphone,
                  size: 21,
                  color: accent.hex,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '电脑模式',
                      style: ts(15, w: FontWeight.w700, color: C.strong),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      on
                          ? '当前按电脑端方式运行：隐藏「拍摄」，图片 / 文档走本地选择，并提供「手机联动」扫码入口；手机联动服务已自动常驻开启。'
                          : '当前按手机端方式运行：支持拍照、相册与文档上传。开启电脑模式后，将按电脑端交互运行并自动开启手机联动服务。',
                      style: ts(12, color: C.text3, h: 1.6),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ToggleSwitch(
                  key: const ValueKey('device-type-pc-switch'),
                  value: on,
                  label: '电脑模式',
                  onChanged: (v) => app.setPcMode(v),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('开启后会有什么变化', style: ts(13, w: FontWeight.w700, color: C.text)),
              const SizedBox(height: 8),
              _bullet('答疑 / 批改的加号面板：隐藏「拍摄」，改为「手机联动」扫码传图 / 文件。'),
              _bullet('开启电脑模式即默认开启手机联动服务：手机同 WiFi 扫码后可直接传文字、图片、文档，发送即同步到电脑。'),
              _bullet('关闭二维码窗口不会断开连接，手机可继续发送；关闭电脑模式时才会停止服务。'),
              _bullet('设备能力表按电脑端展示；关闭后恢复手机端行为。设置会被保留，下次启动继续生效。'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _bullet(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                color: C.text3,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: ts(12, color: C.text2, h: 1.6))),
        ],
      ),
    );
  }
}
