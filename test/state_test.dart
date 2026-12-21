import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';
import 'package:shixue_ai/theme.dart';

Future<AppState> _freshApp() async {
  await AppStore.clearData();
  final app = AppState();
  await app.init();
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppStore.debugExportFile = null;
    AppStore.debugImportFile = null;
  });

  test('未配置 API 时 needsSetup / modeLabel 明确提示', () async {
    final app = await _freshApp();
    expect(app.needsSetup, true);
    expect(app.modeLabel, '未配置 API');

    app.settings.mode = 'dify';
    expect(app.needsSetup, true);
    expect(app.modeLabel, '未配置 API');
    app.settings.workflowKey = 'wf-1';
    expect(app.needsSetup, false);
    expect(app.modeLabel, 'Dify 接入');
    app.dispose();
  });

  test('设置草稿：编辑不生效，取消后原设置保持不变', () async {
    final app = await _freshApp();
    app.openSettings();
    expect(app.sheet, 'settings');
    app.settingsDraft
      ..llmKey = 'sk-draft'
      ..llmModel = 'gpt-4o-mini'
      ..theme = 'light';
    // 草稿改动不影响正式设置
    expect(app.settings.llmKey, '');
    expect(app.settings.llmModel, 'deepseek-chat');
    expect(app.isDark, true);
    app.closeSheet();
    expect(app.sheet, '');
    expect(app.settings.llmKey, '');
    expect(app.needsSetup, true);
    app.dispose();
  });

  test('保存设置：校验必填项；成功后整体提交并提示明文 HTTP 风险', () async {
    final app = await _freshApp();
    app.openSettings();
    app.settingsDraft
      ..llmBaseUrl = ''
      ..llmKey = ''
      ..llmModel = '';
    app.saveSettings();
    expect(app.toast.text, contains('Base URL'));
    expect(app.sheet, 'settings'); // 校验失败不关闭页面
    expect(app.needsSetup, true);

    app.settingsDraft
      ..llmBaseUrl = 'http://api.example.com/v1'
      ..llmKey = 'sk-real'
      ..llmModel = 'deepseek-chat';
    app.saveSettings();
    expect(app.sheet, '');
    expect(app.settings.llmKey, 'sk-real');
    expect(app.needsSetup, false);
    expect(app.modeLabel, '大模型 API');
    expect(app.toast.theme, 'warning');
    expect(app.toast.text, contains('明文 HTTP'));

    // Dify 模式：必须有 Workflow Key
    app.openSettings();
    app.settingsDraft
      ..mode = 'dify'
      ..baseUrl = 'https://api.dify.ai/v1'
      ..workflowKey = '';
    app.saveSettings();
    expect(app.toast.text, contains('Workflow App Key'));
    expect(app.sheet, 'settings');
    app.dispose();
  });

  test('isInsecureUrl：仅公网明文 HTTP 判定为不安全', () {
    expect(AppState.isInsecureUrl('https://api.deepseek.com/v1'), false);
    expect(AppState.isInsecureUrl('http://api.deepseek.com/v1'), true);
    expect(AppState.isInsecureUrl('http://127.0.0.1:11434/v1'), false);
    expect(AppState.isInsecureUrl('http://localhost:11434/v1'), false);
    expect(AppState.isInsecureUrl('http://192.168.1.8:8000/v1'), false);
    expect(AppState.isInsecureUrl(''), false);
  });

  test('导出备份：默认剥离图片且不含 Key；含图片时保留；导入可恢复答疑与每日题', () async {
    final app = await _freshApp();
    app.settings
      ..llmBaseUrl = 'https://api.deepseek.com/v1'
      ..llmKey = 'sk-secret'
      ..llmModel = 'deepseek-chat'
      ..workflowKey = 'wf-secret';
    const img = 'data:image/jpeg;base64,AAAA';
    app.history.add(HistoryEntry(
      id: 'h1',
      kind: 'single',
      title: '测试题',
      report: {
        'score': 8,
        'fullScore': 10,
        'errors': [],
      },
      form: SingleForm(question: '题目', qImg: img).toJson(),
      chat: [ChatMsg(role: 'user', text: '追问', image: img)],
    ));
    app.ask.messages.add(ChatMsg(role: 'user', text: '问个问题', image: img));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '这是回答'));
    app.daily.offset = 3;
    app.daily.ai = [
      DailyQuestion(id: 'd1', kp: '函数', stem: '每日题 1', reason: '理由')
    ];

    String? captured;
    var exportedName = '';
    AppStore.debugExportFile = (name, content) async {
      exportedName = name;
      captured = content;
      return '/download/$name';
    };

    // 1) 不含图片
    await app.exportData();
    expect(exportedName, startsWith('拾学AI-备份-'));
    final slim = jsonDecode(captured!) as Map<String, dynamic>;
    expect(slim['version'], kAppVersion);
    expect(slim.containsKey('app'), true);
    expect((slim['settings'] as Map).containsKey('llmKey'), false);
    expect((slim['settings'] as Map).containsKey('workflowKey'), false);
    final slimHist = (slim['history'] as List).first as Map<String, dynamic>;
    expect((slimHist['form'] as Map)['qImg'], '');
    expect(((slimHist['chat'] as List).first as Map)['image'], '');
    final slimAsk = ((slim['ask'] as Map)['messages'] as List).cast<Map>();
    expect(slimAsk.any((m) => m['text'] == '问个问题'), true);
    expect(slimAsk.any((m) => m['text'] == '问个问题' && (m['image'] ?? '') == ''),
        true);
    expect((slim['daily'] as Map)['offset'], 3);
    expect(((slim['daily'] as Map)['ai'] as List).length, 1);
    expect(app.toast.text, contains('不含图片'));
    expect(app.toast.text, contains('不含 API Key'));

    // 2) 含图片
    captured = null;
    await app.exportData(includeImages: true);
    final full = jsonDecode(captured!) as Map<String, dynamic>;
    final fullHist = (full['history'] as List).first as Map<String, dynamic>;
    expect((fullHist['form'] as Map)['qImg'], img);
    expect(((fullHist['chat'] as List).first as Map)['image'], img);
    expect(app.toast.text, contains('含图片'));
    expect(captured!.length, greaterThan(0));

    // 3) 导入含图片的备份：恢复答疑与每日题，保留本机 Key，切到浅色主题
    final backup = jsonEncode({
      'app': 'shixue-ai',
      'version': kAppVersion,
      'settings': {
        'mode': 'llm',
        'llmBaseUrl': 'https://api.deepseek.com/v1',
        'llmKey': '',
        'llmModel': 'deepseek-chat',
        'theme': 'light',
        'accent': 'green',
      },
      'ask': {
        'messages': [
          {'role': 'user', 'text': '导入的问题', 'image': ''},
          {'role': 'ai', 'text': '导入的回答'},
        ]
      },
      'daily': {
        'offset': 4,
        'ai': [
          {'id': 'x1', 'kp': '数列', 'stem': '导入的每日题'}
        ]
      },
    });
    AppStore.debugImportFile = () async => backup;
    await app.importData();
    expect(app.ask.messages.any((m) => m.text == '导入的问题'), true);
    expect(app.ask.messages.any((m) => m.text == '导入的回答'), true);
    expect(app.ask.messages.first.role, 'ai'); // 补回欢迎语
    expect(app.daily.offset, 4);
    expect(app.daily.ai?.first.stem, '导入的每日题');
    expect(app.settings.llmKey, 'sk-secret'); // 不覆盖本机已填的 Key
    expect(app.isDark, false);
    expect(C.dark, false);

    // 清理全局主题状态
    app.setTheme('dark');
    expect(C.dark, true);
    app.dispose();
  });

  test('加载中按返回键：取消批改而不是离开页面；取消可复位', () async {
    final app = await _freshApp();
    app.tab = 'correct';
    app.correctView = 'single';
    app.single.loading = true;
    expect(app.handleBack(), true);
    expect(app.single.loading, false);
    expect(app.tab, 'correct');
    expect(app.correctView, 'single');
    expect(app.toast.text, '已取消本次批改');

    app.correctView = 'exam';
    app.exam.loading = true;
    expect(app.handleBack(), true);
    expect(app.exam.loading, false);
    expect(app.toast.text, '已取消整卷批改');
    app.dispose();
  });

  test('答疑记录与讲题对话写入本地快照', () async {
    final app = await _freshApp();
    app.ask.messages.add(ChatMsg(role: 'user', text: '最近的问题'));
    app.ask.messages.add(ChatMsg(role: 'ai', text: '最近的回答'));
    app.single.chat.add(ChatMsg(role: 'user', text: '追问一下'));
    app.single.chat.add(ChatMsg(role: 'ai', text: '讲题回答'));
    app.pushHistory(HistoryEntry(
      id: 'h-cur',
      kind: 'single',
      title: '讲题记录',
      report: {'score': 9, 'fullScore': 10, 'errors': []},
    ));
    app.currentId = 'h-cur';
    app.syncCurrentHistory();
    await Future<void>.delayed(const Duration(milliseconds: 120));

    final raw = await AppStore.readData();
    expect(raw, isNotNull);
    final j = jsonDecode(raw!) as Map<String, dynamic>;
    final askMsgs = ((j['ask'] as Map)['messages'] as List).cast<Map>();
    expect(askMsgs.any((m) => m['text'] == '最近的问题'), true);
    expect(askMsgs.any((m) => m['text'] == '最近的回答'), true);
    final hist = (j['history'] as List).first as Map<String, dynamic>;
    final chat = (hist['chat'] as List).cast<Map>();
    expect(chat.any((m) => m['text'] == '讲题回答'), true);
    app.dispose();
  });

  test('相似题按需生成：批改后为空，点击举一反三才生成并写入历史', () async {
    final app = await _freshApp();
    app.goCorrect('single');
    app.fillSampleForCurrent();
    await app.runSingle();
    final rep = app.single.report;
    expect(rep, isNotNull);
    expect(rep!.similar, isEmpty);
    // 离线示例不再自动写入历史；补一条真实记录验证相似题持久化
    expect(app.currentId.isEmpty, true);
    final id = app.pushHistory(HistoryEntry(
      kind: 'single',
      title: '相似题测试',
      time: DateTime.now().toIso8601String(),
      report: rep.toJson(),
      form: app.single.form.toJson(),
    ));
    app.currentId = id;

    await app.generateSimilar();
    expect(app.single.similarLoading, false);
    expect(app.single.report!.similar, isNotEmpty);
    final hist = app.history.firstWhere((h) => h.id == id);
    expect((hist.report['similar'] as List), isNotEmpty);

    // 再次点击可重新生成（替换为新列表）
    final firstStem = rep.similar.first.stem;
    await app.generateSimilar();
    expect(app.single.report!.similar.first.stem, firstStem);
    expect(app.toast.text, contains('相似题'));
    app.dispose();
  });
}
