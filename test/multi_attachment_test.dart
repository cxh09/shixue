import 'package:flutter_test/flutter_test.dart';
import 'package:shixue_ai/models.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/store.dart';

const _img = 'data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/yQALCAABAAEBAREA/8wABgAQEAX/2gAIAQEAAD8A0s8g/9k=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppStore.debugPickImage = null;
    AppStore.debugPickMultiImages = null;
    AppStore.debugPickDocument = null;
  });

  test('AskState 单值兼容读写与多附件列表同步', () {
    final ask = AskState();
    expect(ask.pendingImage, '');
    expect(ask.pendingDoc, isNull);

    ask.pendingImage = _img;
    expect(ask.pendingImages.length, 1);
    ask.pendingImages.add('data:image/jpeg;base64,AAAA');
    expect(ask.pendingImage, _img);
    expect(ask.pendingImages.length, 2);

    ask.pendingImage = '';
    expect(ask.pendingImages, isEmpty);

    final d1 = DocAttachment(name: 'a.pdf', fileId: 'f1', uploading: false);
    final d2 = DocAttachment(name: 'b.pdf', fileId: 'f2', uploading: false);
    ask.pendingDoc = d1;
    ask.pendingDocs.add(d2);
    expect(ask.pendingDoc, d1);
    expect(ask.pendingDocs.length, 2);
    ask.pendingDoc = null;
    expect(ask.pendingDocs, isEmpty);
  });

  test('一次选多张图片：连续追加且不覆盖，最多 9 张', () async {
    final app = AppState();
    addTearDown(app.dispose);
    AppStore.debugPickMultiImages = () async => List.generate(4, (i) => '$_img#i$i');

    await app.pickAskImage();
    expect(app.ask.pendingImages.length, 4);
    expect(app.ask.pendingImages.first, '$_img#i0');

    await app.pickAskImage();
    expect(app.ask.pendingImages.length, 8);

    await app.pickAskImage();
    expect(app.ask.pendingImages.length, 9);
    expect(app.ask.pendingImages.last, '$_img#i0');
  });

  test('相册多选仍兼容单张注入测试', () async {
    final app = AppState();
    addTearDown(app.dispose);
    AppStore.debugPickImage = (_) async => '$_img#single';
    await app.pickAskImage();
    expect(app.ask.pendingImages, ['$_img#single']);
  });

  test('ChatMsg 多图与多文档 getter 同时包含首项与附加项', () {
    final m = ChatMsg(
      image: _img,
      extraImages: ['$_img#2', '$_img#3'],
      docId: 'f1',
      extraDocIds: ['f2'],
    );
    expect(m.allImages.length, 3);
    expect(m.allDocIds, ['f1', 'f2']);

    final json = m.toJson();
    final restored = ChatMsg.fromJson(json);
    expect(restored.allImages, m.allImages);
    expect(restored.allDocIds, m.allDocIds);
  });

  test('文档可逐个追加，删除指定文档不影响其它', () {
    final app = AppState();
    addTearDown(app.dispose);
    final d1 = DocAttachment(name: 'a.pdf', fileId: 'f1', uploading: false);
    final d2 = DocAttachment(name: 'b.pdf', fileId: 'f2', uploading: false);
    app.ask.pendingDocs
      ..add(d1)
      ..add(d2);
    app.removePendingDoc(d1);
    expect(app.ask.pendingDocs.length, 1);
    expect(app.ask.pendingDocs.first, d2);
    app.removePendingDoc();
    expect(app.ask.pendingDocs, isEmpty);
  });
}
