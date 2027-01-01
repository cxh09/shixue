import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/ime/ime_engine.dart';
import 'package:shixue_ai/ime/ime_keyboard.dart';
import 'package:shixue_ai/main.dart';
import 'package:shixue_ai/state.dart';
import 'package:shixue_ai/widgets.dart';

/// 用与生产一致的全词库 blob v3 布局构造内存测试词库
Uint8List _buildDict() {
  final data = <String, List<List<Object>>>{
    'ni': [
      ['你', 200],
    ],
    'hao': [
      ['好', 190],
    ],
    'nihao': [
      ['你好', 180],
    ],
    'shuxue': [
      ['数学', 170],
    ],
  };
  final keys = data.keys.toList()..sort();
  final keyLen = <int>[], keyBytes = <int>[];
  final perKey = <int>[], wordLen = <int>[], wordBytes = <int>[], freqs = <int>[];
  for (final k in keys) {
    final kb = utf8.encode(k);
    keyLen.add(kb.length);
    keyBytes.addAll(kb);
    final list = data[k]!;
    perKey.add(list.length);
    for (final e in list) {
      final wb = utf8.encode(e[0] as String);
      wordLen.add(wb.length);
      wordBytes.addAll(wb);
      freqs.add(e[1] as int);
    }
  }
  final total = 24 +
      keyLen.length +
      keyBytes.length +
      perKey.length +
      wordLen.length +
      wordBytes.length +
      freqs.length;
  final bin = Uint8List(total);
  final bd = ByteData.sublistView(bin);
  bd.setUint32(0, 0x5348494d, Endian.little);
  bd.setUint32(4, 3, Endian.little);
  bd.setUint32(8, keys.length, Endian.little);
  bd.setUint32(12, freqs.length, Endian.little);
  bd.setUint32(16, keyBytes.length, Endian.little);
  bd.setUint32(20, wordBytes.length, Endian.little);
  var off = 24;
  bin.setRange(off, off + keyLen.length, keyLen);
  off += keyLen.length;
  bin.setRange(off, off + keyBytes.length, keyBytes);
  off += keyBytes.length;
  bin.setRange(off, off + perKey.length, perKey);
  off += perKey.length;
  bin.setRange(off, off + wordLen.length, wordLen);
  off += wordLen.length;
  bin.setRange(off, off + wordBytes.length, wordBytes);
  off += wordBytes.length;
  bin.setRange(off, off + freqs.length, freqs);
  return bin;
}

Future<AppState> _boot(WidgetTester tester,
    {Size logical = const Size(390, 844)}) async {
  tester.view.physicalSize = logical * 2;
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final app = AppState();
  await tester.pumpWidget(ShixueApp(app));
  await tester.pump(const Duration(milliseconds: 350));
  return app;
}

/// 独立页面转场需要先 pump 一帧启动动画，再推进足够时长
Future<void> _pumpPage(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
}

Finder _chatField() => find.descendant(
    of: find.byType(PlainInput), matching: find.byType(TextField));

