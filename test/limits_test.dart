import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

Future<AppState> _freshApp() async {
  await AppStore.clearData();
  final app = AppState();
  await app.init();
  return app;
}

HistoryEntry _hist(String id) => HistoryEntry(
      id: id,
      kind: 'single',
      title: '题 $id',
      report: const {
        'score': 8,
        'fullScore': 10,
        'errors': [],
      },
      form: SingleForm(question: '题目 $id').toJson(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('调小批改记录上限：立即裁剪最早的记录并提示', () async {
    final app = await _freshApp();
    app.history
      ..clear()
      ..addAll(List.generate(25, (i) => _hist('h$i')));

    app.setHistoryLimit(10);
    expect(app.settings.historyLimit, 10);
    expect(app.history.length, 10);
    // 保留的是靠前的（较新的）记录
    expect(app.history.first.id, 'h0');
    expect(app.toast.text, contains('清理超出记录'));
    app.dispose();
  });

  test('新增批改记录超出上限时裁剪并提示，不静默丢弃', () async {
    final app = await _freshApp();
    app.setHistoryLimit(10);
    app.history
      ..clear()
      ..addAll(List.generate(10, (i) => _hist('h$i')));

    final id = app.pushHistory(_hist('new'));
    expect(id, isNotEmpty);
    expect(app.history.length, 10);
    expect(app.history.first.id, 'new');
    expect(app.toast.text, contains('保留上限'));
    app.dispose();
  });

  test('调小会话与收藏上限：立即裁剪并提示', () async {
    final app = await _freshApp();
    app.askSessions = List.generate(
      40,
      (i) => AskSession(
        id: 's$i',
        createdAt: '2026-12-30T10:00:0$i',
        updatedAt: '2026-12-30T10:00:0$i',
        messages: [
          ChatMsg(role: 'user', text: '问题 $i'),
          ChatMsg(role: 'ai', text: '回答 $i'),
        ],
      ),
    );
    app.currentAskId = app.askSessions.first.id;

    app.setSessionLimit(10);
    expect(app.settings.sessionLimit, 10);
    // 当前会话始终保留，其余按保留上限裁剪到 10 个（含当前会话）
    expect(app.askSessions.any((s) => s.id == app.currentAskId), true);
    expect(app.askSessions.length, lessThanOrEqualTo(11));
    expect(app.toast.text, contains('清理超出会话'));

    app.htmlFavs = List.generate(
      60,
      (i) => HtmlFavorite(
        id: 'f$i',
        title: '演示 $i',
        html: '<html>demo $i</html>',
        createdAt: '2026-12-30T10:00:00',
      ),
    );
    app.setFavLimit(20);
    expect(app.settings.favLimit, 20);
    expect(app.htmlFavs.length, 20);
    expect(app.htmlFavs.first.id, 'f0');
    expect(app.toast.text, contains('清理超出收藏'));
    app.dispose();
  });

  test('保留上限写入本地快照，重启后仍生效', () async {
    final app = await _freshApp();
    app.setHistoryLimit(50);
    app.setSessionLimit(50);
    app.setFavLimit(100);
    await app.saveNow();
    app.dispose();

    final restored = AppState();
    await restored.init();
    expect(restored.settings.historyLimit, 50);
    expect(restored.settings.sessionLimit, 50);
    expect(restored.settings.favLimit, 100);
    restored.dispose();
  });
}
