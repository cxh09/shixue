import 'dart:async';
import '../state.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../backup_qr_core.dart';
import '../models.dart';
import '../storage_info.dart';
import '../store.dart';

extension StateStorage on AppState {
  /* ---------------- 储存空间 ---------------- */
  int stPartBytes(Object? v) {
    try {
      return utf8.encode(v is String ? v : jsonEncode(v)).length;
    } catch (_) {
      return 0;
    }
  }

  /// 当前本地数据按分区统计（体积为实际 JSON 序列化后的 UTF-8 字节数）
  List<StoragePart> storageParts() {
    final askMap = stAskPayload();
    var askUsed = 0;
    for (final s in askSessions) {
      if (AskSession.hasUser(s.messages) || s.id == currentAskId) askUsed++;
    }
    final histJson = history.map((e) => e.toJson()).toList();
    final histImages = stCountImagesIn(histJson);
    final other = <String, dynamic>{
      'daily': {
        'offset': daily.offset,
        'ai': daily.ai?.map((q) => q.toJson()).toList() ?? [],
      },
      'drafts': {
        'single': Map<String, dynamic>.from(single.form.toJson()),
        'exam': {
          'answers': exam.form.answers,
          'rubric': exam.form.rubric,
          'pageImages': List<String>.from(exam.form.pageImages),
        },
      },
      'scanHistory': scanHistoryItems,
      'feedbacks': feedbacks,
    };
    return [
      StoragePart(
        id: 'history',
        title: '批改记录',
        desc:
            '${history.length} 条单题 / 整卷批改记录${histImages > 0 ? '，含 $histImages 张图片' : ''}。清除后不可恢复。',
        bytes: stPartBytes(histJson),
      ),
      StoragePart(
        id: 'ask',
        title: '答疑会话',
        desc: '$askUsed 个答疑会话与消息记录，含图片、HTML 演示源码。清除后不可恢复。',
        bytes: stPartBytes(askMap),
      ),
      StoragePart(
        id: 'favs',
        title: '演示收藏',
        desc: '${htmlFavs.length} 个收藏的交互演示页面源码。清除后不可恢复。',
        bytes: stPartBytes(htmlFavs.map((f) => f.toJson()).toList()),
      ),
      StoragePart(
        id: 'mistakes',
        title: '错题本',
        desc: '${mistakes.length} 道错题与错因分析。清除后不可恢复。',
        bytes: stPartBytes(mistakes.map((e) => e.toJson()).toList()),
      ),
      StoragePart(
        id: 'memory',
        title: '学习记忆',
        desc:
            '薄弱知识点 ${memory.weak.length} 个、AI 记忆笔记 ${agentMemoryNotes.length} 条与个人描述。清除后不可恢复。',
        bytes: stPartBytes({
          'memory': memory.toJson(),
          'agentMemory': agentMemoryNotes.map((e) => e.toJson()).toList(),
          'personalDescription': personalDescription,
        }),
      ),
      StoragePart(
        id: 'profile',
        title: '个人资料',
        desc: '用户名与头像${profile.hasAvatar ? '（含头像图片）' : ''}。清除后恢复默认。',
        bytes: stPartBytes(profile.toJson()),
      ),
      StoragePart(
        id: 'settings',
        title: '设置与偏好',
        desc: '模型接入配置（含 API Key）、主题、输入法等。清除后恢复默认设置。',
        bytes: stPartBytes(settings.toJson()),
      ),
      StoragePart(
        id: 'other',
        title: '每日一题与其他',
        desc: '每日三题、输入草稿、扫一扫历史与反馈记录。',
        bytes: stPartBytes(other),
      ),
    ];
  }

  /// 统计 JSON 里 data:image base64 图片数量（用于分区说明）
  int stCountImagesIn(Object? v) {
    var n = 0;
    if (v is String) {
      if (v.startsWith('data:image/')) n++;
    } else if (v is List) {
      for (final e in v) {
        n += stCountImagesIn(e);
      }
    } else if (v is Map) {
      for (final e in v.values) {
        n += stCountImagesIn(e);
      }
    }
    return n;
  }