Future<void> _openAskWithIme(WidgetTester tester, AppState app) async {
  app.setImeEnabled(true);
  app.switchTab('ask');
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pump(const Duration(milliseconds: 450));
  await tester.tap(_chatField());
  // 先让动画 ticker 起步，再推进到动画结束
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  setUp(() {
    ImeEngine.instance = ImeEngine.fullMemory(_buildDict());
  });

  testWidgets('「我的」页输入法选项选内置后，输入框屏蔽系统输入法并弹出内置键盘',
      (WidgetTester tester) async {
    final app = await _boot(tester);
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('我的').last);
    await tester.pump(const Duration(milliseconds: 300));

    final row = find.byKey(const ValueKey('ime-source-row'));
    expect(row, findsOneWidget);
    expect(app.settings.imeEnabled, isFalse);
    // 我的页不再展示当前值文案，只保留入口
    expect(find.text('系统键盘'), findsNothing);

    await tester.tap(row);
    await _pumpPage(tester);
    expect(find.text('键盘来源'), findsOneWidget);
    expect(find.text('选择键盘来源'), findsNothing);
    expect(find.text('输入方式'), findsOneWidget);
    expect(find.text('内置输入法的键位布局'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ime-opt-builtin')));
    await tester.pump(const Duration(milliseconds: 60));
    app.goBack();
    await _pumpPage(tester);
    expect(app.settings.imeEnabled, isTrue);
    expect(app.ime.enabled, isTrue);

    app.switchTab('ask');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 450));

    final field = _chatField();
    expect(tester.widget<TextField>(field).readOnly, isTrue);
    expect(tester.widget<TextField>(field).keyboardType, TextInputType.none);
    // 只读接管模式下必须显式开启光标，否则用户看不到聚焦反馈
    expect(tester.widget<TextField>(field).showCursor, isTrue);

    await tester.tap(field);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(ImeKeyboard), findsOneWidget);

    app.dispose();
  });

  testWidgets('全键盘：拼音选词上屏、英文大小写、数字符号面板与收起',
      (WidgetTester tester) async {
    final app = await _boot(tester);
    await _openAskWithIme(tester, app);

    expect(tester.widget<TextField>(_chatField()).readOnly, isTrue);
    expect(find.byType(ImeKeyboard), findsOneWidget);

    // 输入 nihao → 首选候选「你好」
    for (final c in ['n', 'i', 'h', 'a', 'o']) {
      await tester.tap(find.byKey(ValueKey('ime-key-$c')));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byKey(const ValueKey('ime-cand-0')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ime-cand-0')));
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.ask.input, '你好');

    // 切英文：Shift 大写单次生效，随后小写
    await tester.tap(find.byKey(const ValueKey('ime-lang')));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(find.byKey(const ValueKey('ime-shift')));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(find.byKey(const ValueKey('ime-key-a')));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(find.byKey(const ValueKey('ime-key-b')));
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.ask.input, '你好Ab');

    // 数字面板 → 符号面板 → 返回原模式
    await tester.tap(find.byKey(const ValueKey('ime-123')));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(find.descendant(
        of: find.byType(ImeKeyboard), matching: find.text('1')));
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.ask.input, '你好Ab1');

    await tester.tap(find.byKey(const ValueKey('ime-sym-toggle')));
    await tester.pump(const Duration(milliseconds: 30));
    expect(find.byKey(const ValueKey('ime-sym-toggle')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ime-sym-back')));
    await tester.pump(const Duration(milliseconds: 30));
    expect(find.byKey(const ValueKey('ime-key-q')), findsOneWidget);

    // 收起键盘后焦点释放
    await tester.tap(find.byKey(const ValueKey('ime-hide-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ImeKeyboard), findsNothing);

    // 关闭内置输入法后输入框恢复系统输入法可编辑状态
    app.setImeEnabled(false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.settings.imeEnabled, isFalse);
    expect(tester.widget<TextField>(_chatField()).readOnly, isFalse);

    app.dispose();
  });

  testWidgets('全键盘与九键可随时切换，九键数字命中词组', (WidgetTester tester) async {
    final app = await _boot(tester);
    await _openAskWithIme(tester, app);

    // 键盘上不再有布局切换按钮（改在设置页）
    expect(find.byKey(const ValueKey('ime-layout-btn')), findsNothing);
    // 切到九键（通过状态层，设置页入口另测）
    app.setImeLayout('t9');
    await tester.pump(const Duration(milliseconds: 40));
    expect(app.settings.imeLayout, 't9');
    expect(find.byKey(const ValueKey('ime-t9-sym')), findsOneWidget);

    // 64426 → nihao → 你好
    for (final d in ['6', '4', '4', '2', '6']) {
      await tester.tap(find.byKey(ValueKey('ime-key-$d')));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byKey(const ValueKey('ime-cand-0')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ime-cand-0')));
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.ask.input, '你好');

    // 切回全键盘
    app.setImeLayout('qwerty');
    await tester.pump(const Duration(milliseconds: 40));
    expect(app.settings.imeLayout, 'qwerty');
    expect(find.byKey(const ValueKey('ime-key-q')), findsOneWidget);

    app.dispose();
  });

  testWidgets('输入法独立页：第一段「键盘来源」，第二段「输入方式」，切换即时生效',
      (WidgetTester tester) async {
    final app = await _boot(tester);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('我的').last);
    await tester.pump(const Duration(milliseconds: 300));

    final row = find.byKey(const ValueKey('ime-source-row'));
    expect(row, findsOneWidget);
    expect(find.text('外观选项'), findsOneWidget);
    expect(find.text('输入模式'), findsNothing);

    await tester.tap(row);
    await _pumpPage(tester);
    expect(find.text('输入法').last, findsOneWidget);
    expect(find.text('键盘来源'), findsOneWidget);
    expect(find.text('选择键盘来源'), findsNothing);
    expect(find.text('输入方式'), findsOneWidget);
    expect(find.text('内置输入法的键位布局'), findsNothing);
    expect(find.text('全拼'), findsOneWidget);
    expect(find.text('九键'), findsOneWidget);
    expect(find.text('切换到「内置输入法」后可选择输入方式'), findsOneWidget);

    // 系统键盘下不可选输入方式
    await tester.tap(find.byKey(const ValueKey('ime-mode-t9')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(app.settings.imeLayout, 'qwerty');

    // 切到内置输入法后两段均可选
    await tester.tap(find.byKey(const ValueKey('ime-opt-builtin')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(app.settings.imeEnabled, isTrue);
    expect(find.text('切换到「内置输入法」后可选择输入方式'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ime-mode-t9')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(app.settings.imeLayout, 't9');
    await tester.tap(find.byKey(const ValueKey('ime-mode-qwerty')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(app.settings.imeLayout, 'qwerty');

    // 切回系统键盘
    await tester.tap(find.byKey(const ValueKey('ime-opt-system')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(app.settings.imeEnabled, isFalse);
    app.goBack();
    await _pumpPage(tester);
    expect(app.sheet, '');

    app.dispose();
  });

  testWidgets('我的页输入法行展示当前来源，进入独立页可直接切换系统键盘',
      (WidgetTester tester) async {
    final app = await _boot(tester);
    app.setImeEnabled(true);
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('我的').last);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('ime-source-row')), findsOneWidget);
    // 我的页行内不再显示「内置输入法 / 系统键盘」等当前值文案
    expect(find.text('内置输入法'), findsNothing);
    expect(app.settings.imeEnabled, isTrue);

    await tester.tap(find.byKey(const ValueKey('ime-source-row')));
    await _pumpPage(tester);
    expect(find.text('内置 · 轻量词库'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ime-opt-system')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(app.settings.imeEnabled, isFalse);
    app.goBack();
    await _pumpPage(tester);
    expect(find.byKey(const ValueKey('ime-source-row')), findsOneWidget);
    expect(find.text('系统键盘'), findsNothing);

    app.dispose();
  });

  testWidgets('平板：内置键盘为可拖动浮窗', (WidgetTester tester) async {
    final app = await _boot(tester, logical: const Size(1280, 800));
    await _openAskWithIme(tester, app);

    expect(find.byType(ImeKeyboard), findsOneWidget);
    final handle = find.byKey(const ValueKey('ime-drag-handle'));
    expect(handle, findsOneWidget);

    final before = tester.getTopLeft(find.byType(ImeKeyboard));
    await tester.drag(handle, const Offset(-180, -140));
    await tester.pump(const Duration(milliseconds: 60));
    final after = tester.getTopLeft(find.byType(ImeKeyboard));
    expect(after.dx, lessThan(before.dx));
    expect(after.dy, lessThan(before.dy));

    app.dispose();
  });

  testWidgets('物理键盘：拼音字母进候选、数字选词、空格上屏、退格删拼音',
      (WidgetTester tester) async {
    final app = await _boot(tester);
    await _openAskWithIme(tester, app);

    // 物理键盘敲 nihao → 拼音串进入 composing，候选出现
    for (final k in [
      LogicalKeyboardKey.keyN,
      LogicalKeyboardKey.keyI,
      LogicalKeyboardKey.keyH,
      LogicalKeyboardKey.keyA,
      LogicalKeyboardKey.keyO,
    ]) {
      await tester.sendKeyEvent(k);
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(app.ime.composing, 'nihao');
    expect(app.ime.candidates, isNotEmpty);
    expect(find.byKey(const ValueKey('ime-cand-0')), findsOneWidget);

    // 退格删掉一个拼音字母
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.ime.composing, 'niha');

    // 重新补 o，用数字键 1 选首个候选上屏
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.ime.composing, 'nihao');
    final first = app.ime.candidates.first;
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.ime.composing, isEmpty);
    expect(app.ask.input, first);

    // 空格键：无 composing 时上屏空格
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.ask.input, '$first ');

    app.dispose();
  });

  testWidgets('未聚焦输入框时物理键盘不拦截（字母不进 composing）',
      (WidgetTester tester) async {
    final app = await _boot(tester);
    app.setImeEnabled(true);
    app.switchTab('ask');
    await tester.pump(const Duration(milliseconds: 450));
    // 不 tap 输入框，IME 未接管
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pump(const Duration(milliseconds: 30));
    expect(app.ime.composing, isEmpty);

    app.dispose();
  });

  testWidgets('拼音输入到输入框内并带下划线，选词后替换为候选词；候选间距加大',
      (WidgetTester tester) async {
    final app = await _boot(tester);
    await _openAskWithIme(tester, app);
    final field = _chatField();
    final ctrl = tester.widget<TextField>(field).controller!;

    // 逐字输入 nihao：拼音进入输入框并标记 composing 区间
    for (final c in ['n', 'i', 'h', 'a', 'o']) {
      await tester.tap(find.byKey(ValueKey('ime-key-$c')));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ctrl.text, 'nihao');
    expect(ctrl.value.composing, const TextRange(start: 0, end: 5));
    // 候选栏不再重复显示拼音，只保留输入模式名
    expect(find.text('全键盘拼音'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(ImeKeyboard), matching: find.text('nihao')),
        findsNothing);

    // 退格只删输入框中的拼音
    await tester.tap(find.byKey(const ValueKey('ime-backspace')));
    await tester.pump(const Duration(milliseconds: 20));
    expect(ctrl.text, 'niha');
    expect(ctrl.value.composing, const TextRange(start: 0, end: 4));

    await tester.tap(find.byKey(const ValueKey('ime-key-o')));
    await tester.pump(const Duration(milliseconds: 20));

    // 候选词之间间距加大
    final item =
        tester.widget<GestureDetector>(find.byKey(const ValueKey('ime-cand-0')));
    expect((item.child as Container).padding,
        const EdgeInsets.symmetric(horizontal: 16));

    // 选词后输入框中拼音替换为候选词
    await tester.tap(find.byKey(const ValueKey('ime-cand-0')));
    await tester.pump(const Duration(milliseconds: 30));
    expect(ctrl.text, '你好');
    expect(ctrl.value.composing, TextRange.empty);
    expect(app.ask.input, '你好');

    // 发送/提交前自动上屏未选词拼音
    for (final c in ['n', 'i']) {
      await tester.tap(find.byKey(ValueKey('ime-key-$c')));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ctrl.text, '你好ni');
    app.ime.commitPending();
    await tester.pump(const Duration(milliseconds: 30));
    expect(ctrl.text, '你好你');
    expect(ctrl.value.composing, TextRange.empty);
    app.dispose();
  });

  testWidgets('只读输入框也能渲染正在拼写的下划线样式', (WidgetTester tester) async {
    await _boot(tester);
    final ctx = tester.element(find.byType(Scaffold).first);
    final ctrl = ImeTextController()
      ..value = const TextEditingValue(
        text: 'ab',
        composing: TextRange(start: 0, end: 1),
      );
    final span = ctrl.buildTextSpan(
      context: ctx,
      style: const TextStyle(fontSize: 14),
      withComposing: false,
    );
    final children = span.children!.whereType<TextSpan>().toList();
    expect(children.length, 3);
    expect(children[1].text, 'a');
    expect(children[1].style?.decoration, TextDecoration.underline);
    expect(children[2].text, 'b');
  });
}
