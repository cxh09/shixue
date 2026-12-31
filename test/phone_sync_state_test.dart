import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/phone_sync_html.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

const _imgA = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
const _imgB = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9agAAAABJRU5ErkJggg==';

PhoneSyncItem _img(String data, {String name = '图片'}) =>
    PhoneSyncItem(kind: 'image', image: data, name: name, size: data.length);

String _keyOf(String data) {
  var h = 0x811c9dc5;
  for (final c in data.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await AppStore.clearData();
  });

  test('答疑页：手机联动文字追加到输入框、图片加入待发送；撤回按内容哈希移除', () async {
    final app = AppState();
    addTearDown(app.dispose);
    await app.init();
    app.tab = 'ask';

    app.applyPhoneSyncItem(const PhoneSyncItem(kind: 'text', text: '第一行'));
    app.applyPhoneSyncItem(const PhoneSyncItem(kind: 'text', text: '第二行'));
    expect(app.ask.input, '第一行\n第二行');

    app.applyPhoneSyncItem(_img(_imgA, name: '题1.png'));
    app.applyPhoneSyncItem(_img(_imgB, name: '题2.png'));
    expect(app.ask.pendingImages.length, 2);

    // 撤回第一张（按内容哈希定位）
    app.removePhoneSyncItem('1', _keyOf(_imgA));
    expect(app.ask.pendingImages, [_imgB]);

    // 撤回不存在的 key 不报错
    app.removePhoneSyncItem('2', 'deadbeef');
    expect(app.ask.pendingImages.length, 1);
  });

  test('答疑页：图片最多 9 张，超出提示且不再加入', () async {
    final app = AppState();
    addTearDown(app.dispose);
    await app.init();
    app.tab = 'ask';
    for (var i = 0; i < 12; i++) {
      app.applyPhoneSyncItem(_img('$_imgA#$i'));
    }
    expect(app.ask.pendingImages.length, 9);
    expect(app.toast.text, contains('9'));
  });

  test('批改单题：手机图片写入题目照片；已有题目照片后拒绝覆盖', () async {
    final app = AppState();
    addTearDown(app.dispose);
    await app.init();
    app.tab = 'correct';
    app.correctMode = 'single';

    app.applyPhoneSyncItem(_img(_imgA));
    expect(app.single.form.qImg, _imgA);

    // 已有 qImg 且题目文字为空 → 不再覆盖
    app.applyPhoneSyncItem(_img(_imgB));
    expect(app.single.form.qImg, _imgA);
    expect(app.single.form.aImg, '');

    // 撤回题目照片
    app.removePhoneSyncItem('3', _keyOf(_imgA));
    expect(app.single.form.qImg, '');
  });

  test('批改整卷：手机图片追加到 pageImages，撤回移除对应页', () async {
    final app = AppState();
    addTearDown(app.dispose);
    await app.init();
    app.tab = 'correct';
    app.correctMode = 'exam';

    app.applyPhoneSyncItem(_img(_imgA));
    app.applyPhoneSyncItem(_img(_imgB));
    expect(app.exam.form.pageImages, [_imgA, _imgB]);

    app.removePhoneSyncItem('4', _keyOf(_imgA));
    expect(app.exam.form.pageImages, [_imgB]);
  });

  test('撤回文字：只提示，不动输入框', () async {
    final app = AppState();
    addTearDown(app.dispose);
    await app.init();
    app.tab = 'ask';
    app.applyPhoneSyncItem(const PhoneSyncItem(kind: 'text', text: 'hello'));
    app.removePhoneSyncItem('5', 'text');
    expect(app.ask.input, 'hello');
    expect(app.toast.text, contains('撤回'));
  });

  test('PhoneSyncItem.deleteKey 与 state._syncKeyOfImage 对齐', () {
    final item = _img(_imgA);
    expect(item.deleteKey, _keyOf(_imgA));
    final f = parsePhoneSyncPayload(jsonEncode({
      'kind': 'file', 'name': '讲义.pdf', 'data': 'data:application/pdf;base64,aGVsbG8=',
    }));
    expect(f.deleteKey, '讲义.pdf');
    expect(parsePhoneSyncPayload(jsonEncode({'kind': 'text', 'text': 'x'})).deleteKey, 'text');
  });
}
