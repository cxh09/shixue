export 'phone_sync_html.dart';

import 'package:flutter/widgets.dart';

import 'models.dart';
import 'phone_sync_html.dart';

/// Web 端占位：手机联动仅用于桌面端（dart:io）。
class PhoneSyncResult {
  final List<String> images = <String>[];
  final List<PickedDoc> docs = <PickedDoc>[];
  String? text;
  bool get isEmpty => true;
  int get count => 0;
}

class PhoneSyncServer {
  PhoneSyncServer({
    String? token,
    void Function(PhoneSyncItem item)? onItem,
    this.onDelete,
    this.conversationProvider,
    this.sessionsProvider,
    this.onSelectSession,
    this.onNewSession,
    this.configProvider,
    this.configSaver,
    this.chatHandler,
    this.title = '手机联动',
    this.allowImages = true,
    this.allowFiles = true,
    this.allowText = true,
    this.maxImages = 9,
  }) : token = token ?? '',
       onItem = onItem ?? ((_) {});
  final String token;
  void Function(PhoneSyncItem item) onItem;
  void Function(String id, String key)? onDelete;
  final String Function()? conversationProvider;
  final String Function()? sessionsProvider;
  final void Function(String id)? onSelectSession;
  final VoidCallback? onNewSession;
  final String Function()? configProvider;
  final String? Function(Map<String, dynamic> data)? configSaver;
  final Future<String> Function(List<Map<String, dynamic>> messages)?
      chatHandler;
  final String title;
  final bool allowImages;
  final bool allowFiles;
  final bool allowText;
  final int maxImages;
  String? get url => null;
  String? get ip => null;
  List<String> get ips => const [];
  Future<String> start() async => throw UnsupportedError('phone sync is desktop only');
  Future<void> stop() async {}
  Future<void> refreshIps() async {}
  void switchIp(String ip) {}
  VoidCallback attachListeners({
    required void Function(PhoneSyncItem item) onItem,
    void Function(String id, String key)? onDelete,
  }) =>
      () {};
}

/// 底层错误转用户可读文案；占位实现直接返回原文。
String formatSyncError(Object e) => e.toString();

List<String> sortLanIps(List<String> all) => const [];

Future<PhoneSyncResult?> showPhoneSyncSheet(
  BuildContext context, {
  String title = '手机联动',
  String Function()? conversationProvider,
  String Function()? sessionsProvider,
  void Function(String id)? onSelectSession,
  VoidCallback? onNewSession,
  String Function()? configProvider,
  String? Function(Map<String, dynamic> data)? configSaver,
  Future<String> Function(List<Map<String, dynamic>> messages)? chatHandler,
  int maxImages = 9,
  bool allowImages = true,
  bool allowFiles = true,
  bool allowText = true,
  bool closeOnFirst = true,
  ValueChanged<PhoneSyncItem>? onItem,
  void Function(String id, String key)? onDelete,
  PhoneSyncServer? server,
}) async =>
    PhoneSyncResult();
