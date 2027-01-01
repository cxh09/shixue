import 'dart:async';
import '../safe_log.dart';
import '../state.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app_nav.dart';
import '../llm.dart';
import '../models.dart';
import '../phone_sync_io.dart'
    if (dart.library.io) '../phone_sync_io.dart'
    if (dart.library.html) '../phone_sync_stub.dart'
    as phoneSync;
import '../store.dart';

extension StateAttachments on AppState {
  /* ---------------- 图片上传 / 手机扫码同步 ---------------- */
  /// 添加图片后的即时提示：未配置 API 时提醒补充
  void stImageHint() {
    if (!settings.ready) {
      stToast('未接入模型', 'warning');
    }
  }

  /// 电脑模式：不再识别设备信息 / 运行平台，完全由开发者选项中的手动开关
  /// （settings.pcMode）控制。开启后所有拍照 / 选图 / 选文档入口
  /// 统一改为弹二维码，由同 WiFi 下的手机扫码上传。
  bool get pcActive => settings.pcMode;


  void setPhoneSyncActive(bool v) {
    if (phoneSyncActive == v) return;
    phoneSyncActive = v;
    stChanged();
  }

  /// 电脑端最近对话摘要（供手机扫码页同步展示；不含图片 base64）
  String phoneSyncConversationJson() {
    final src = tab == 'ask'
        ? ask.messages
        : (single.chat.isNotEmpty ? single.chat : ask.messages);
    final recent = src.length > 20 ? src.sublist(src.length - 20) : src;
    final list = <Map<String, String>>[];
    for (final m in recent) {
      var t = m.text.trim();
      if (t.isEmpty) {
        if (m.image.isNotEmpty) {
          t = '[图片]';
        } else if (m.docName.isNotEmpty) {
          t = '[文档] ${m.docName}';
        } else {
          continue;
        }
      }
      if (t.length > 600) t = '${t.substring(0, 600)}…';
      list.add({'role': m.role == 'user' ? 'user' : 'ai', 'text': t});
    }
    return phoneSync.encodePhoneSyncConversation(list);
  }

  /// 电脑端答疑会话列表（供手机联动页「对话切换」抽屉展示）
  String phoneSyncSessionsJson() {
    stSyncAskRef();
    final list = askSessions.toList()..sort(stCompareAskSession);
    return jsonEncode({
      'sessions': [
        for (final s in list)
          if (AskSession.hasUser(s.messages) || s.id == currentAskId)
            {'id': s.id, 'title': s.title, 'current': s.id == currentAskId},
      ],
    });
  }

  /// 手机联动页选择会话：切换电脑端答疑会话
  void phoneSyncSelectSession(String id) => openAskSession(id);

  /// 手机联动页新建对话
  void phoneSyncNewSession() => newAskSession();