  /// 储存空间页：点击分区「清除」第一次进入待确认，5 秒内再次点击才真正清除
  void armOrClearPart(String id) {
    if (clearPartArmed == id) {
      stClearPartTimer?.cancel();
      clearPartArmed = '';
      stClearStoragePart(id);
      return;
    }
    clearPartArmed = id;
    stClearPartTimer?.cancel();
    stClearPartTimer = Timer(const Duration(seconds: 5), () {
      if (stDisposed) return;
      clearPartArmed = '';
      stChanged();
    });
    stChanged();
  }

  Future<void> stClearStoragePart(String id) async {
    switch (id) {
      case 'history':
        history.clear();
        currentId = '';
        break;
      case 'ask':
        stCancelAllAskRunning();
        stInitAskSessions();
        break;
      case 'favs':
        htmlFavs = [];
        break;
      case 'mistakes':
        mistakes = [];
        break;
      case 'memory':
        memory = Memory();
        agentMemoryNotes = [];
        personalDescription = '';
        break;
      case 'profile':
        profile = Profile();
        profileDraft = Profile();
        break;
      case 'settings':
        settings = Settings();
        settingsDraft = Settings();
        // 设置分片清除的同时清掉独立 Key 存档，避免下次启动被回填
        try {
          await AppStore.clearKeyStore();
        } catch (_) {}
        stApplyRuntimeModes();
        ime.setEnabled(false);
        ime.setLayout('qwerty');
        break;
      case 'other':
        daily.ai = null;
        daily.offset = 0;
        single.form = SingleForm();
        exam.form = ExamForm();
        scanHistoryItems.clear();
        feedbacks.clear();
        break;
    }
    clearArmed = false;
    await stSaveAll();
    stRefreshStats();
    await stRefreshDevice();
    stToast('已清除', 'success');
    stChanged();
  }

