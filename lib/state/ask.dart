import 'dart:async';
import '../safe_log.dart';
import '../state.dart';
import 'dart:convert';
import 'dart:math' as math;


import '../engine.dart';
import '../llm.dart';
import '../models.dart';
import '../native.dart';
import '../plot.dart';

const int stKAskMaxMsgs = 24;
int stAskSeq = 0;

extension StateAsk on AppState {
  /* ---------------- 自主答疑 ---------------- */

  String stNewAskId() {
    stAskSeq++;
    return 's${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}$stAskSeq';
  }

  String stNowIso() => DateTime.now().toIso8601String();

  AskSession? get _currentAskSession {
    for (final s in askSessions) {
      if (s.id == currentAskId) return s;
    }
    return null;
  }

  /// 初始化一个空白会话（启动 / 清空数据 / 删除当前会话后）
  void stInitAskSessions() {
    final now = stNowIso();
    final s = AskSession(
      id: stNewAskId(),
      createdAt: now,
      updatedAt: now,
      messages: [ChatMsg(role: 'ai', text: kWarmWelcome)],
    );
    askSessions = [s];
    currentAskId = s.id;
    stClearPendingDoc();
    ask.messages = s.messages;
    askUploadTarget = null;
    askUploadText.clear();
    askUploadImages.clear();
    askUploadDocIds.clear();
    askUploadDocNames.clear();
    ask.input = '';
    ask.pendingImage = '';
    ask.inputError = '';
    ask.asking = false;
  }

  /// 当前展示的会话是否仍在生成（切换会话后 UI 据此显示停止按钮/光标）
  bool get stCurrentAskIsRunning => stAskRunning.containsKey(currentAskId);

  /// 同步 ask.asking 为「当前展示会话是否在生成」
  void stSyncAskRunning() {
    ask.asking = stCurrentAskIsRunning;
  }

  /// 指定会话是否仍在生成（含后台会话，供侧边栏显示生成中标识）
  bool isAskRunning(String sessionId) => stAskRunning.containsKey(sessionId);

  /// 取消所有仍在后台生成的答疑请求（退出 / 清档时）
  void stCancelAllAskRunning() {
    for (final t in stAskRunning.values) {
      t.cancel();
    }
    stAskRunning.clear();
    ask.asking = false;
  }

  /// 让当前会话对象的 messages 始终指向当前实时消息列表
  void stSyncAskRef() {
    final s = _currentAskSession;
    if (s != null) {
      if (!identical(s.messages, ask.messages)) s.messages = ask.messages;
      return;
    }
    final now = stNowIso();
    final ns = AskSession(
      id: currentAskId.isEmpty ? stNewAskId() : currentAskId,
      createdAt: now,
      updatedAt: now,
      messages: ask.messages,
    );
    currentAskId = ns.id;
    askSessions.insert(0, ns);
  }

  void stTouchAsk() {
    stSyncAskRef();
    _currentAskSession?.updatedAt = stNowIso();
  }

  /// 侧边栏展示的会话列表：过滤空白会话，并按最近活跃时间倒序
  List<AskSession> get askSessionList {
    final out = <AskSession>[];
    for (final s in askSessions) {
      final msgs = s.id == currentAskId ? ask.messages : s.messages;
      if (!AskSession.hasUser(msgs)) continue;
      if (identical(msgs, s.messages)) {
        out.add(s);
      } else {
        out.add(
          AskSession(
            id: s.id,
            createdAt: s.createdAt,
            updatedAt: s.updatedAt,
            pinned: s.pinned,
            alias: s.alias,
            messages: msgs,
          ),
        );
      }
    }
    out.sort(stCompareAskSession);
    return out;
  }