  /// 手机联动页直接对话：由电脑端代理请求 AI（网页端独立收发，无需电脑端同步会话）
  Future<String> phoneSyncChat(List<Map<String, dynamic>> messages) async {
    if (!settings.llmReady) {
      throw StateError('电脑端尚未配置 AI 模型，请先在「API 配置」中填写');
    }
    final out = <Map<String, dynamic>>[
      {
        'role': 'system',
        'content':
            '你是「拾学 AI」，面向中国高中生的学习答疑助手。'
            '回答要求：用中文；先给结论或关键步骤，再分步解释；条理清晰，适当分点；'
            '篇幅适中（一般 150~400 字）；可使用简洁的 Markdown 排版；不确定的内容不要编造。'
            '只输出回答正文，不要输出 HTML 代码块或工具调用标记。',
      },
    ];
    var hasImage = false;
    final slice = messages.length > 16
        ? messages.sublist(messages.length - 16)
        : messages;
    for (final raw in slice) {
      final isUser = raw['role'].toString() == 'user';
      final text = (raw['text'] ?? '').toString().trim();
      final imgs = <String>[];
      if (isUser && raw['images'] is List) {
        for (final u in raw['images'] as List) {
          final s = u.toString();
          if (s.startsWith('data:image/') && s.contains(';base64,')) {
            imgs.add(s);
          }
        }
      }
      if (text.isEmpty && imgs.isEmpty) continue;
      if (isUser && imgs.isNotEmpty) {
        hasImage = true;
        out.add({
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text': text.isEmpty ? '请查看这张图片并解答。' : text,
            },
            for (final u in imgs.take(9))
              {
                'type': 'image_url',
                'image_url': {'url': u},
              },
          ],
        });
      } else {
        out.add({
          'role': isUser ? 'user' : 'assistant',
          'content': text.isEmpty ? '（图片）' : text,
        });
      }
    }
    if (out.length <= 1) throw const FormatException('消息不能为空');
    final model = hasImage && settings.llmVisionModel.trim().isNotEmpty
        ? settings.llmVisionModel.trim()
        : settings.llmModel.trim();
    try {
      final reply = await Llm.chat(
        settings,
        out,
        model: model,
        temperature: 0.5,
        timeout: 150,
        stream: false,
      );
      final t = reply.trim();
      return t.isEmpty ? '（模型没有返回内容，请重试）' : t;
    } on LlmException catch (e) {
      throw StateError(e.message);
    } catch (e) {
      throw StateError(errText(e, max: 120));
    }
  }

  /// 手机联动页「API 配置」：返回当前模型接入配置（不回传完整 Key，只给掩码提示）
  String phoneSyncConfigJson() {
    final key = settings.llmKey.trim();
    final hint = key.isEmpty
        ? ''
        : (key.length <= 4
              ? '••••'
              : '••••${key.substring(key.length - 4)}');
    return jsonEncode({
      'ok': true,
      'baseUrl': settings.llmBaseUrl,
      'model': settings.llmModel,
      'visionModel': settings.llmVisionModel,
      'hasKey': key.isNotEmpty,
      'keyHint': hint,
      'thinking': settings.llmThinking,
      'webSearch': settings.llmWebSearch,
    });
  }

  /// 手机联动页「API 配置」：远程保存模型接入配置。
  /// 成功返回 null，失败返回可直接展示给用户的错误文案。
  String? phoneSyncSaveConfig(Map<String, dynamic> data) {
    final base = (data['baseUrl'] ?? '').toString().trim();
    final key = (data['apiKey'] ?? '').toString().trim();
    final model = (data['model'] ?? '').toString().trim();
    final vision = (data['visionModel'] ?? '').toString().trim();
    if (base.isEmpty) return '请填写接口地址';
    final uri = Uri.tryParse(base);
    if (uri == null || uri.host.isEmpty) return '接口地址格式不正确';
    if (model.isEmpty) return '请填写模型名称';
    if (key.isEmpty && settings.llmKey.trim().isEmpty) return '请填写 API Key';
    if (AppState.isInsecureUrl(base)) {
      return '明文 HTTP 仅允许本机回环地址，请改用 HTTPS 地址';
    }
    settings.llmBaseUrl = base;
    if (key.isNotEmpty) settings.llmKey = key;
    settings.llmModel = model;
    settings.llmVisionModel = vision;
    if (data['thinking'] is bool) {
      settings.llmThinking = data['thinking'] as bool;
    }
    if (data['webSearch'] is bool) {
      settings.llmWebSearch = data['webSearch'] as bool;
    }
    stSaveAll();
    stRefreshStats();
    stChanged();
    stToast('已从手机更新 API 配置', 'success');
    return null;
  }

  /// 把手机同步来的文字追加到当前页输入框（非批改页统一落到答疑输入框，避免内容丢失）
  void stAppendSyncedText(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return;
    if (tab == 'correct') {
      single.input = single.input.trim().isEmpty
          ? t
          : '${single.input.trimRight()}\n$t';
    } else {
      ask.input = ask.input.trim().isEmpty
          ? t
          : '${ask.input.trimRight()}\n$t';
    }
  }

  /// 主动同步模式：手机每上传一项就实时应用到当前页面。
  /// 手机端有撤回时按 kind/key 从当前页面已接收的项中移除（只移除匹配的最后一项）。
  @visibleForTesting
  void applyPhoneSyncItem(phoneSync.PhoneSyncItem item) => stApplyPhoneSyncItem(item);

  @visibleForTesting
  void removePhoneSyncItem(String id, String key) =>
      stRemovePhoneSyncItem(id, key);

  void stApplyPhoneSyncItem(phoneSync.PhoneSyncItem item) {
    if (item.kind == 'text' && item.text != null) {
      final target = tab == 'correct' ? '批改输入框' : '答疑输入框';
      stAppendSyncedText(item.text!);
      stChanged();
      stToast('已同步文字到$target', 'success');
      return;
    }
    final img = item.image;
    final bytes = item.bytes;
    if (item.kind == 'image' && img != null) {
      final bool added;
      if (tab == 'correct') {
        // 批改页：只写批改表单，不能回落到答疑待发送区（用户看不见）
        added = stAddSyncedCorrectImage(img);
      } else {
        added = stAddSyncedAskImage(img);
      }
      if (!added) {
        stToast('图片已满（最多 $kSyncedImageLimit 张）', 'warning');
        return;
      }
      stImageHint();
      stChanged();
      stToast(tab == 'correct' ? '已同步图片' : '已同步图片（已加入答疑待发送区）', 'success');
      return;
    }
    if (item.kind == 'file' && bytes != null) {
      // 文档没有批改页表单，统一解析后加入答疑待发送区，并明确提示去向
      stIngestPickedDoc(
        PickedDoc(item.name ?? 'file', Uint8List.fromList(bytes)),
      );
      stToast('已同步文档，可在答疑页发送', 'success');
    }
  }

  /// 手机端「撤回」：从当前页面移除对应项（key 来自手机端）。
  /// 只有真正移除了某项才提示「已撤回」，避免未找到时错误显示成功。
  void stRemovePhoneSyncItem(String id, String key) {
    if (key.isEmpty) return;
    if (key == 'text') {
      // 文字直接追加到输入框，撤回时无法可靠定位，仅提示
      stToast('已撤回（输入框文字请手动删除）', 'default');
      return;
    }
    if (tab == 'correct') {
      if (single.form.qImg.isNotEmpty && stSyncKeyOfImage(single.form.qImg) == key) {
        single.form.qImg = '';
        stSaveAll();
        stChanged();
        stToast('已撤回题目图片', 'success');
        return;
      }
      if (correctMode != 'exam' && tab == 'correct' && single.form.aImg.isNotEmpty &&
          stSyncKeyOfImage(single.form.aImg) == key) {
        single.form.aImg = '';
        stSaveAll();
        stChanged();
        stToast('已撤回答作图片', 'success');
        return;
      }
      final pages = exam.form.pageImages;
      for (var i = pages.length - 1; i >= 0; i--) {
        if (stSyncKeyOfImage(pages[i]) == key) {
          pages.removeAt(i);
          stSaveAll();
          stChanged();
          stToast('已撤回整卷照片', 'success');
          return;
        }
      }
      // 批改页找不到时，再看答疑输入区（手机在电脑切页前发的图片）
    }
    final imgs = ask.pendingImages;
    for (var i = imgs.length - 1; i >= 0; i--) {
      if (stSyncKeyOfImage(imgs[i]) == key) {
        imgs.removeAt(i);
        stChanged();
        stToast('已撤回图片', 'success');
        return;
      }
    }
    for (var i = ask.pendingDocs.length - 1; i >= 0; i--) {
      if (ask.pendingDocs[i].name == key) {
        final d = ask.pendingDocs.removeAt(i);
        stChanged();
        stToast('已撤回 ${d.name}', 'success');
        return;
      }
    }
  }

  static int get kSyncedImageLimit => 9;

  /// 手机同步图片落位：当前在批改页才写入批改表单；否则暂存到待送达区，
  /// 等用户切到批改页（或在手机上就看到缩略图）再处理，避免悄悄写进看不见的表单。
  // 同步图片落位：按当前所在页面决定去处，避免写入用户看不见的表单
  bool stAddSyncedCorrectImage(String img) {
    if (correctMode == 'exam') {
      if (exam.form.pageImages.length >= kSyncedImageLimit) return false;
      exam.form.pageImages.add(img);
      stSaveAll();
      return true;
    }
    if (single.form.qImg.isEmpty) {
      single.form.qImg = img;
      stSaveAll();
      return true;
    }
    if (single.form.aImg.isEmpty) {
      single.form.aImg = img;
      stSaveAll();
      return true;
    }
    return false;
  }

  bool stAddSyncedAskImage(String img) {
    if (ask.pendingImages.length >= kSyncedImageLimit) return false;
    ask.pendingImages.add(img);
    return true;
  }

  /// 与电脑端 PhoneSyncItem.deleteKey 对齐的内容哈希
  static String stSyncKeyOfImage(String dataUrl) {
    var h = 0x811c9dc5;
    for (final c in dataUrl.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16);
  }

  /// 创建常驻手机联动服务：手机端只负责直接传输文字 / 图片 / 文档。
  phoneSync.PhoneSyncServer _createPhoneSyncServer() {
    final custom = debugPhoneSyncServerFactory;
    final s = custom != null
        ? custom()
        : phoneSync.PhoneSyncServer(
            title: '手机联动',
            maxImages: 9,
            conversationProvider: phoneSyncConversationJson,
            sessionsProvider: phoneSyncSessionsJson,
            onSelectSession: phoneSyncSelectSession,
            onNewSession: phoneSyncNewSession,
            configProvider: phoneSyncConfigJson,
            configSaver: phoneSyncSaveConfig,
            chatHandler: phoneSyncChat,
          );
    s.onItem = stOnPersistentPhoneSyncItem;
    s.onDelete = stOnPersistentPhoneSyncDelete;
    return s;
  }

  void stOnPersistentPhoneSyncItem(phoneSync.PhoneSyncItem item) {
    if (stPhoneSyncItemStack.isNotEmpty) {
      stPhoneSyncItemStack.last(item);
      return;
    }
    stApplyPhoneSyncItem(item);
  }

  void stOnPersistentPhoneSyncDelete(String id, String key) {
    if (stPhoneSyncDeleteStack.isNotEmpty) {
      stPhoneSyncDeleteStack.last(id, key);
      return;
    }
    stRemovePhoneSyncItem(id, key);
  }

  /// 按当前电脑模式开关同步常驻服务：开启则自动启动，关闭则停止。
  void stSyncPhoneSyncService() {
    if (stDisposed) return;
    if (settings.pcMode) {
      unawaited(stStartPhoneSyncService());
    } else {
      unawaited(stStopPhoneSyncService());
    }
  }

  Future<void> stStartPhoneSyncService() {
    final running = stPhoneSyncStartingFuture;
    if (running != null) return running;
    final f = stDoStartPhoneSyncService();
    stPhoneSyncStartingFuture = f;
    f.whenComplete(() {
      if (identical(stPhoneSyncStartingFuture, f)) {
        stPhoneSyncStartingFuture = null;
      }
    });
    return f;
  }

  Future<void> stDoStartPhoneSyncService() async {
    if (stDisposed || !settings.pcMode) return;
    final existing = stPhoneSyncServer;
    if (existing != null && existing.url != null) return;
    final s = existing ?? _createPhoneSyncServer();
    stPhoneSyncServer = s;
    try {
      await s.start();
      if (stDisposed || !settings.pcMode) {
        await s.stop();
        if (identical(stPhoneSyncServer, s)) stPhoneSyncServer = null;
        return;
      }
      phoneSyncError = null;
      phoneSyncActive = true;
      stChanged();
    } catch (e) {
      phoneSyncError = phoneSync.formatSyncError(e);
      phoneSyncActive = false;
      if (!stDisposed) stChanged();
    }
  }

  /// 回到前台时刷新网卡地址（WiFi / 热点切换后无需重启服务）
  void stRefreshPhoneSyncIps() {
    final s = stPhoneSyncServer;
    if (s == null || s.url == null) return;
    unawaited(s.refreshIps().then((_) {
      if (!stDisposed && s.url != null && !phoneSyncActive) {
        phoneSyncActive = true;
        stChanged();
      }
    }).catchError((e) {
      logIgnored(e);
    }));
  }

  Future<void> stStopPhoneSyncService() async {
    final pending = stPhoneSyncStartingFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (e) {
        logIgnored(e);
      }
    }
    final s = stPhoneSyncServer;
    stPhoneSyncServer = null;
    final wasActive = phoneSyncActive;
    phoneSyncActive = false;
    phoneSyncError = null;
    if (s != null) {
      try {
        await s.stop();
      } catch (e) {
        logIgnored(e);
      }
    }
    if (!stDisposed) {
      if (wasActive) stChanged();
      // 关闭过程中又切回电脑模式：重新拉起常驻服务
      if (settings.pcMode) unawaited(stStartPhoneSyncService());
    }
  }

  /// 桌面侧边栏 / 顶栏「手机联动」入口：显示二维码弹层。
  /// 服务在开启电脑模式时已默认常驻，关闭该窗口不会断开手机连接。
  Future<void> openPhoneSync() async {
    final ctx = rootNavKey.currentContext;
    if (ctx == null) return;
    if (!settings.pcMode) {
      stToast('请先开启电脑模式', 'warning');
      return;
    }
    final s = stPhoneSyncServer ??= _createPhoneSyncServer();
    // 不阻塞等待启动：弹层自己会在服务不可用时显示错误原因与重试按钮
    if (s.url == null) unawaited(stStartPhoneSyncService());
    await phoneSync.showPhoneSyncSheet(
      ctx,
      title: '手机联动',
      maxImages: 9,
      closeOnFirst: false,
      server: s,
    );
    // 若在弹层里点重试后启动成功，关闭窗口时同步常驻状态
    if (!stDisposed && settings.pcMode && s.url != null) {
      if (!phoneSyncActive || phoneSyncError != null) {
        phoneSyncActive = true;
        phoneSyncError = null;
        stChanged();
      }
    }
  }

  /// 桌面端弹二维码并等待手机上传，返回收集结果（复用常驻服务，关闭窗口不断连）
  Future<phoneSync.PhoneSyncResult?> desktopPhoneSync({
    required String title,
    int maxImages = 1,
    bool allowImages = true,
    bool allowFiles = true,
    bool allowText = true,
    bool closeOnFirst = true,
    ValueChanged<phoneSync.PhoneSyncItem>? onItem,
    void Function(String id, String key)? onDelete,
  }) async {
    final ctx = rootNavKey.currentContext;
    if (ctx == null) {
      stToast('无法打开同步窗口', 'warning');
      return null;
    }
    final s = stPhoneSyncServer ??= _createPhoneSyncServer();
    if (s.url == null) unawaited(stStartPhoneSyncService());
    // 只登记本次窗口需要的回调，关闭时按引用移除，不破坏其它仍在跑的流程
    void itemCb(phoneSync.PhoneSyncItem item) => onItem?.call(item);
    void deleteCb(String id, String key) => onDelete?.call(id, key);
    stPhoneSyncItemStack.add(itemCb);
    stPhoneSyncDeleteStack.add(deleteCb);
    try {
      return await phoneSync.showPhoneSyncSheet(
        ctx,
        title: title,
        maxImages: maxImages,
        allowImages: allowImages,
        allowFiles: allowFiles,
        allowText: allowText,
        closeOnFirst: closeOnFirst,
        server: s,
      );
    } finally {
      stPhoneSyncItemStack.remove(itemCb);
      stPhoneSyncDeleteStack.remove(deleteCb);
      if (!stDisposed && settings.pcMode && s.url != null && !phoneSyncActive) {
        phoneSyncActive = true;
        phoneSyncError = null;
        stChanged();
      }
    }
  }

  Future<void> pickSingleImage(
    bool isQuestion, {
    String source = 'gallery',
  }) async {
    try {
      String? data;
      phoneSync.PhoneSyncResult? synced;
      if (pcActive) {
        // 手机上传第一张图即写入对应表单并自动关闭弹层（单图场景）
        var handled = false;
        synced = await desktopPhoneSync(
          title: isQuestion ? '扫码上传题目图片' : '扫码上传作答图片',
          maxImages: 1,
          onItem: (item) {
            if (item.kind == 'image' && item.image != null) {
              if (isQuestion) {
                single.form.qImg = item.image!;
              } else {
                single.form.aImg = item.image!;
              }
              stImageHint();
              stSaveAll();
              handled = true;
              stChanged();
              stToast('已添加图片', 'success');
            } else if (item.kind == 'text' && item.text != null) {
              stAppendSyncedText(item.text!);
              handled = true;
              stChanged();
              stToast('已同步文字', 'success');
            } else if (item.kind == 'file' && item.bytes != null) {
              stIngestPickedDoc(
                PickedDoc(item.name ?? 'file', Uint8List.fromList(item.bytes!)),
              );
            }
          },
          onDelete: stRemovePhoneSyncItem,
        );
        if (handled) return;
        if (synced == null) return;
        if (synced.images.isNotEmpty) data = synced.images.first;
        if (synced.text != null) stAppendSyncedText(synced.text!);
        for (final doc in synced.docs) {
          stIngestPickedDoc(doc);
        }
      } else {
        data = await AppStore.pickImage(source);
      }
      if (data != null && data.isNotEmpty) {
        if (isQuestion) {
          single.form.qImg = data;
        } else {
          single.form.aImg = data;
        }
        stImageHint();
        stSaveAll();
        stToast('已添加图片', 'success');
      } else if (synced != null &&
          synced.text != null &&
          synced.text!.trim().isNotEmpty) {
        stChanged();
        stToast('已同步文字', 'success');
      }
    } catch (e) {
      stToast('图片读取失败', 'warning');
    }
  }

  /// 整卷拍照：最多 9 张，超限提示。
  Future<void> pickExamImages({String source = 'gallery'}) async {
    try {
      if (pcActive) {
        final remain = 9 - exam.form.pageImages.length;
        if (remain <= 0) {
          stToast('最多9张', 'warning');
          return;
        }
        var added = 0;
        final r = await desktopPhoneSync(
          title: '手机联动 · 整卷拍照',
          maxImages: remain,
          closeOnFirst: false,
          onItem: (item) {
            if (item.kind == 'image' && item.image != null) {
              final pages = exam.form.pageImages;
              if (pages.length >= 9) return;
              pages.add(item.image!);
              added++;
              stImageHint();
              stSaveAll();
              stChanged();
              stToast('已添加', 'success');
            } else if (item.kind == 'text' && item.text != null) {
              stAppendSyncedText(item.text!);
              stChanged();
              stToast('已同步文字', 'success');
            } else if (item.kind == 'file' && item.bytes != null) {
              stIngestPickedDoc(
                PickedDoc(item.name ?? 'file', Uint8List.fromList(item.bytes!)),
              );
            }
          },
          onDelete: stRemovePhoneSyncItem,
        );
        if (added > 0) {
          stChanged();
          return;
        }
        if (r == null || r.isEmpty) return;
        for (final img in r.images) {
          if (exam.form.pageImages.length >= 9) break;
          exam.form.pageImages.add(img);
        }
        if (r.text != null) stAppendSyncedText(r.text!);
        for (final doc in r.docs) {
          stIngestPickedDoc(doc);
        }
        stImageHint();
        stToast('已添加', 'success');
        stChanged();
        return;
      }
      final List<String> data;
      if (source == 'camera' || AppStore.debugPickImage != null) {
        final d = await AppStore.pickImage(source);
        data = d == null || d.isEmpty ? const [] : [d];
      } else {
        data = await AppStore.pickMultiImages();
      }
      if (data.isEmpty) return;
      final remain = 9 - exam.form.pageImages.length;
      if (remain <= 0) {
        stToast('最多9张', 'warning');
        return;
      }
      for (final d in data.take(remain)) {
        exam.form.pageImages.add(d);
      }
      stImageHint();
      stToast(data.length > remain ? '已添加 $remain 张（最多9张）' : '已添加', 'success');
      stChanged();
    } catch (e) {
      stToast('图片读取失败', 'warning');
    }
  }

  /// 答疑页上传图片：可选 [toComposer]（默认 true，加入输入栏待发送）；
  /// toComposer=false 时直接加入上传卡片（ask_for_upload）收集器
  Future<void> pickAskImage({
    String source = 'gallery',
    bool toComposer = true,
  }) async {
    // 非输入栏模式：只收集到上传卡片的图片列表
    if (!toComposer) {
      try {
        final List<String> data;
        if (source == 'camera' || AppStore.debugPickImage != null) {
          final d = await AppStore.pickImage(source);
          data = d == null || d.isEmpty ? const [] : [d];
        } else {
          data = await AppStore.pickMultiImages();
        }
        if (data.isEmpty) return;
        final remain = 9 - askUploadImages.length;
        if (remain <= 0) {
          stToast('最多9张', 'warning');
          return;
        }
        askUploadImages.addAll(data.take(remain));
        stToast(
          data.length > 1 ? '已添加 ${data.take(remain).length} 张图片' : '已添加图片',
          'success',
        );
        stChanged();
      } catch (e) {
        stToast('图片读取失败', 'warning');
      }
      return;
    }
    try {
      final List<String> data;
      if (source == 'camera' || AppStore.debugPickImage != null) {
        final d = await AppStore.pickImage(source);
        data = d == null || d.isEmpty ? const [] : [d];
      } else {
        data = await AppStore.pickMultiImages();
      }
      if (data.isEmpty) return;
      final remain = 9 - ask.pendingImages.length;
      if (remain <= 0) {
        stToast('最多9张', 'warning');
        return;
      }
      for (final d in data.take(remain)) {
        ask.pendingImages.add(d);
      }
      stImageHint();
      stToast(
        data.length > 1 ? '已添加 ${data.take(remain).length} 张图片' : '已添加图片',
        'success',
      );
      stChanged();
    } catch (e) {
      stToast('图片读取失败', 'warning');
    }
  }

  /// 取消耗时中的文档选择/上传并清空待发送文档
  void stClearPendingDoc() {
    stDocSeq++;
    stDocCancel?.cancel();
    stDocCancel = null;
    ask.pendingDocs.clear();
  }

  /// 待发送文档被用户移除；不传参数则清空全部
  void removePendingDoc([DocAttachment? doc]) {
    if (ask.pendingDocs.isEmpty) return;
    if (doc != null && ask.pendingDocs.length > 1) {
      ask.pendingDocs.remove(doc);
    } else {
      stClearPendingDoc();
    }
    stChanged();
  }

  /// 选择文档并上传到 Files API 解析（PDF/Word/PPT 走 rich_layout_recognition
  /// 图文混排解析，纯文本/表格走 user_data）；解析成功后作为待发送附件展示。
  Future<void> pickAskDoc() async {
    if (ask.asking) {
      stToast('AI回复中', 'warning');
      return;
    }
    if (!settings.llmReady) {
      stToast('未接入模型', 'warning');
      return;
    }
    final List<PickedDoc> pickedList;
    try {
      if (pcActive && rootNavKey.currentContext != null) {
        // 电脑模式：弹出手机联动二维码，等手机选文件后同步过来
        final got = <PickedDoc>[];
        final r = await desktopPhoneSync(
          title: '手机联动 · 上传文档',
          maxImages: 0,
          allowImages: false,
          allowFiles: true,
          allowText: false,
          closeOnFirst: false,
          onItem: (item) {
            if (item.kind == 'file' && item.bytes != null) {
              got.add(PickedDoc(
                item.name ?? 'file',
                Uint8List.fromList(item.bytes!),
              ));
            }
          },
        );
        pickedList = got.isNotEmpty ? got : (r?.docs ?? const <PickedDoc>[]);
      } else {
        final p = await AppStore.pickDocument();
        pickedList = p == null ? const [] : [p];
      }
    } catch (e) {
      stToast('文件读取失败', 'warning');
      return;
    }
    for (final p in pickedList) {
      if (p.bytes.isEmpty) continue;
      await stIngestPickedDoc(p);
    }
  }

  /// 把选中的文档上传到 Files API 解析，成功后作为待发送附件展示
  Future<void> stIngestPickedDoc(PickedDoc picked) async {
    final purpose = Llm.documentPurpose(picked.name);
    final limitMb = purpose == Llm.purposePlain ? 32 : 100;
    if (picked.bytes.length > limitMb * 1024 * 1024) {
      stToast('文件过大（最大 $limitMb MB）', 'warning');
      return;
    }
    stDocCancel?.cancel();
    final token = LlmCancelToken();
    stDocCancel = token;
    final seq = ++stDocSeq;
    final att = DocAttachment(
      name: picked.name,
      size: picked.bytes.length,
      purpose: purpose,
      uploading: true,
    );
    ask.pendingDocs.add(att);
    stChanged();
    try {
      final up = await Llm.uploadDocument(
        settings,
        name: picked.name,
        bytes: picked.bytes,
        purpose: purpose,
        cancel: token,
      );
      if (seq != stDocSeq || token.isCancelled) return;
      att
        ..fileId = up.id
        ..name = up.name
        ..uploading = false;
      if (!stDisposed) stChanged();
      stToast('文档解析完成', 'success');
    } catch (e) {
      if (seq != stDocSeq || token.isCancelled) return;
      ask.pendingDocs.remove(att);
      if (!stDisposed) {
        stChanged();
        stToast(errText(e, max: 45), 'warning');
      }
    } finally {
      if (identical(stDocCancel, token)) stDocCancel = null;
    }
  }

  void stStartPulse() {
    stGradTimer?.cancel();
    gradIdx = 0;
    stGradTimer = Timer.periodic(const Duration(milliseconds: 850), (_) {
      gradIdx++;
      if (single.loading || exam.loading) stChanged();
    });
  }

  void stStopPulse() {
    stGradTimer?.cancel();
    stGradTimer = null;
  }

}