  /* ---------------- 数据备份 ---------------- */
  /// 生成备份 JSON 文本。
  ///
  /// 默认 [options] 为完整备份：包含全部图片（头像、批改截图、会话图片）与
  /// HTML 交互演示源码，仅移除 API Key。可指定精简模式：不含图片、不含演示源码、
  /// 或只保留最近 N 张图片（换机/码传时控制体积与耗时）。
  String buildBackupJson([BackupExportOptions options = BackupExportOptions.full]) {
    final s = settings.toJson(includeKey: false);
    // 深拷贝一份再裁剪图片：toJson 里的 form/report 是原始对象引用，
    // 直接在产物上清理图片会把用户正在使用的数据也清掉
    final hist = [
      for (final e in history)
        jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>,
    ];
    final askPayload = stAskPayload(stripImages: !options.images);
    final favs = [
      for (final f in htmlFavs)
        {
          'id': f.id,
          'title': f.title,
          'html': options.html ? f.html : '',
          'createdAt': f.createdAt,
        },
    ];
    final profileOut = Map<String, dynamic>.from(profile.toJson());
    if (!options.images) profileOut['avatar'] = '';
    final payload = <String, dynamic>{
      'app': 'shixue-ai',
      'version': kAppVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'exportOptions': options.toJson(),
      'profile': profileOut,
      'htmlFavs': favs,
      'agentMemory': agentMemoryNotes.map((e) => e.toJson()).toList(),
      'personalDescription': personalDescription,
      'memory': memory.toJson(),
      if (learnCore.hasLog) 'learnCore': learnCore.toJson(),
      'mistakes': mistakes.map((e) => e.toJson()).toList(),
      'scanHistory': scanHistoryItems,
      'feedbacks': feedbacks,
      'history': hist,
      'ask': askPayload,
      'daily': {
        'offset': daily.offset,
        'ai':
            daily.ai?.map((q) => q.toJson()).toList() ??
            <Map<String, dynamic>>[],
      },
      'drafts': {'single': single.form.toJson(), 'exam': exam.form.toJson()},
      'settings': s,
    };
    if (!options.images) {
      stTrimBackupImages(payload, keep: 0);
    } else if (options.maxImages > 0) {
      // 只清空旧条目里的图片，保留最新的 maxImages 张
      stTrimBackupImages(payload, keep: options.maxImages);
    }
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 递归清理备份中的 data:image：
  /// - keep<=0：全部清空；
  /// - keep>0：每个数组从后往前数，只保留最后 keep 张图片（最近条目优先），其余清空。
  void stTrimBackupImages(Object? v, {required int keep}) {
    if (keep <= 0) {
      void clear(Object? node) {
        if (node is List) {
          for (var i = 0; i < node.length; i++) {
            final e = node[i];
            if (e is String) {
              if (e.startsWith('data:image/')) node[i] = '';
            } else {
              clear(e);
            }
          }
        } else if (node is Map) {
          for (final k in node.keys.toList()) {
            final e = node[k];
            if (e is String) {
              if (e.startsWith('data:image/')) node[k] = '';
            } else {
              clear(e);
            }
          }
        }
      }

      clear(v);
      return;
    }
    // 全备份统一计数：按遍历顺序（历史/会话数组靠前是旧记录）只保留最后 keep 张，
    // 避免每个数组各自保留 keep 张导致整体超出上限。
    var kept = 0;
    var total = 0;
    void count(Object? node) {
      if (node is List) {
        for (final e in node) {
          if (e is String && e.startsWith('data:image/')) {
            total++;
          } else {
            count(e);
          }
        }
      } else if (node is Map) {
        for (final e in node.values) {
          if (e is String && e.startsWith('data:image/')) {
            total++;
          } else {
            count(e);
          }
        }
      }
    }

    count(v);
    final allowed = total <= keep ? total : keep;
    void walk(Object? node) {
      if (node is List) {
        for (var i = 0; i < node.length; i++) {
          final e = node[i];
          if (e is String && e.startsWith('data:image/')) {
            kept++;
            if (kept <= total - allowed) node[i] = '';
          } else {
            walk(e);
          }
        }
      } else if (node is Map) {
        for (final k in node.keys.toList()) {
          final e = node[k];
          if (e is String && e.startsWith('data:image/')) {
            kept++;
            if (kept <= total - allowed) node[k] = '';
          } else {
            walk(e);
          }
        }
      }
    }

    walk(v);
  }

  /// 导出备份文件（默认完整备份；可传精简选项）
  /// 文件为 zip 包（内含 backup.json，deflate 压缩可抵消 base64 图片膨胀）。
  Future<void> exportData([BackupExportOptions options = BackupExportOptions.full]) async {
    final name = backupFileName(DateTime.now());
    try {
      final content = buildBackupJson(options);
      final r = await AppStore.exportFile(name, stZipBackup(content));
      if (r == null) {
        stToast('已取消导出');
        return;
      }
      stToast('已导出', 'success');
    } catch (e) {
      stToast('导出失败', 'warning');
    }
  }

  Future<void> importData() async {
    try {
      final bytes = await AppStore.importFile();
      if (bytes == null) return;
      final text = stUnzipBackup(bytes);
      if (text == null) {
        stToast('备份文件格式无效', 'warning');
        return;
      }
      await importBackupText(text);
    } catch (e) {
      stToast('导入失败', 'warning');
    }
  }

  /// 备份 JSON 打包成 zip（内含 backup.json，deflate 压缩；
  /// base64 图片膨胀约 33%，zip 可基本收回）
  Uint8List stZipBackup(String json) {
    final archive = Archive()
      ..addFile(ArchiveFile.string('backup.json', json));
    return Uint8List.fromList(ZipEncoder().encode(archive)!);
  }

  /// 解开备份文件字节：zip 包提取 backup.json（兼容任意 .json 条目），
  /// 旧版裸 JSON 原样返回；无效内容返回 null。
  String? stUnzipBackup(Uint8List bytes) {
    final isZip = bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        (bytes[2] == 0x03 || bytes[2] == 0x05 || bytes[2] == 0x07);
    if (!isZip) {
      try {
        final t = utf8.decode(bytes);
        return t.trim().startsWith('{') ? t : null;
      } catch (_) {
        return null;
      }
    }
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      ArchiveFile? pick;
      for (final f in archive.files) {
        final n = f.name.toLowerCase();
        if (n == 'backup.json') {
          pick = f;
          break;
        }
        if (pick == null && n.endsWith('.json')) pick = f;
      }
      if (pick == null) return null;
      return utf8.decode(pick.content as List<int>);
    } catch (_) {
      return null;
    }
  }