  /// 会话排序：置顶优先，其余按最近活跃时间倒序
  int stCompareAskSession(AskSession a, AskSession b) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    return b.updatedAt.compareTo(a.updatedAt);
  }

  void stEnsureWelcome(AskSession s) {
    if (s.messages.isEmpty) {
      s.messages.insert(0, ChatMsg(role: 'ai', text: kWarmWelcome));
    }
  }

  /// 切换答疑会话：当前输入清空，历史会话保留。
  /// 若原会话仍有 AI 正在输出，不取消它——继续在后台生成并写回原会话。
  void stRetargetUploadCard() {
    askUploadTarget = null;
    for (var i = ask.messages.length - 1; i >= 0; i--) {
      final m = ask.messages[i];
      if (m.uploadRequest != null && m.uploadAnswer.trim().isEmpty) {
        askUploadTarget = m;
        break;
      }
    }
  }

  void openAskSession(String id) {
    stSyncAskRef();
    final i = askSessions.indexWhere((s) => s.id == id);
    if (i < 0) return;
    if (id != currentAskId) {
      final target = askSessions[i];
      stEnsureWelcome(target);
      currentAskId = id;
      target.updatedAt = stNowIso();
      stClearPendingDoc();
      ask.messages = target.messages;
      ask.input = '';
      ask.pendingImage = '';
      ask.inputError = '';
      stRetargetUploadCard();
      stSyncAskRunning();
      stSaveAll();
    }
    drawerOpen = false;
    sheet = '';
    sheetBack.clear();
    tab = 'ask';
    navStack.clear();
    navBack = false;
    navSeq++;
    stChanged();
  }

  /// 新建会话：旧会话自动保留在侧边栏，可随时切回；
  /// 旧会话若仍在生成，不取消，继续在后台输出。
  void newAskSession() {
    closeSheet();
    stSyncAskRef();
    if (!AskSession.hasUser(ask.messages)) {
      // 当前就是空白会话：只清掉输入内容
      stClearPendingDoc();
      ask.input = '';
      ask.pendingImage = '';
      ask.inputError = '';
      stChanged();
      return;
    }
    final now = stNowIso();
    final s = AskSession(
      id: stNewAskId(),
      createdAt: now,
      updatedAt: now,
      messages: [ChatMsg(role: 'ai', text: kWarmWelcome)],
    );
    askSessions.insert(0, s);
    currentAskId = s.id;
    stClearPendingDoc();
    ask.messages = s.messages;
    ask.input = '';
    ask.pendingImage = '';
    ask.inputError = '';
    stSyncAskRunning();
    stSaveAll();
    stChanged();
  }

  /// 删除整个会话；删除当前会话时自动切到最近的其他会话
  void deleteAskSession(String id) {
    final i = askSessions.indexWhere((s) => s.id == id);
    if (i < 0) return;
    final wasCurrent = id == currentAskId;
    // 被删会话可能正在后台生成，先取消它的请求
    stAskRunning.remove(id)?.cancel();
    askSessions.removeAt(i);
    if (wasCurrent) {
      stClearTyping();
      stSyncAskRunning();
      final rest =
          askSessions.where((s) => AskSession.hasUser(s.messages)).toList()
            ..sort(stCompareAskSession);
      if (rest.isNotEmpty) {
        final t = rest.first;
        stEnsureWelcome(t);
        currentAskId = t.id;
        t.updatedAt = stNowIso();
        stClearPendingDoc();
        ask.messages = t.messages;
        ask.input = '';
        ask.pendingImage = '';
        ask.inputError = '';
        stRetargetUploadCard();
      } else {
        stInitAskSessions();
      }
    }
    stSaveAll();
    stChanged();
    stToast('已删除');
  }

  AskSession? stAskSessionById(String id) {
    for (final s in askSessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// 侧边栏长按「置顶 / 取消置顶」
  void toggleAskSessionPin(String id) {
    final s = stAskSessionById(id);
    if (s == null) return;
    s.pinned = !s.pinned;
    stSaveAll();
    stChanged();
    stToast(s.pinned ? '已置顶' : '已取消置顶', 'success');
  }

  /// 侧边栏长按「重命名」：传空字符串恢复自动生成的标题
  void renameAskSession(String id, String name) {
    final s = stAskSessionById(id);
    if (s == null) return;
    var t = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length > 30) t = t.substring(0, 30);
    s.alias = t;
    stSaveAll();
    stChanged();
    stToast(t.isEmpty ? '已恢复默认标题' : '已重命名', 'success');
  }

  /// 序列化消息列表（保留工具结果类消息，限制条数并清理旧图片）
  List<Map<String, dynamic>> stEncodeAskMsgs(
    List<ChatMsg> src, {
    bool stripImages = false,
  }) {
    final usable = src
        .where(
          (m) =>
              !m.pending &&
              !m.typing &&
              (m.text.isNotEmpty ||
                  m.image.isNotEmpty ||
                  m.html.isNotEmpty ||
                  m.cards.isNotEmpty ||
                  m.plot != null ||
                  m.askQuestion.trim().isNotEmpty),
        )
        .toList();
    final keep = usable.length > stKAskMaxMsgs
        ? usable.sublist(usable.length - stKAskMaxMsgs)
        : usable;
    final maps = keep.map((m) => m.toJson()).toList();
    var imageLeft = 2;
    for (var i = maps.length - 1; i >= 0; i--) {
      final j = maps[i];
      final img = j['image'];
      if (img is String && img.isNotEmpty) {
        if (stripImages || imageLeft <= 0) {
          j['image'] = '';
        } else {
          imageLeft--;
        }
      }
      final extras = j['extraImages'];
      if (extras is List) {
        final keepExtras = stripImages ? 0 : math.max(0, imageLeft);
        final trimmed = extras.take(keepExtras).toList();
        j['extraImages'] = trimmed;
        imageLeft -= trimmed.length;
      }
    }
    return maps;
  }

  /// 持久化 / 备份用的答疑数据：保留旧版 messages 字段兼容，同时写入会话列表
  Map<String, dynamic> stAskPayload({bool stripImages = false}) {
    stSyncAskRef();
    final curMsgs = stEncodeAskMsgs(ask.messages, stripImages: stripImages);
    final ordered = List<AskSession>.from(askSessions)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final sessions = <Map<String, dynamic>>[];
    for (final s in ordered) {
      final isCur = s.id == currentAskId;
      final msgs = isCur ? ask.messages : s.messages;
      if (!AskSession.hasUser(msgs)) continue;
      sessions.add({
        'id': s.id,
        'createdAt': s.createdAt,
        'updatedAt': s.updatedAt,
        // 会话置顶与重命名标题必须随快照持久化，否则重启后会丢失
        if (s.pinned) 'pinned': true,
        if (s.alias.isNotEmpty) 'alias': s.alias,
        // 当前会话复用已编码的消息列表，避免每次保存重复编码两遍
        'messages': isCur
            ? curMsgs
            : stEncodeAskMsgs(msgs, stripImages: stripImages),
      });
    }
    return {
      'messages': curMsgs,
      'sessions': sessions,
      'currentId': currentAskId,
    };
  }

  /// 从本地快照 / 备份恢复会话（兼容旧版仅含 ask.messages 的数据）
  /// 当前答疑会话的导出文本（含工具调用记录与 token 消耗）
  String showSessionData() {
    final buf = StringBuffer();
    buf.writeln('【拾学 AI · 会话导出】');
    buf.writeln('会话：${stAskSessionById(currentAskId)?.title ?? ''}');
    for (final m in ask.messages) {
      if (m.role == 'user') {
        buf.writeln('\n[用户] ${m.text}');
        continue;
      }
      if (m.text.trim().isNotEmpty) buf.writeln('\n[AI] ${m.text.trim()}');
      if (m.cards.isNotEmpty) buf.writeln('  · 网页卡片 x${m.cards.length}');
      if (m.plot != null) buf.writeln('  · 函数图像');
      if (m.html.isNotEmpty) buf.writeln('  · 交互演示「${m.htmlTitle}」');
      if (m.reportTool != null)
        buf.writeln('  · 批改报告（${m.reportTool!.count} 题）');
      if (m.uploadRequest != null)
        buf.writeln('  · 上传请求：${m.uploadRequest!.title}');
      if (m.askQuestion.trim().isNotEmpty)
        buf.writeln('  · 提问：${m.askQuestion}');
      if (m.toolEvents.isNotEmpty) {
        buf.writeln('  · 工具调用：${m.toolEvents.map((e) => e.name).join(' / ')}');
      }
      if (m.hasTokens) {
        buf.writeln(
          '  · Tokens：输入 ${m.tokPrompt} · 输出 ${m.tokCompletion}${m.tokReasoning > 0 ? ' · 思考 ${m.tokReasoning}' : ''}',
        );
      }
    }
    return buf.toString().trim();
  }

  /// 解析备份 / 本地快照中的答疑数据（不直接改状态，便于导入时先校验后提交）
  AskRestoreData? stParseAskData(dynamic data) {
    if (data is! Map) return null;
    List<ChatMsg> clean(List<ChatMsg> msgs) {
      final usable = msgs
          .where(
            (m) =>
                !m.pending &&
                !m.typing &&
                (m.text.isNotEmpty ||
                    m.image.isNotEmpty ||
                    m.html.isNotEmpty ||
                    m.cards.isNotEmpty ||
                    m.plot != null ||
                    m.reportTool != null ||
                    m.uploadRequest != null ||
                    m.askQuestion.trim().isNotEmpty),
          )
          .toList();
      final keep = usable.length > stKAskMaxMsgs
          ? usable.sublist(usable.length - stKAskMaxMsgs)
          : usable;
      if (!keep.any((m) => m.role == 'ai' && m.text == kWarmWelcome)) {
        keep.insert(0, ChatMsg(role: 'ai', text: kWarmWelcome));
      }
      return keep;
    }

    final parsed = <AskSession>[];
    if (data['sessions'] is List) {
      for (final e in (data['sessions'] as List).whereType<Map>()) {
        final s = AskSession.fromJson(Map<String, dynamic>.from(e));
        if (s.messages.isEmpty) continue;
        s.messages = clean(s.messages);
        if (s.id.isEmpty) s.id = stNewAskId();
        if (s.createdAt.isEmpty) s.createdAt = stNowIso();
        if (s.updatedAt.isEmpty) s.updatedAt = s.createdAt;
        parsed.add(s);
      }
    } else if (data['messages'] is List) {
      final msgs = (data['messages'] as List)
          .whereType<Map>()
          .map((e) => ChatMsg.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final usable = msgs
          .where(
            (m) =>
                !m.pending &&
                !m.typing &&
                (m.text.isNotEmpty || m.image.isNotEmpty),
          )
          .toList();
      if (usable.isNotEmpty) {
        final now = stNowIso();
        parsed.add(
          AskSession(
            id: stNewAskId(),
            createdAt: now,
            updatedAt: now,
            messages: clean(msgs),
          ),
        );
      }
    }
    if (parsed.isEmpty) return null;

    final seen = <String>{};
    final kept = parsed.where((s) => seen.add(s.id)).toList();
    final curId = data['currentId'];
    AskSession current = kept.first;
    if (curId is String && curId.isNotEmpty) {
      for (final s in kept) {
        if (s.id == curId) {
          current = s;
          break;
        }
      }
    }
    return AskRestoreData(kept, current.id, current.messages);
  }

  void stApplyAskRestore(AskRestoreData r) {
    askSessions = r.sessions;
    currentAskId = r.currentId;
    stClearPendingDoc();
    ask.messages = r.messages;
    ask.input = '';
    ask.pendingImage = '';
    ask.inputError = '';
    ask.asking = false;
    stRetargetUploadCard();
  }

  bool stRestoreAskData(dynamic data) {
    final parsed = stParseAskData(data);
    if (parsed == null) return false;
    stApplyAskRestore(parsed);
    return true;
  }

  /// 占位提示文案（生成中的临时正文），停止或失败时应清掉而不是当作回答
  bool stIsAskPlaceholder(String t) {
    final s = t.trim();
    return s.isEmpty ||
        s == '正在思考…' ||
        s == '正在生成交互演示…' ||
        s == '正在绘制函数图像…' ||
        s == '正在向你确认…' ||
        s == '正在生成卡片…';
  }

  /// 工具调用 / 自检 / 续写阶段的占位提示文案（展示在正文末尾的临时状态行）
  static String stNormMemoryKind(dynamic raw) {
    final k = raw?.toString().trim().toLowerCase() ?? '';
    if (k == 'preference' || k == 'pref') return 'preference';
    if (k == 'weakness' || k == 'weak') return 'weakness';
    return 'other';
  }

  static String stMemoryKindLabel(String kind) => switch (kind) {
    'weakness' => '薄弱点',
    'preference' => '偏好',
    _ => '备注',
  };

  /// 用户自己设定的个人描述（AI 只读、不可通过工具修改）
  void setPersonalDescription(String v) {
    personalDescription = v.trim();
    // 先落盘：保证设置后紧接着读取/重启恢复时一定读到最新值
    final p = stSaveAll();
    stChanged();
    p.catchError((_) {});
  }

  /// 给系统提示词的完整记忆上下文（两段）：
  /// ① 个人描述 —— 用户自己固定，AI 只能阅读、不可修改；
  /// ② 薄弱点信息 —— AI 可通过 Memory 工具补充/修改，带条目 id 便于精确操作。
  String memoryPromptSummary() {
    final sections = <String>[];
    final desc = personalDescription.trim();
    if (desc.isNotEmpty) {
      sections.add('【用户个人描述（用户自己设定，AI 只能阅读，严禁通过 Memory 工具修改）】\n$desc');
    }
    if (agentMemoryNotes.isNotEmpty) {
      final lines = <String>[];
      for (final e in agentMemoryNotes.take(30)) {
        final c = e.content.length > 80
            ? '${e.content.substring(0, 80)}…'
            : e.content;
        lines.add('  - id=${e.id} [${stMemoryKindLabel(e.kind)}] $c');
      }
      sections.add(
        '【薄弱点信息（AI 可通过 Memory 工具补充/修改，含条目 id）】\n${lines.join('\n')}',
      );
    }
    return sections.join('\n\n');
  }

  /// 执行 Memory 工具调用：读取（read）/ 新增（add）/ 更新（update）/ 删除（remove）。
  /// 返回 JSON 字符串作为 tool 消息结果回传给模型。
  String runMemoryTool(String rawArgs) {
    Map<String, dynamic> j = <String, dynamic>{};
    try {
      final decoded = jsonDecode(rawArgs);
      if (decoded is Map) j = Map<String, dynamic>.from(decoded);
    } catch (e) { logIgnored(e); }
    final actionRaw = (j['action'] ?? 'read').toString().trim().toLowerCase();
    final action = switch (actionRaw) {
      'write' => 'add',
      'edit' => 'update',
      'delete' => 'remove',
      _ => actionRaw,
    };
    // 个人描述由用户自己设定，AI 只读，禁止通过 Memory 工具修改
    final rawKind = (j['kind'] ?? '').toString().trim().toLowerCase();
    if (action != 'read' &&
        (rawKind == 'personal' ||
            rawKind == 'profile' ||
            rawKind == 'description' ||
            rawKind == '个人描述' ||
            (j['target'] ?? '').toString().trim().toLowerCase() ==
                'personaldescription')) {
      return jsonEncode({
        'ok': false,
        'action': action,
        'error': '用户个人描述为只读，AI 不能修改；只能通过 Memory 工具补充薄弱点信息',
      });
    }
    final hasKindFilter =
        j['kind'] != null && j['kind'].toString().trim().isNotEmpty;
    final kind = stNormMemoryKind(j['kind']);
    final id = (j['id'] ?? '').toString().trim();
    final content = (j['content'] ?? j['text'] ?? '').toString().trim();
    final nowIso = DateTime.now().toIso8601String();

    Map<String, dynamic> itemJson(AgentMemoryItem e) => {
      'id': e.id,
      'kind': e.kind,
      'kindLabel': stMemoryKindLabel(e.kind),
      'content': e.content,
    };

    String finish(Map<String, dynamic> res, {bool changed = false}) {
      if (changed) {
        if (agentMemoryNotes.length > 100) {
          agentMemoryNotes = agentMemoryNotes.take(100).toList();
        }
        stSaveAll();
        stChanged();
      }
      return jsonEncode({'ok': true, ...res, 'count': agentMemoryNotes.length});
    }

    switch (action) {
      case 'read':
        final list = agentMemoryNotes
            .where((e) => !hasKindFilter || e.kind == kind)
            .map(itemJson)
            .toList();
        return finish({'action': 'read', 'items': list});
      case 'add':
        if (content.isEmpty) {
          return jsonEncode({
            'ok': false,
            'action': 'add',
            'error': '缺少 content，无法新增记忆',
          });
        }
        final existing = agentMemoryNotes.where(
          (e) => e.kind == kind && e.content == content,
        );
        if (existing.isNotEmpty) {
          existing.first.updatedAt = nowIso;
          return finish({
            'action': 'add',
            'deduplicated': true,
            'item': itemJson(existing.first),
          });
        }
        final idNew =
            'm${DateTime.now().millisecondsSinceEpoch}_${stMemorySeq++}';
        final item = AgentMemoryItem(
          id: idNew,
          kind: kind,
          content: content,
          updatedAt: nowIso,
        );
        agentMemoryNotes.insert(0, item);
        return finish({'action': 'add', 'item': itemJson(item)}, changed: true);
      case 'update':
        int idx = id.isEmpty
            ? -1
            : agentMemoryNotes.indexWhere((e) => e.id == id);
        if (idx < 0) {
          final oldC = (j['oldContent'] ?? '').toString().trim();
          if (oldC.isNotEmpty) {
            idx = agentMemoryNotes.indexWhere(
              (e) => e.content == oldC && (!hasKindFilter || e.kind == kind),
            );
          }
        }
        if (idx < 0 && content.isNotEmpty) {
          // 未找到指定 id：按新增写入，避免模型漏先 read 时更新丢失
          final idNew =
              'm${DateTime.now().millisecondsSinceEpoch}_${stMemorySeq++}';
          final item = AgentMemoryItem(
            id: idNew,
            kind: hasKindFilter ? kind : 'weakness',
            content: content,
            updatedAt: nowIso,
          );
          agentMemoryNotes.insert(0, item);
          return finish({
            'action': 'update',
            'upsertAdded': true,
            'item': itemJson(item),
          }, changed: true);
        }
        if (idx < 0) {
          return jsonEncode({
            'ok': false,
            'action': 'update',
            'error': '未找到对应的记忆条目（请先用 read 获取 id）',
          });
        }
        final target = agentMemoryNotes[idx];
        if (content.isNotEmpty) target.content = content;
        if (hasKindFilter) target.kind = kind;
        target.updatedAt = nowIso;
        return finish({
          'action': 'update',
          'item': itemJson(target),
        }, changed: true);
      case 'remove':
        int idx = id.isEmpty
            ? -1
            : agentMemoryNotes.indexWhere((e) => e.id == id);
        if (idx < 0 && content.isNotEmpty) {
          idx = agentMemoryNotes.indexWhere((e) => e.content == content);
        }
        if (idx < 0) {
          return jsonEncode({
            'ok': false,
            'action': 'remove',
            'error': '未找到要删除的记忆条目',
          });
        }
        final removed = agentMemoryNotes.removeAt(idx);
        return finish({
          'action': 'remove',
          'removed': itemJson(removed),
        }, changed: true);
      default:
        return jsonEncode({
          'ok': false,
          'error': '不支持的 Memory action：$action（支持 read/add/update/remove）',
        });
    }
  }

  String stActivityHint(String? activity) {
    switch (activity) {
      case 'render_card':
        return '正在生成卡片…';
      case 'render_html':
        return '正在生成交互演示…';
      case 'render_plot':
        return '正在绘制函数图像…';
      case 'ask_user':
        return '正在整理问题…';
      case 'memory':
        return '正在读取/更新记忆…';
      case 'show':
        return '正在展示上一条内容…';
      case 'modify':
        return '正在修改上一条内容…';
      case 'report':
        return '正在上传批改报告…';
      case 'upload':
        return '正在整理上传请求…';
      case 'dev_mode':
        return '正在打开开发者选项…';
      case 'probe':
        return '正在检查生成内容…';
      case 'continue':
        return '正在继续讲解…';
      case 'tool':
        // 模型调用未识别的工具时也给出占位，避免界面像直接输出结束
        return '正在调用工具…';
      default:
        return '';
    }
  }

  /// 停止正在生成的答疑回复：保留已输出的正文 / 思考过程，清理不完整的工具结果
  void stopAsk() {
    if (!ask.asking) return;
    // 只停止当前展示会话的请求，其他会话的后台生成不受影响
    stAskRunning.remove(currentAskId)?.cancel();
    ask.asking = false;
    final m = ask.messages.isNotEmpty && ask.messages.last.role == 'ai'
        ? ask.messages.last
        : null;
    if (m != null &&
        (m.pending ||
            m.typing ||
            m.reasoningActive ||
            stIsAskPlaceholder(m.text))) {
      // typing=true 表示工具参数仍在流式写入（HTML / 选项不完整），不可保留
      final incompleteTool = m.typing;
      m.pending = false;
      m.thinking = false;
      m.typing = false;
      m.toolStatus = '';
      stFinishReasoning(m);
      if (incompleteTool) {
        m.html = '';
        m.htmlTitle = '';
        m.askQuestion = '';
        m.askOptions = [];
        m.plot = null;
      }
      if (stIsAskPlaceholder(m.text)) m.text = '';
      final hasContent =
          m.text.trim().isNotEmpty ||
          m.reasoning.trim().isNotEmpty ||
          m.html.isNotEmpty ||
          m.cards.isNotEmpty ||
          m.plot != null ||
          m.askQuestion.trim().isNotEmpty;
      if (!hasContent) {
        ask.messages.remove(m);
      } else {
        m.note = '已停止生成';
      }
    }
    stTouchAsk();
    stChanged();
    stSaveAll();
    stToast('已停止');
  }

  /// 兼容旧调用：新建会话（旧会话保留，可在侧边栏切回）
  void clearAsk() => newAskSession();

  Future<void> sendAsk([String? preset]) => stSendAsk(preset: preset);

  /// 长按消息「再发送一次」：
  /// 用户消息重发其内容（文本/图片/文档）；AI 回复则重发它前面最近一条用户提问以重新生成。
  Future<void> resendMessage(ChatMsg m) async {
    if (ask.asking) {
      stToast('AI回复中', 'warning');
      return;
    }
    var target = m;
    if (m.role != 'user') {
      ChatMsg? prev;
      final idx = ask.messages.indexOf(m);
      for (var i = idx - 1; i >= 0; i--) {
        if (ask.messages[i].role == 'user') {
          prev = ask.messages[i];
          break;
        }
      }
      if (prev == null) {
        stToast('没有可重发的提问', 'warning');
        return;
      }
      target = prev;
    }
    final img = target.image;
    final raw = target.text.trim();
    // 纯图片消息的展示文本为「（图片）」，重发时按空文本 + 图片处理
    final text = (raw == '（图片）' && img.isNotEmpty) ? '' : raw;
    await stSendAsk(
      preset: text,
      resend: true,
      resendImage: img,
      resendDocId: target.docId.isEmpty ? null : target.docId,
      resendDocName: target.docName,
    );
  }

  Future<void> stSendAsk({
    String? preset,
    bool resend = false,
    String? resendImage,
    String? resendDocId,
    String? resendDocName,
    // 上传卡片提交：直接携带已上传中的图片与文档 id，不经过输入栏
    List<String>? directImages,
    List<String>? directDocIds,
    String? directDocName,
  }) async {
    ime.commitPending();
    if (ask.asking) {
      stToast('AI回复中', 'warning');
      return;
    }
    final text = (preset ?? ask.input).trim();
    final imgs = resendImage != null
        ? [resendImage]
        : (directImages != null
              ? List<String>.from(directImages)
              : List<String>.from(ask.pendingImages));
    final docs =
        resendDocId != null || directImages != null || directDocIds != null
        ? <DocAttachment>[]
        : List<DocAttachment>.from(ask.pendingDocs);
    final docIds = resendDocId != null
        ? [resendDocId]
        : (directDocIds != null
              ? List<String>.from(directDocIds)
              : docs.map((d) => d.fileId).where((e) => e.isNotEmpty).toList());
    final docName =
        resendDocName ??
        (directDocName != null && directDocName.isNotEmpty
            ? directDocName
            : docs.map((d) => d.name).join('、'));
    if (docs.any((d) => d.uploading || !d.ready)) {
      stToast('文档还在解析中，请稍候', 'warning');
      return;
    }
    if (text.isEmpty && imgs.isEmpty && docIds.isEmpty) {
      stToast('请输入问题', 'warning');
      return;
    }
    // 用户没有点选项而是直接输入：把最近一条等待回答的提问卡片标记为已回复
    for (var i = ask.messages.length - 1; i >= 0; i--) {
      final m = ask.messages[i];
      if (m.role == 'user') break;
      if (m.askQuestion.trim().isNotEmpty) {
        if (m.askAnswer.isEmpty) {
          m.askAnswer = text.isEmpty ? '（图片）' : text;
        }
        break;
      }
    }
    // 彩蛋：新对话的第一句话是「摸鱼一刻」时，不请求大模型，直接回复并附超链接
    if (text == '摸鱼一刻' &&
        imgs.isEmpty &&
        docIds.isEmpty &&
        !AskSession.hasUser(ask.messages)) {
      ask.messages.add(ChatMsg(role: 'user', text: '摸鱼一刻'));
      ask.messages.add(
        ChatMsg(role: 'ai', text: '懂你意思😉', actionUrl: kMoyuUrl),
      );
      if (!resend) {
        ask.input = '';
        ask.pendingImages.clear();
        ask.pendingDocs.clear();
        stDocSeq++;
      }
      ask.inputError = '';
      stTouchAsk();
      stChanged();
      stSaveAll();
      return;
    }
    final shownText = text.isEmpty
        ? (docIds.isNotEmpty ? '请查看这份文档。' : '（图片）')
        : text;
    final userMsg = ChatMsg(
      role: 'user',
      text: shownText,
      image: imgs.isNotEmpty ? imgs.first : '',
      extraImages: imgs.skip(1).toList(),
      docId: docIds.isNotEmpty ? docIds.first : '',
      docName: docName,
      extraDocIds: docIds.skip(1).toList(),
    );
    ask.messages.add(userMsg);
    // 记录上一条 AI 提问 / 上传请求卡片对应的用户回复（不用直接改消息文本的交互）
    // 上一条 AI 消息（此时最新一条是刚加入的用户消息）
    if (ask.messages.length >= 2) {
      final m = ask.messages[ask.messages.length - 2];
      if (m.role != 'user') {
        if (m.uploadRequest != null && m.uploadAnswer.isEmpty) {
          m.uploadAnswer = shownText;
        }
        if (m.askQuestion.trim().isNotEmpty && m.askAnswer.isEmpty) {
          m.askAnswer = shownText;
        }
      }
    }
    if (!resend) {
      ask.input = '';
      ask.pendingImages.clear();
      ask.pendingDocs.clear();
      stDocSeq++;
    }
    ask.inputError = '';
    final aiMsg = ChatMsg(
      role: 'ai',
      text: '正在思考…',
      typing: true,
      pending: true,
    );
    // 捕获发起请求时的会话及其消息列表：切换会话后流回调仍写回这里，
    // 而不是写到当前展示的新会话去。
    final sessionId = currentAskId;
    final sessionMsgs = ask.messages;
    // Show / Modify 改写的对象：本轮之前最近一条 AI 回复
    ChatMsg? lastAi;
    for (var i = sessionMsgs.length - 1; i >= 0; i--) {
      final m = sessionMsgs[i];
      if (identical(m, userMsg)) continue;
      if (m.role == 'ai' && !m.pending && !m.error) {
        lastAi = m;
        break;
      }
    }
    sessionMsgs.add(aiMsg);
    stTouchAsk();
    // 保活通知上下文：标题用对话标题，阶段初始为「生成中」
    stNotiTitle = stAskSessionById(sessionId)?.title ?? '';
    stNotiPhase = 'text';
    ask.asking = true;
    stChanged();
    final logSince = DateTime.now();
    final token = LlmCancelToken();
    stAskRunning[sessionId] = token;
    MockReply? res;
    String? fallbackNote;
    String? errMsg;
    var streamed = false;
    final usage = <int>[0, 0, 0, 0];
    // 思考结束：累计耗时，界面自动折叠为「已深度思考 N 秒」
    void endReasoning() {
      stFinishReasoning(aiMsg);
    }

    final useDemo = demoMode;
    String cleanPlot(String full) {
      // AI 反馈上传内容无法识别时，以 [INPUT_ERROR] 开头：剥离标记并记录提示
      if (full.trimLeft().startsWith('[INPUT_ERROR]')) {
        // 仅当用户仍停留在该会话时才写入顶部提示，避免污染别的会话
        if (sessionId == currentAskId && ask.inputError.isEmpty) {
          ask.inputError = full
              .trimLeft()
              .replaceFirst('[INPUT_ERROR]', '')
              .trim()
              .replaceAll(RegExp(r'\s+'), ' ');
        }
      }
      return PlotSpec.stripTags(
        full.replaceFirst(RegExp(r'^\s*\[INPUT_ERROR\]'), ''),
      );
    }

    if (!settings.llmReady) {
      if (useDemo) {
        fallbackNote = '本地示例回复（未配置 API）';
        await Future.delayed(const Duration(milliseconds: 280));
        res = mockAskReply(text, imgs.isNotEmpty);
      } else {
        errMsg = '未配置API';
      }
    } else {
      try {
        final prior = sessionMsgs.length >= 2
            ? sessionMsgs.sublist(0, sessionMsgs.length - 2)
            : <ChatMsg>[];
        res = await Llm.ask(
          settings,
          prior,
          text,
          imgs.isNotEmpty ? imgs.first : '',
          docId: docIds.isNotEmpty ? docIds.first : '',
          imgs: imgs.skip(1).toList(),
          docIds: docIds.skip(1).toList(),
          cancel: token,
          onReasoning: (full) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            if (full.trim().isEmpty) return;
            if (!aiMsg.reasoningActive) {
              aiMsg.reasoningActive = true;
              aiMsg.reasoningStartedAt = DateTime.now();
              aiMsg.pending = false;
              aiMsg.thinking = false;
              aiMsg.typing = false;
              aiMsg.toolStatus = '';
              if (aiMsg.text == '正在思考…') aiMsg.text = '';
            }
            aiMsg.reasoning = full;
            stStreamChanged();
          },
          onDelta: (full) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            streamed = true;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.typing = false;
            aiMsg.toolStatus = '';
            aiMsg.text = cleanPlot(full);
            stStreamChanged();
          },
          // 工具调用 / 自检 / 续写阶段的占位提示：还没有任何可展示内容时
          // 也明确告诉用户 AI 正在做什么，避免看起来像没有输出
          onActivity: (activity) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            final hint = stActivityHint(activity);
            if (aiMsg.toolStatus == hint) return;
            // 同一工具的参数仍在流式写入时会反复回调：若该工具的结果已经
            // 展示出来且占位已清空，就不要再把占位加回去，避免闪烁
            final produced =
                (activity == 'render_html' && aiMsg.html.isNotEmpty) ||
                (activity == 'render_plot' && aiMsg.plot != null) ||
                (activity == 'ask_user' && aiMsg.askQuestion.trim().isNotEmpty);
            if (produced && aiMsg.toolStatus.isEmpty) return;
            aiMsg.toolStatus = hint;
            if (hint.isNotEmpty &&
                aiMsg.text.trim().isNotEmpty &&
                stIsAskPlaceholder(aiMsg.text)) {
              aiMsg.text = '';
            }
            // 保活通知同步阶段：卡片 / 演示生成期间显示「生成卡片中…」
            final nextPhase =
                (activity == 'render_card' || activity == 'render_html')
                ? 'card'
                : 'text';
            if (nextPhase != stNotiPhase) {
              stNotiPhase = nextPhase;
              Native.setGenerating(true, title: stNotiTitle, phase: stNotiPhase);
            }
            stStreamChanged();
          },
          // render_html 工具调用：流式预览正在生成的 HTML 演示卡片
          onHtml: (title, html) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            final t = title.trim();
            if (t.isNotEmpty) aiMsg.htmlTitle = t;
            if (html.isNotEmpty) {
              if (aiMsg.text == '正在思考…' || aiMsg.text == '正在生成交互演示…') {
                aiMsg.text = '';
              }
              aiMsg.html = html;
              aiMsg.typing = true;
              aiMsg.toolStatus = '';
            } else if (aiMsg.toolStatus.isEmpty) {
              // 还没有可用 HTML：保留占位提示（工具仍在流式生成）
              aiMsg.toolStatus = '正在生成交互演示…';
            }
            stStreamChanged();
          },
          // render_card 工具调用：卡片完成后立即按当前位置插入正文
          onCard: (card) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.typing = false;
            aiMsg.toolStatus = '';
            aiMsg.cards = [...aiMsg.cards, card];
            stStreamChanged();
          },
          // render_plot 工具调用：参数可解析后立即展示函数图像卡片
          onPlot: (spec) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            aiMsg.toolStatus = '';
            if (aiMsg.text == '正在思考…' || aiMsg.text == '正在绘制函数图像…') {
              aiMsg.text = '';
            }
            aiMsg.plot = spec.toStorageString();
            stStreamChanged();
          },
          onAskItems: (items) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            if (items.isNotEmpty) {
              if (aiMsg.text == '正在思考…' || aiMsg.text == '正在向你确认…') {
                aiMsg.text = '';
              }
              aiMsg.askItems = items;
              aiMsg.askQuestion = items.first.text;
              aiMsg.askOptions = items.first.options;
              aiMsg.typing = true;
              aiMsg.toolStatus = '';
            } else if (aiMsg.toolStatus.isEmpty) {
              aiMsg.toolStatus = '正在整理问题…';
              aiMsg.typing = true;
            }
            stStreamChanged();
          },
          // ask_user 工具调用：实时展示问题与选项，用户点击后作为下一条回复发送
          onAskUser: (question, options) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            endReasoning();
            aiMsg.pending = false;
            aiMsg.thinking = false;
            final q = question.trim();
            if (q.isNotEmpty) {
              if (aiMsg.text == '正在思考…' || aiMsg.text == '正在向你确认…') {
                aiMsg.text = '';
              }
              aiMsg.askQuestion = q;
              aiMsg.askOptions = options.take(4).toList();
              aiMsg.typing = true;
              aiMsg.toolStatus = '';
            } else if (aiMsg.toolStatus.isEmpty) {
              aiMsg.toolStatus = '正在整理问题…';
              aiMsg.typing = true;
            }
            stStreamChanged();
          },
          onMemory: (args) => runMemoryTool(args),
          onReport: (r) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            stApplyReport(aiMsg, r);
          },
          onUploadRequest: (req) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            stApplyUploadRequest(aiMsg, req);
          },
          onDeveloperMode: () {
            if (!token.isCancelled) requestDevModePrompt();
          },
          onToolEvent: (ev) {
            if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
            stApplyLlmTool(sessionMsgs, aiMsg, userMsg, ev, lastAi: lastAi);
          },
          usageSink: usage,
        );
      } catch (e) {
        if (token.isCancelled) {
          if (sessionMsgs.contains(aiMsg)) aiMsg.toolStatus = '';
          if (identical(stAskRunning[sessionId], token)) {
            stAskRunning.remove(sessionId);
            stSyncAskRunning();
          }
          return;
        }
        if (useDemo && !isInterrupted(e)) {
          fallbackNote = '大模型调用失败，以上为本地示例回复';
          stToast('已用示例回复', 'warning');
          res = mockAskReply(text, imgs.isNotEmpty);
        } else {
          errMsg = isInterrupted(e) ? '请求中断' : '请求失败';
        }
      }
    }
    if (identical(stAskRunning[sessionId], token)) {
      stAskRunning.remove(sessionId);
      // 只复位当前展示会话的状态：后台会话完成时不影响用户正在看的新会话
      stSyncAskRunning();
    }
    if (token.isCancelled || !sessionMsgs.contains(aiMsg)) return;
    {
      // 流式未带 usage 时，用本次日志兜底（整段响应已在日志里）
      if (usage[0] + usage[1] + usage[2] == 0) {
        final lid = recentLogId(logSince);
        final lg = lid == null ? null : devLog(lid);
        if (lg != null) {
          final u = Llm.extractUsageFromRaw(lg.response);
          usage.addAll(u);
        }
      }
    }
    aiMsg.tokPrompt += usage[0];
    aiMsg.tokCompletion += usage[1];
    aiMsg.tokReasoning += usage[2];
    if (usage.length > 3) aiMsg.tokCacheHit += usage[3];
    aiMsg.pending = false;
    aiMsg.thinking = false;
    aiMsg.toolStatus = '';
    endReasoning();
    aiMsg.logId = recentLogId(logSince) ?? '';
    if (errMsg != null) {
      // 本轮异常结束：工具参数可能被截断，统一清理不完整的演示 / 图像 / 提问
      aiMsg.typing = false;
      aiMsg.html = '';
      aiMsg.htmlTitle = '';
      aiMsg.plot = null;
      aiMsg.askQuestion = '';
      aiMsg.askOptions = [];
      aiMsg.askItems = [];
      // 未开启演示模式：不生成示例回复，直接显示错误
      if (streamed && aiMsg.text.trim().isNotEmpty && aiMsg.text != '正在思考…') {
        aiMsg.note = '生成中断：$errMsg';
      } else {
        aiMsg.error = true;
        aiMsg.text = errMsg;
      }
      stToast(errMsg == '请求中断' ? '请求中断' : '请求失败', 'error');
      stNotifyAskResult(sessionId, aiMsg, '回答未生成：$errMsg');
      stSaveAll();
      stChanged();
      return;
    }
    if (res == null) return;
    if (res.plot != null) aiMsg.plot = res.plot;
    if (res.html.isNotEmpty) {
      aiMsg.html = res.html;
      if (res.htmlTitle.isNotEmpty) aiMsg.htmlTitle = res.htmlTitle;
    }
    if (res.cards.isNotEmpty) {
      aiMsg.cards = List<HtmlCard>.from(res.cards);
    }
    if (res.askItems.isNotEmpty) {
      aiMsg.askItems = res.askItems;
    }
    if (res.askQuestion.trim().isNotEmpty) {
      aiMsg.askQuestion = res.askQuestion.trim();
      if (res.askOptions.isNotEmpty) {
        aiMsg.askOptions = List<String>.from(res.askOptions);
      }
    }
    if (res.report != null) stApplyReport(aiMsg, res.report!);
    if (res.uploadRequest != null)
      stApplyUploadRequest(aiMsg, res.uploadRequest!);
    if (fallbackNote != null) aiMsg.note = fallbackNote;
    final finalText = cleanPlot(res.text);
    final hasRichTool =
        res.html.isNotEmpty ||
        res.cards.isNotEmpty ||
        res.plot != null ||
        aiMsg.plot != null ||
        res.askQuestion.trim().isNotEmpty ||
        aiMsg.askQuestion.trim().isNotEmpty ||
        aiMsg.reportTool != null ||
        aiMsg.uploadRequest != null;
    if (streamed || hasRichTool) {
      // 已流式展示或已生成工具结果：替换为最终文本并持久化答疑记录
      aiMsg.typing = false;
      aiMsg.pending = false;
      aiMsg.thinking = false;
      aiMsg.text = finalText;
      stChanged();
      stNotifyAskResult(sessionId, aiMsg, finalText);
      stSaveAll();
      return;
    }
    // 非流式：同样检测并剥离上传异常标记
    stChanged();
    stNotifyAskResult(sessionId, aiMsg, finalText);
    Future.delayed(const Duration(milliseconds: 60), () {
      if (!sessionMsgs.contains(aiMsg)) return;
      stTypeMessage(aiMsg, finalText, onDone: stSaveAll);
    });
  }

  /// 把 ShowReport 解析结果合并到消息：同一回复中多次调用会合并成一张可切换题目的报告卡
}
