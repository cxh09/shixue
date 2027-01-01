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

  test('批改记录不设保留上限：新增全部保留，不再裁剪最早记录', () async {
    final app = await _freshApp();
    app.history
      ..clear()
      ..addAll(List.generate(40, (i) => _hist('h$i')));

    final id = app.pushHistory(_hist('new'));
    expect(id, isNotEmpty);
    expect(app.history.length, 41);
    expect(app.history.first.id, 'new');
    expect(app.history.last.id, 'h39');
    app.dispose();
  });

  test('读取本地数据不再按条数截断批改记录', () async {
    final app = await _freshApp();
    app.history
      ..clear()
      ..addAll(List.generate(60, (i) => _hist('h$i')));
    await app.saveNow();
    app.dispose();

    final restored = AppState();
    await restored.init();
    expect(restored.history.length, 60);
    restored.dispose();
  });

  test('会话与演示收藏不设保留上限：全部保留，读档不截断', () async {
    final app = await _freshApp();
    app.askSessions = List.generate(
      40,
      (i) => AskSession(
        id: 's$i',
        createdAt: '2026-12-30T10:00:00',
        updatedAt: '2026-12-30T10:00:00',
        messages: [
          ChatMsg(role: 'user', text: '问题 $i'),
          ChatMsg(role: 'ai', text: '回答 $i'),
        ],
      ),
    );
    app.currentAskId = app.askSessions.first.id;
    app.ask.messages = app.askSessions.first.messages;
    app.htmlFavs = List.generate(
      60,
      (i) => HtmlFavorite(
        id: 'f$i',
        title: '演示 $i',
        html: '<html>demo $i</html>',
        createdAt: '2026-12-30T10:00:00',
      ),
    );
    await app.saveNow();
    app.dispose();

    final restored = AppState();
    await restored.init();
    expect(restored.askSessions.length, 40);
    expect(restored.htmlFavs.length, 60);
    restored.dispose();
  });
}