  /* ---------------- 自动备份（应用私有目录，覆盖导入 / 清空前自动落一份） ---------------- */

  Future<void> refreshAutoBackupInfo() async {
    try {
      final list = await AppStore.listAutoBackups();
      autoBackupPath = list.isEmpty ? '' : list.first;
      if (autoBackupPath.isEmpty) {
        autoBackupLabel = '';
      } else {
        String name = autoBackupPath.split(RegExp(r'[\\/]')).last;
        if (name.startsWith('autobackup-')) {
          name = name.substring('autobackup-'.length);
        }
        autoBackupLabel = name;
      }
    } catch (_) {
      autoBackupLabel = '';
      autoBackupPath = '';
    }
    stChanged();
  }

  /// 立即生成一份自动备份
  Future<bool> createAutoBackupNow() async {
    autoBackupBusy = true;
    stChanged();
    final ok = await stWriteAutoBackup('手动');
    autoBackupBusy = false;
    await refreshAutoBackupInfo();
    stToast(ok ? '已创建自动备份' : '自动备份失败', ok ? 'success' : 'warning');
    return ok;
  }

  /// 从指定自动备份恢复（整体替换，恢复前会先把当前数据另存一份）
  Future<bool> restoreAutoBackup(String path) async {
    try {
      final txt = await AppStore.readAutoBackup(path);
      if (txt == null || txt.isEmpty) {
        stToast('自动备份不存在', 'warning');
        return false;
      }
      return await importBackupText(txt, replace: true);
    } catch (_) {
      stToast('恢复失败', 'warning');
      return false;
    }
  }

  Future<void> restoreLatestAutoBackup() async {
    final list = await AppStore.listAutoBackups();
    if (list.isEmpty) {
      stToast('暂无自动备份', 'warning');
      return;
    }
    await restoreAutoBackup(list.first);
  }

  /// 汇总备份里的大致条目数（用于导入/导出说明与测试）
  Map<String, int> backupSummary(String text) {
    try {
      final data = jsonDecode(text);
      if (data is! Map) return const {};
      int n(Object? v) => v is List ? v.length : 0;
      final ask = data['ask'];
      var sessions = 0;
      if (ask is Map) sessions = ask['sessions'] is List ? (ask['sessions'] as List).length : 0;
      return {
        'history': n(data['history']),
        'ask': sessions,
        'favs': n(data['htmlFavs']),
        'mistakes': n(data['mistakes']),
      };
    } catch (_) {
      return const {};
    }
  }

