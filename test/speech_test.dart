import 'dart:ui' show Offset, Rect;

import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/speech.dart';
import 'package:shixue_ai/speech_engine.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/voice_overlay.dart';

/// 用内存替身替换离线语音引擎（voice_recognizer 依赖原生库，单测环境不可用）
class FakeSpeechEngine implements SpeechEngine {
  @override
  void Function(String type, String text)? onEvent;

  bool available = true;
  bool listening = false;
  int startCount = 0;
  int stopCount = 0;
  int cancelCount = 0;
  int preloadCount = 0;

  /// stop 时返回的识别结果
  String nextResult = '最终结果';

  /// 模拟没有听清（空结果）
  bool emptyResult = false;

  /// 非空则模拟 start 失败并给出该错误文案
  String? failWith;

  void reset() {
    available = true;
    listening = false;
    startCount = 0;
    stopCount = 0;
    cancelCount = 0;
    preloadCount = 0;
    nextResult = '最终结果';
    emptyResult = false;
    failWith = null;
  }

  @override
  Future<void> preload() async {
    preloadCount++;
  }

  @override
  Future<void> start() async {
    startCount++;
    if (failWith != null) {
      onEvent?.call('error', failWith!);
      onEvent?.call('end', '');
      return;
    }
    listening = true;
  }

  @override
  Future<void> stop() async {
    stopCount++;
    if (!listening) return;
    listening = false;
    if (emptyResult) {
      onEvent?.call('error', '未能听清，请重试');
    } else {
      onEvent?.call('result', nextResult);
    }
    onEvent?.call('end', '');
  }

  @override
  Future<void> cancel() async {
    cancelCount++;
    listening = false;
    onEvent?.call('end', '');
  }

  /// 模拟引擎在识别过程中推送的事件
  void emit(String type, String text) => onEvent?.call(type, text);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fake = FakeSpeechEngine();

  setUp(() {
    fake.reset();
    Speech.onEvent = null;
    Speech.debugEngine = fake;
  });

  test('Speech: 门面把事件与调用转发给平台引擎', () async {
    final events = <String>[];
    Speech.onEvent = (type, text) => events.add('$type:$text');
    expect(Speech.available, true);
    expect(Speech.listening, false);

    await Speech.preload();
    expect(fake.preloadCount, 1);

    await Speech.start();
    expect(fake.startCount, 1);
    expect(Speech.listening, true);
    expect(events, isEmpty);

    fake.emit('partial', '今天');
    fake.emit('result', '今天学什么');
    expect(events, ['partial:今天', 'result:今天学什么']);

    await Speech.stop();
    expect(fake.stopCount, 1);
    expect(Speech.listening, false);
    expect(events, ['partial:今天', 'result:今天学什么', 'result:最终结果', 'end:']);

    events.clear();
    await Speech.start();
    await Speech.cancel();
    expect(fake.cancelCount, 1);
    expect(Speech.listening, false);
    expect(events, ['end:']);
  });

  test('Speech: 模型加载失败时给出错误并结束本次收音', () async {
    final events = <String>[];
    Speech.onEvent = (type, text) => events.add('$type:$text');
    fake.failWith = '离线语音模型加载失败，请稍后重试';

    await Speech.start();
    expect(fake.startCount, 1);
    expect(Speech.listening, false);
    expect(events, ['error:离线语音模型加载失败，请稍后重试', 'end:']);

    // 重试成功后可正常识别
    events.clear();
    fake.failWith = null;
    await Speech.start();
    expect(Speech.listening, true);
    await Speech.stop();
    expect(events, ['result:最终结果', 'end:']);
  });

