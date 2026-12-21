import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:shixue_ai/ime/ime_engine.dart';
import 'package:shixue_ai/models.dart';

/// 按 blob v3 布局手工构建测试词库
Uint8List buildFullBlob(Map<String, List<List<Object>>> data) {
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

void main() {
  test('Settings 持久化内置输入法开关与布局', () {
    final s = Settings(imeEnabled: true, imeLayout: 't9');
    final parsed = Settings.fromJson(s.toJson());
    expect(parsed.imeEnabled, isTrue);
    expect(parsed.imeLayout, 't9');
    final bad = Settings.fromJson({'imeLayout': 'unknown'});
    expect(bad.imeLayout, 'qwerty');
    expect(bad.imeEnabled, isFalse);
  });

  test('生产引擎：从包资源加载完整词库（Isolate）并检索', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final engine = ImeEngine.production();
    await engine.ensureLoaded();
    final pinyin = await engine.query('nihao');
    expect(pinyin, isNotEmpty);
    expect(pinyin.first, '你好');
    expect(await engine.query('shuxue'), contains('数学'));
    final t9 = await engine.queryT9('64426');
    expect(t9, contains('你好'));
    final sentence = await engine.query('woaibeijing');
    expect(sentence, contains('我爱北京'));
  });

  group('完整词库 blob', () {
    final full = FullImeIndex.fromBytes(buildFullBlob({
      'ni': [
        ['你', 200],
        ['泥', 50],
      ],
      'hao': [
        ['好', 180],
        ['号', 60],
      ],
      'nihao': [
        ['你好', 150],
        ['拟好', 0],
      ],
      'shuxue': [
        ['数学', 120],
      ],
      'wo': [
        ['我', 200],
      ],
      'ai': [
        ['爱', 150],
      ],
      'beijing': [
        ['北京', 140],
      ],
      'ngng': [
        ['嗯嗯', 0],
      ],
    }));

    test('全拼精确命中且谷歌桶值决定排序', () {
      expect(full.queryPinyin('nihao').first, '你好');
      expect(full.queryPinyin('nihao'), contains('拟好'));
      expect(full.queryPinyin('shuxue').first, '数学');
    });

    test('全拼前缀检索', () {
      expect(full.queryPinyin('nih'), contains('你好'));
      expect(full.queryPinyin('shux'), contains('数学'));
    });

    test('整句组装', () {
      expect(full.queryPinyin('woaibeijing').first, '我爱北京');
    });

    test('九键数字前缀与音节回译', () {
      expect(full.queryT9('64426'), contains('你好'));
      expect(full.queryT9('64'), contains('你'));
      expect(full.queryT9('748'), contains('数学'));
    });

    test('生产引擎从包资源加载完整词库', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final engine = ImeEngine.production();
      await engine.ensureLoaded();
      final pinyin = await engine.query('nihao');
      expect(pinyin.first, '你好');
      expect(pinyin.length, greaterThan(4), reason: '应包含大词库补充词');
      expect(await engine.queryT9('64426'), contains('你好'));
    });
  });

}