  /// 导入备份文本（文件导入、二维码导入与蓝牙导入共用）；成功返回 true。
  /// 先完整解析校验，确认无误后再一次性提交到状态，避免损坏的备份只写入一半。
  ///
  /// - 仅真正「换机/新机空数据」时才整体覆盖本机数据；
  /// - 本机已有数据时默认合并：本机设置、资料与 API Key 保留，备份里新增的
  ///   批改记录、会话、演示、错题按 id 去重追加；
  /// - [replace] 为 true 时强制整体替换（会先自动生成一份本机备份以防误操作）。
  Future<bool> importBackupText(String text, {bool replace = false}) async {
    try {
      var raw = text;
      if (raw.startsWith('\uFEFF')) raw = raw.substring(1);
      final data = jsonDecode(raw);
      if (data is! Map) throw const FormatException('文件内容不是有效备份');
      final map = Map<String, dynamic>.from(data);
      final appTag = map['app'];
      if (appTag != null && appTag != 'shixue-ai') {
        throw const FormatException('不是拾学 AI 的备份文件');
      }
      const knownKeys = {
        'profile',
        'memory',
        'learnCore',
        'history',
        'mistakes',
        'scanHistory',
        'feedbacks',
        'htmlFavs',
        'agentMemory',
        'personalDescription',
        'ask',
        'daily',
        'drafts',
        'settings',
      };
      if (appTag == null && !knownKeys.any(map.containsKey)) {
        throw const FormatException('不是拾学 AI 的备份文件');
      }
      final exportedOptions = map['exportOptions'];
      final fromSlimBackup = exportedOptions is Map &&
          (exportedOptions['images'] == false || exportedOptions['html'] == false);
      final _ = fromSlimBackup;

      // 1) 先解析全部字段（此阶段不修改任何状态）
      Profile? newProfile;
      if (map['profile'] is Map) {
        newProfile = Profile.fromJson(
          Map<String, dynamic>.from(map['profile'] as Map),
        );
      }
      Memory? newMemory;
      if (map['memory'] is Map) {
        newMemory = Memory.fromJson(
          Map<String, dynamic>.from(map['memory'] as Map),
        );
      }
      List<HistoryEntry>? newHistory;
      if (map['history'] is List) {
        newHistory = (map['history'] as List)
            .whereType<Map>()
            .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e)))
            .where((h) => h.kind.isNotEmpty && h.report.isNotEmpty)
            .toList();
      }
      List<MistakeEntry>? newMistakes;
      if (map['mistakes'] is List) {
        newMistakes = (map['mistakes'] as List)
            .whereType<Map>()
            .map((e) => MistakeEntry.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.question.trim().isNotEmpty || e.errors.isNotEmpty)
            .take(120)
            .toList();
      }
      List<String>? newScanHistory;
      if (map['scanHistory'] is List) {
        newScanHistory = (map['scanHistory'] as List)
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .take(AppState.stKScanHistoryMax)
            .toList();
      }
      List<Map<String, String>>? newFeedbacks;
      if (map['feedbacks'] is List) {
        newFeedbacks = (map['feedbacks'] as List)
            .whereType<Map>()
            .map(
              (e) => {
                'text': (e['text'] ?? '').toString(),
                'time': (e['time'] ?? '').toString(),
              },
            )
            .where((e) => e['text']!.isNotEmpty)
            .take(AppState.stKFeedbackMax)
            .toList();
      }
      Settings? newSettings;
      if (map['settings'] is Map) {
        final keepKey = settings.llmKey;
        final s = Settings.fromJson(
          Map<String, dynamic>.from(map['settings'] as Map),
        );
        if (s.llmKey.isEmpty) s.llmKey = keepKey;
        s.accent = 'green';
        if (s.theme != 'light' && s.theme != 'dark' && s.theme != 'system') {
          s.theme = 'system';
        }
        newSettings = s;
      }
      var askPresent = false;
      AskRestoreData? newAsk;
      if (map['ask'] is Map) {
        askPresent = true;
        newAsk = stParseAskData(map['ask']);
      }
      var dailyPresent = false;
      var dailyAiPresent = false;
      List<DailyQuestion>? newDailyAi;
      int? newDailyOffset;
      if (map['daily'] is Map) {
        dailyPresent = true;
        final dailyData = map['daily'] as Map;
        final ai = dailyData['ai'];
        if (ai is List) {
          dailyAiPresent = true;
          final list = <DailyQuestion>[];
          for (final e in ai) {
            if (e is Map) {
              final q = DailyQuestion.fromJson(Map<String, dynamic>.from(e));
              if (q.stem.trim().isNotEmpty) list.add(q);
            }
          }
          newDailyAi = list;
        }
        final off = dailyData['offset'];
        if (off is num) newDailyOffset = off.toInt();
      }
      List<HtmlFavorite>? newFavs;
      if (map['htmlFavs'] is List) {
        newFavs = (map['htmlFavs'] as List)
            .whereType<Map>()
            .map((e) => HtmlFavorite.fromJson(Map<String, dynamic>.from(e)))
            .where((f) => f.id.isNotEmpty && f.html.trim().isNotEmpty)
            .toList();
      }
      String? newPersonalDescription;
      if (map.containsKey('personalDescription')) {
        newPersonalDescription = (map['personalDescription'] ?? '')
            .toString()
            .trim();
      }
      List<AgentMemoryItem>? newAgentMemory;
      if (map['agentMemory'] is List) {
        newAgentMemory = (map['agentMemory'] as List)
            .whereType<Map>()
            .map((e) => AgentMemoryItem.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.id.isNotEmpty && e.content.isNotEmpty)
            .take(100)
            .toList();
      }
      Map<String, dynamic>? newLearnCore;
      if (map['learnCore'] is Map) {
        newLearnCore = Map<String, dynamic>.from(map['learnCore'] as Map);
      }
      SingleForm? newSingleDraft;
      ExamForm? newExamDraft;
      if (map['drafts'] is Map) {
        final drafts = map['drafts'] as Map;
        if (drafts['single'] is Map) {
          newSingleDraft = SingleForm.fromJson(
            Map<String, dynamic>.from(drafts['single'] as Map),
          );
        }
        if (drafts['exam'] is Map) {
          newExamDraft = ExamForm.fromJson(
            Map<String, dynamic>.from(drafts['exam'] as Map),
          );
        }
      }

      // 2) 全部字段解析成功后再提交，避免半途失败留下半套数据
      // 本机是否已有数据：决定「整体覆盖（换机）」还是「合并（本机已有记录）」
      final hasLocal = stHasLocalUserData();
      final doReplace = replace || !hasLocal;
      if (doReplace && hasLocal) {
        await stWriteAutoBackup('替换前自动备份');
      }

      // 导入前先取消正在生成的答疑，避免新旧会话交错
      stCancelAllAskRunning();

      var added = 0;
      if (doReplace) {
        if (newProfile != null) profile = newProfile;
        if (newMemory != null) memory = newMemory;
        if (newHistory != null) {
          history = newHistory;
          currentId = '';
        }
        if (newMistakes != null) mistakes = newMistakes;
        // 模型日志：整体替换；备份没有 learnCore 时清空，稍后由历史/错题回填
        learnCore.clear();
        if (newLearnCore != null) {
          try {
            learnCore.restore(newLearnCore);
          } catch (_) {}
        }
        if (newScanHistory != null) scanHistoryItems = newScanHistory;
        if (newFeedbacks != null) feedbacks = newFeedbacks;
        if (newSettings != null) {
          settings = newSettings;
          // 备份文件不含 API Key：从独立 Key 存档回填，避免恢复备份后丢失
          await stRestoreLlmKey();
          stApplyRuntimeModes();
          ime.setEnabled(settings.imeEnabled);
          ime.setLayout(settings.imeLayout);
        }
        if (askPresent) {
          if (newAsk != null) {
            stApplyAskRestore(newAsk);
          } else {
            stInitAskSessions();
          }
        }
        if (dailyPresent) {
          if (dailyAiPresent) {
            daily.ai = (newDailyAi == null || newDailyAi.isEmpty)
                ? null
                : newDailyAi;
          }
          if (newDailyOffset != null) daily.offset = newDailyOffset;
        }
        if (newFavs != null) htmlFavs = newFavs;
        if (newPersonalDescription != null) {
          personalDescription = newPersonalDescription;
        }
        if (newAgentMemory != null) agentMemoryNotes = newAgentMemory;
        if (newSingleDraft != null) single.form = newSingleDraft;
        if (newExamDraft != null) exam.form = newExamDraft;
      } else {
        // 合并：本机设置 / 资料 / API Key / 草稿一律保留，只补充备份里没有的内容
        if (newHistory != null) {
          final ids = history.map((e) => e.id).toSet();
          for (final h in newHistory) {
            if (h.id.isEmpty || ids.add(h.id)) {
              history.insert(0, h);
              added++;
            }
          }
        }
        if (newMistakes != null) {
          final keys = mistakes
              .map((e) => e.id.isNotEmpty ? e.id : '${e.question.trim()}|${e.savedAt}')
              .toSet();
          for (final m in newMistakes) {
            final key = m.id.isNotEmpty ? m.id : '${m.question.trim()}|${m.savedAt}';
            if (keys.add(key)) {
              mistakes.add(m);
              added++;
            }
          }
        }
        // 模型日志按 itemId 合并（本机观测保留，补入备份新增的观测）
        if (newLearnCore != null) {
          try {
            learnCore.merge(newLearnCore);
          } catch (_) {}
        }
        if (newFavs != null) {
          final ids = htmlFavs.map((f) => f.id).toSet();
          for (final f in newFavs) {
            if (ids.add(f.id)) {
              htmlFavs.add(f);
              added++;
            }
          }
        }
        if (newAsk != null) {
          stSyncAskRef();
          final ids = askSessions.map((s) => s.id).toSet();
          for (final s in newAsk.sessions) {
            if (ids.add(s.id)) {
              askSessions.add(s);
              added++;
            }
          }
        }
        if (newAgentMemory != null) {
          final ids = agentMemoryNotes.map((e) => e.id).toSet();
          for (final m in newAgentMemory) {
            if (ids.add(m.id)) {
              agentMemoryNotes.add(m);
              added++;
            }
          }
        }
        if (newMemory != null) {
          // 合并薄弱点：同知识点取较高掌握度（本机优先）
          final existing = {for (final p in memory.points) p.kp: p};
          for (final p in newMemory.points) {
            final cur = existing[p.kp];
            if (cur == null) {
              memory.points.add(p);
              added++;
            } else if (p.mastery > cur.mastery) {
              cur.mastery = p.mastery;
            }
          }
        }
        if (newPersonalDescription != null &&
            newPersonalDescription.isNotEmpty &&
            personalDescription.trim().isEmpty) {
          personalDescription = newPersonalDescription;
        }
        // 本机资料为空时（未改名 / 无头像）才用备份资料补齐，不覆盖已有资料
        if (newProfile != null) {
          if (profile.name.trim().isEmpty || profile.name == '高三学习者') {
            if (newProfile.name.trim().isNotEmpty) {
              profile.name = newProfile.name;
            }
          }
          if (!profile.hasAvatar && newProfile.hasAvatar) {
            profile.avatar = newProfile.avatar;
          }
        }
        if (newScanHistory != null && scanHistoryItems.isEmpty) {
          scanHistoryItems = newScanHistory;
        }
        if (newFeedbacks != null && feedbacks.isEmpty) {
          feedbacks = newFeedbacks;
        }
        if (dailyPresent &&
            daily.ai == null &&
            dailyAiPresent &&
            newDailyAi != null &&
            newDailyAi.isNotEmpty) {
          daily.ai = newDailyAi;
        }
        // 设置：本机没有 API Key 时用备份中的接入配置补齐（Key 仍不写入）
        if (newSettings != null &&
            settings.llmKey.trim().isEmpty &&
            newSettings.llmBaseUrl.trim().isNotEmpty) {
          settings.llmBaseUrl = newSettings.llmBaseUrl;
          settings.llmModel = newSettings.llmModel;
          settings.llmVisionModel = newSettings.llmVisionModel;
        }
      }
      // 补全观测：旧备份没有 learnCore、或合并导入带入新历史/错题时，按 itemId 幂等回填
      try {
        await stBackfillLearnCore(save: false);
      } catch (_) {}
      await stSaveAll();
      stRefreshStats();
      await stRefreshDevice();
      if (doReplace) {
        stToast('已导入备份', 'success');
      } else {
        stToast('已合并导入 $added 项：本机设置与 API Key 保持不变', 'success');
      }
      stChanged();
      return true;
    } catch (e) {
      stToast('导入失败', 'warning');
      stChanged();
      return false;
    }
  }

  /// 本机是否已有用户数据（用于判断导入时是整体替换还是合并）
  bool stHasLocalUserData() {
    return history.isNotEmpty ||
        mistakes.isNotEmpty ||
        htmlFavs.isNotEmpty ||
        agentMemoryNotes.isNotEmpty ||
        personalDescription.trim().isNotEmpty ||
        profile.hasAvatar ||
        (profile.name.trim().isNotEmpty && profile.name != '高三学习者') ||
        askSessions.any((s) => AskSession.hasUser(s.messages)) ||
        memory.weak.isNotEmpty ||
        learnCore.hasLog ||
        settings.llmKey.trim().isNotEmpty;
  }

  /// 覆盖本机数据前自动写一份「替换前自动备份」到应用私有目录（不弹系统界面），
  /// 防止误操作丢失数据；返回是否写入成功。
  Future<bool> stWriteAutoBackup(String reason) async {
    try {
      final content = buildBackupJson();
      final dt = DateTime.now();
      String p(int n) => n.toString().padLeft(2, '0');
      final name =
          'autobackup-${dt.year}${p(dt.month)}${p(dt.day)}-${p(dt.hour)}${p(dt.minute)}${p(dt.second)}.json';
      final path = await AppStore.writeAutoBackup(name, content);
      return path != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> clearAllData() async {
    if (!clearArmed) {
      clearArmed = true;
      stArmTimer?.cancel();
      stArmTimer = Timer(const Duration(seconds: 5), () {
        clearArmed = false;
        stChanged();
      });
      stChanged();
      return;
    }
    stArmTimer?.cancel();
    stClearPartTimer?.cancel();
    clearArmed = false;
    clearPartArmed = '';
    stClearTyping();
    stSingleCancel?.cancel();
    stSingleCancel = null;
    stExamCancel?.cancel();
    stExamCancel = null;
    stTutorCancel?.cancel();
    stTutorCancel = null;
    stCancelAllAskRunning();
    // 全部清除前自动留一份本机备份（应用私有目录），误触后可恢复
    if (stHasLocalUserData()) {
      await stWriteAutoBackup('清空前自动备份');
    }
    resetSingle();
    exam.form = ExamForm();
    exam.report = null;
    exam.loading = false;
    stStopPulse();
    stInitAskSessions();
    history = [];
    mistakes = [];
    learnCore.clear();
    htmlFavs = [];
    agentMemoryNotes = [];
    personalDescription = '';
    currentId = '';
    profile = Profile();
    memory = Memory();
    settings = Settings();
    stApplyRuntimeModes();
    ime.setEnabled(false);
    ime.setLayout('qwerty');
    settingsDraft = Settings();
    // clearData 已同步清掉独立 Key 存档
    daily.ai = null;
    daily.offset = 0;
    dailySub = 'rec';
    introFeedback = '';
    await AppStore.clearData();
    statsBytes = 0;
    statsKb = '0.0';
    await stRefreshDevice();
    closeSheet();
    sheet = '';
    sheetBack.clear();
    tab = AppState.kRootTab;
    correctMode = 'single';
    correctView = 'idle';
    stResetNav();
    stToast('已清空', 'success');
  }
}