  testWidgets('AppState: 点麦克风弹遮罩 → 遮罩内按住说话、按落点选完成/取消、返回取消', (WidgetTester tester) async {
    final app = AppState();
    await tester.runAsync(() async {
      await app.init();
    });
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    app.switchTab('ask');
    await tester.pump(const Duration(milliseconds: 450));
    app.ask.input = '';

    const cancelRect = Rect.fromLTWH(40, 460, 300, 92);
    const doneRect = Rect.fromLTWH(460, 460, 300, 92);
    const cancelPoint = Offset(100, 500);
    const donePoint = Offset(600, 500);
    const centerPoint = Offset(380, 300);

    // 点击麦克风：只弹出遮罩（phase=ready），尚未开始收音
    app.openVoice('ask');
    await tester.pump(const Duration(milliseconds: 20));
    expect(app.voice.active, true);
    expect(app.voice.phase, 'ready');
    expect(app.voice.holding, false);
    expect(fake.startCount, 0);
    expect(find.text('按住说话'), findsOneWidget);

    // 遮罩中央按下录音区：开始收音，不在取消按钮上，默认「完成」
    app.beginVoice(centerPoint, cancelRect: cancelRect, doneRect: doneRect);
    await tester.pump(const Duration(milliseconds: 20));
    expect(app.voice.phase, 'recording');
    expect(app.voice.holding, true);
    expect(app.voice.choice, 'done');
    expect(fake.startCount, 1);
    expect(find.text('松手 完成'), findsOneWidget);

    // 手指移到「取消」按钮上切到取消，浮层文案同步变化
    app.moveVoice(cancelPoint);
    await tester.pump(const Duration(milliseconds: 250));
    expect(app.voice.choice, 'cancel');
    expect(app.voice.preview, '');
    expect(find.text('松手 取消'), findsOneWidget);

    // 移到「完成」按钮上切回完成
    app.moveVoice(donePoint);
    await tester.pump(const Duration(milliseconds: 20));
    expect(app.voice.choice, 'done');
    expect(find.text('松手 完成'), findsOneWidget);

    // 识别中间结果实时写入；松手落在「完成」上等待最终结果并保留
    fake.emit('partial', '求导');
    app.touch();
    await tester.pump(const Duration(milliseconds: 20));
    expect(app.ask.input, '求导');
    app.endVoice(donePoint);
    await tester.pump(const Duration(milliseconds: 20));
    expect(fake.stopCount, 1);
    expect(app.voice.active, false);
    expect(app.ask.input, '最终结果');

    // 识别结果为空：提示没有听清并复位状态
    fake.emptyResult = true;
    app.ask.input = '';
    app.openVoice('ask');
    app.beginVoice(centerPoint, cancelRect: cancelRect, doneRect: doneRect);
    await tester.pump(const Duration(milliseconds: 20));
    app.endVoice(donePoint);
    await tester.pump(const Duration(milliseconds: 20));
    expect(app.ask.input, '');
    expect(app.voice.active, false);
    expect(app.toast.text, '未能听清，请重试');
    fake.emptyResult = false;

    // 松手落在「取消」按钮上 = 取消，不产生文字
    app.ask.input = '';
    app.openVoice('ask');
    app.beginVoice(centerPoint, cancelRect: cancelRect, doneRect: doneRect);
    await tester.pump(const Duration(milliseconds: 20));
    app.moveVoice(cancelPoint);
    app.endVoice(cancelPoint);
    await tester.pump(const Duration(milliseconds: 20));
    expect(fake.cancelCount, 1);
    expect(app.voice.active, false);
    expect(app.ask.input, '');

    // 遮罩已打开时按返回键：取消识别并退出遮罩，不跳转页面
    app.openVoice('ask');
    await tester.pump(const Duration(milliseconds: 20));
    final before = app.navStack.length;
    final handled = app.handleBack();
    await tester.pump(const Duration(milliseconds: 20));
    expect(handled, true);
    expect(fake.cancelCount, 2);
    expect(app.voice.active, false);
    expect(app.tab, 'ask');
    expect(app.navStack.length, before);
    expect(tester.takeException(), isNull);

    // 排空 toast 计时器后销毁状态对象
    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });

  testWidgets('点麦克风打开遮罩，遮罩内移到完成/取消按钮松手：按落点执行；点关闭按钮取消', (WidgetTester tester) async {
    final app = AppState();
    await tester.runAsync(() async {
      await app.init();
    });
    await tester.pumpWidget(ShixueApp(app));
    await tester.pump(const Duration(milliseconds: 350));

    app.switchTab('ask');
    await tester.pump(const Duration(milliseconds: 450));
    app.ask.input = '';

    // 点击语音按钮 → 弹出遮罩，仍停留在 ready（未收音）
    final btn = find.byWidgetPredicate((w) => w is HoldToTalk && w.target == 'ask');
    expect(btn, findsOneWidget);
    await tester.tap(btn);
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.voice.active, true);
    expect(app.voice.phase, 'ready');
    expect(fake.startCount, 0);
    expect(find.text('按住说话'), findsOneWidget);

    // 在遮罩中央按住 → 开始收音（按按钮实际中心定位，兼容手机 / 宽屏布局）
    const start = Offset(195, 360);
    final cancelCenter = tester.getCenter(find.text('取消'));
    final doneCenter = tester.getCenter(find.text('完成'));
    final g = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.voice.holding, true);
    expect(app.voice.phase, 'recording');
    expect(find.text('松手 完成'), findsOneWidget);

    // 移到左下「取消」按钮上 → 文案变成「松手 取消」
    await g.moveBy(cancelCenter - start);
    await tester.pump(const Duration(milliseconds: 250));
    expect(app.voice.choice, 'cancel');
    expect(find.text('松手 取消'), findsOneWidget);

    // 移到右下「完成」按钮上 → 文案变成「松手 完成」
    await g.moveBy(doneCenter - cancelCenter);
    await tester.pump(const Duration(milliseconds: 250));
    expect(app.voice.choice, 'done');
    expect(find.text('松手 完成'), findsOneWidget);

    // 松手 → 识别结束，结果写进输入框
    await g.up();
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.voice.active, false);
    expect(app.ask.input, '最终结果');

    // 再点麦克风 → 遮罩出现；点顶部关闭按钮 → 直接取消，不产生文字
    fake.nextResult = '不该出现';
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(btn);
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.voice.active, true);
    final close = find.byKey(const ValueKey('voice-close'));
    expect(close, findsOneWidget);
    await tester.tap(close);
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.voice.active, false);
    expect(app.ask.input, '最终结果');

    await tester.pump(const Duration(seconds: 5));
    app.dispose();
  });
}
