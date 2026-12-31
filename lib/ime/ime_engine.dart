import 'dart:async';
import '../safe_log.dart';
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;

/// 完整词库：由 tool/ime/convert_fcitx_dict.js 将 CustomPinyinDictionary
/// （fcitx5/libime 二进制词库）与谷歌词库合并转换而成的紧凑二进制 blob（gzip）。
const String _kFullDictAsset = 'assets/ime/full_dict.bin.gz';

/// 标准拼音音节表（无声调），用于整句切分、九键回拼音与词库键校验。
const Set<String> _kSyllables = {
  'a',
  'ai',
  'an',
  'ang',
  'ao',
  'ba',
  'bai',
  'ban',
  'bang',
  'bao',
  'bei',
  'ben',
  'beng',
  'bi',
  'bian',
  'biao',
  'bie',
  'bin',
  'bing',
  'bo',
  'bu',
  'ca',
  'cai',
  'can',
  'cang',
  'cao',
  'ce',
  'cen',
  'ceng',
  'cha',
  'chai',
  'chan',
  'chang',
  'chao',
  'che',
  'chen',
  'cheng',
  'chi',
  'chong',
  'chou',
  'chu',
  'chua',
  'chuai',
  'chuan',
  'chuang',
  'chui',
  'chun',
  'chuo',
  'ci',
  'cong',
  'cou',
  'cu',
  'cuan',
  'cui',
  'cun',
  'cuo',
  'da',
  'dai',
  'dan',
  'dang',
  'dao',
  'de',
  'dei',
  'den',
  'deng',
  'di',
  'dia',
  'dian',
  'diao',
  'die',
  'ding',
  'diu',
  'dong',
  'dou',
  'du',
  'duan',
  'dui',
  'dun',
  'duo',
  'e',
  'ei',
  'en',
  'eng',
  'er',
  'fa',
  'fan',
  'fang',
  'fei',
  'fen',
  'feng',
  'fo',
  'fou',
  'fu',
  'ga',
  'gai',
  'gan',
  'gang',
  'gao',
  'ge',
  'gei',
  'gen',
  'geng',
  'gong',
  'gou',
  'gu',
  'gua',
  'guai',
  'guan',
  'guang',
  'gui',
  'gun',
  'guo',
  'ha',
  'hai',
  'han',
  'hang',
  'hao',
  'he',
  'hei',
  'hen',
  'heng',
  'hong',
  'hou',
  'hu',
  'hua',
  'huai',
  'huan',
  'huang',
  'hui',
  'hun',
  'huo',
  'ji',
  'jia',
  'jian',
  'jiang',
  'jiao',
  'jie',
  'jin',
  'jing',
  'jiong',
  'jiu',
  'ju',
  'juan',
  'jue',
  'jun',
  'ka',
  'kai',
  'kan',
  'kang',
  'kao',
  'ke',
  'ken',
  'keng',
  'kong',
  'kou',
  'ku',
  'kua',
  'kuai',
  'kuan',
  'kuang',
  'kui',
  'kun',
  'kuo',
  'la',
  'lai',
  'lan',
  'lang',
  'lao',
  'le',
  'lei',
  'leng',
  'li',
  'lia',
  'lian',
  'liang',
  'liao',
  'lie',
  'lin',
  'ling',
  'liu',
  'lo',
  'long',
  'lou',
  'lu',
  'luan',
  'lue',
  'lun',
  'luo',
  'lv',
  'ma',
  'mai',
  'man',
  'mang',
  'mao',
  'me',
  'mei',
  'men',
  'meng',
  'mi',
  'mian',
  'miao',
  'mie',
  'min',
  'ming',
  'miu',
  'mo',
  'mou',
  'mu',
  'na',
  'nai',
  'nan',
  'nang',
  'nao',
  'ne',
  'nei',
  'nen',
  'neng',
  'ni',
  'nian',
  'niang',
  'niao',
  'nie',
  'nin',
  'ning',
  'niu',
  'nong',
  'nou',
  'nu',
  'nuan',
  'nue',
  'nun',
  'nuo',
  'nv',
  'o',
  'ou',
  'pa',
  'pai',
  'pan',
  'pang',
  'pao',
  'pei',
  'pen',
  'peng',
  'pi',
  'pian',
  'piao',
  'pie',
  'pin',
  'ping',
  'po',
  'pou',
  'pu',
  'qi',
  'qia',
  'qian',
  'qiang',
  'qiao',
  'qie',
  'qin',
  'qing',
  'qiong',
  'qiu',
  'qu',
  'quan',
  'que',
  'qun',
  'ran',
  'rang',
  'rao',
  're',
  'ren',
  'reng',
  'ri',
  'rong',
  'rou',
  'ru',
  'rua',
  'ruan',
  'rui',
  'run',
  'ruo',
  'sa',
  'sai',
  'san',
  'sang',
  'sao',
  'se',
  'sen',
  'seng',
  'sha',
  'shai',
  'shan',
  'shang',
  'shao',
  'she',
  'shei',
  'shen',
  'sheng',
  'shi',
  'shou',
  'shu',
  'shua',
  'shuai',
  'shuan',
  'shuang',
  'shui',
  'shun',
  'shuo',
  'si',
  'song',
  'sou',
  'su',
  'suan',
  'sui',
  'sun',
  'suo',
  'ta',
  'tai',
  'tan',
  'tang',
  'tao',
  'te',
  'teng',
  'ti',
  'tian',
  'tiao',
  'tie',
  'ting',
  'tong',
  'tou',
  'tu',
  'tuan',
  'tui',
  'tun',
  'tuo',
  'wa',
  'wai',
  'wan',
  'wang',
  'wei',
  'wen',
  'weng',
  'wo',
  'wu',
  'xi',
  'xia',
  'xian',
  'xiang',
  'xiao',
  'xie',
  'xin',
  'xing',
  'xiong',
  'xiu',
  'xu',
  'xuan',
  'xue',
  'xun',
  'ya',
  'yan',
  'yang',
  'yao',
  'ye',
  'yi',
  'yin',
  'ying',
  'yo',
  'yong',
  'you',
  'yu',
  'yuan',
  'yue',
  'yun',
  'za',
  'zai',
  'zan',
  'zang',
  'zao',
  'ze',
  'zei',
  'zen',
  'zeng',
  'zha',
  'zhai',
  'zhan',
  'zhang',
  'zhao',
  'zhe',
  'zhei',
  'zhen',
  'zheng',
  'zhi',
  'zhong',
  'zhou',
  'zhu',
  'zhua',
  'zhuai',
  'zhuan',
  'zhuang',
  'zhui',
  'zhun',
  'zhuo',
  'zi',
  'zong',
  'zou',
  'zu',
  'zuan',
  'zui',
  'zun',
  'zuo',
};

const Map<String, String> _kDigitMap = {
  'a': '2',
  'b': '2',
  'c': '2',
  'd': '3',
  'e': '3',
  'f': '3',
  'g': '4',
  'h': '4',
  'i': '4',
  'j': '5',
  'k': '5',
  'l': '5',
  'm': '6',
  'n': '6',
  'o': '6',
  'p': '7',
  'q': '7',
  'r': '7',
  's': '7',
  't': '8',
  'u': '8',
  'v': '8',
  'w': '9',
  'x': '9',
  'y': '9',
  'z': '9',
};

class _Word {
  final String text;
  final double freq;
  const _Word(this.text, this.freq);
}

class _Assembled {
  final String word;
  final double score;
  const _Assembled(this.word, this.score);
}

/* ---------------- 共享工具 ---------------- */

final Map<String, List<String>> _syllablesByDigits = () {
  final m = <String, List<String>>{};
  for (final s in _kSyllables) {
    final d = digitsOf(s);
    if (d.isEmpty) continue;
    m.putIfAbsent(d, () => []).add(s);
  }
  return m;
}();

final Map<String, bool> _segmentableCache = {};

String digitsOf(String s) {
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final d = _kDigitMap[s[i]];
    if (d == null) return '';
    buf.write(d);
  }
  return buf.toString();
}

bool segmentable(String s) {
  final cached = _segmentableCache[s];
  if (cached != null) return cached;
  final n = s.length;
  final ok = List<bool>.filled(n + 1, false);
  ok[0] = true;
  for (var i = 0; i < n; i++) {
    if (!ok[i]) continue;
    for (var len = 1; len <= 6 && i + len <= n; len++) {
      if (_kSyllables.contains(s.substring(i, i + len))) ok[i + len] = true;
    }
  }
  final res = ok[n];
  if (_segmentableCache.length > 2000) _segmentableCache.clear();
  _segmentableCache[s] = res;
  return res;
}

List<List<String>> segmentations(String q, int max) {
  final out = <List<String>>[];
  final cur = <String>[];
  void dfs(int pos) {
    if (out.length >= max) return;
    if (pos == q.length) {
      out.add(List.of(cur));
      return;
    }
    for (var len = 6; len >= 1; len--) {
      final end = pos + len;
      if (end > q.length) continue;
      final s = q.substring(pos, end);
      if (_kSyllables.contains(s)) {
        cur.add(s);
        dfs(end);
        cur.removeLast();
        if (out.length >= max) return;
      }
    }
  }

  dfs(0);
  return out;
}

List<List<String>> t9Segmentations(String digits, int max) {
  final out = <List<String>>[];
  final cur = <String>[];
  void dfs(int pos) {
    if (out.length >= max) return;
    if (pos == digits.length) {
      out.add(List.of(cur));
      return;
    }
    for (var len = 6; len >= 1; len--) {
      final end = pos + len;
      if (end > digits.length) continue;
      final sylls = _syllablesByDigits[digits.substring(pos, end)];
      if (sylls == null) continue;
      for (final s in sylls) {
        cur.add(s);
        dfs(end);
        cur.removeLast();
        if (out.length >= max) return;
      }
    }
  }

  dfs(0);
  return out;
}

/// 将音节序列贪心拼装为整句候选；lookup 返回某连写拼音下的词表（按词频降序）。
_Assembled? _assembleSyls(
  List<String> syls,
  List<_Word>? Function(String key) lookup,
) {
  final buf = StringBuffer();
  var minFreq = double.infinity;
  var i = 0;
  while (i < syls.length) {
    var matched = false;
    for (var j = syls.length; j > i; j--) {
      final joined = syls.sublist(i, j).join();
      final list = lookup(joined);
      if (list != null && list.isNotEmpty) {
        final top = list.first;
        buf.write(top.text);
        if (top.freq < minFreq) minFreq = top.freq;
        i = j;
        matched = true;
        break;
      }
    }
    if (!matched) return null;
  }
  if (buf.isEmpty) return null;
  return _Assembled(buf.toString(), minFreq.isFinite ? minFreq * 0.8 : 100.0);
}

/// 词库索引统一查询接口。
abstract class ImeLookup {
  List<String> queryPinyin(String input);
  List<String> queryT9(String input);
}

/* ---------------- 完整词库（紧凑二进制 blob） ---------------- */

/// blob 布局 v3（小端）：
///   header 24B: magic u32 | version u32 | keyCount u32 | wordCount u32 | kbTotal u32 | wbTotal u32
///   keyLen u8[keyCount] | keyBytes（连写拼音，按字典序）
///   perKey u8[keyCount] | wordLen u8[wordCount] | wordBytes | wordFreq u8[wordCount]
/// wordFreq 为词频 log10 分桶（0=大词库补充词，1..255 越大越常用）。
class FullImeIndex implements ImeLookup {
  static const int _magic = 0x5348494d; // SHIM
  static const int _version = 3;

  final Uint8List _keyBytes;
  final Uint8List _perKey;
  final Uint8List _wordBytes;
  final Uint8List _wordFreq;
  final Int32List _keyStart; // [keyCount+1]
  final Int32List _wordBase; // [keyCount+1] 每键首词序号
  final Int32List _wordOff; // [wordCount+1] 词字节偏移
  final int keyCount;
  final int wordCount;

  // 九键顺序（首次九键查询时惰性构建）
  Int32List? _t9Order;
  Uint8List? _digitBytes;
  Int32List? _digitStart;

  final Map<String, List<String>> _cache = {};

  FullImeIndex._(
    this._keyBytes,
    this._perKey,
    this._wordBytes,
    this._wordFreq,
    this._keyStart,
    this._wordBase,
    this._wordOff,
    this.keyCount,
    this.wordCount,
  );

  factory FullImeIndex.fromBytes(Uint8List bin) {
    final bd = ByteData.sublistView(bin);
    if (bin.length < 24 ||
        bd.getUint32(0, Endian.little) != _magic ||
        bd.getUint32(4, Endian.little) != _version) {
      throw const FormatException('bad full dict blob');
    }
    final keyCount = bd.getUint32(8, Endian.little);
    final wordCount = bd.getUint32(12, Endian.little);
    final kbTotal = bd.getUint32(16, Endian.little);
    final wbTotal = bd.getUint32(20, Endian.little);
    var off = 24;
    final keyLen = Uint8List.sublistView(bin, off, off + keyCount);
    off += keyCount;
    final keyBytes = Uint8List.sublistView(bin, off, off + kbTotal);
    off += kbTotal;
    final perKey = Uint8List.sublistView(bin, off, off + keyCount);
    off += keyCount;
    final wordLen = Uint8List.sublistView(bin, off, off + wordCount);
    off += wordCount;
    final wordBytes = Uint8List.sublistView(bin, off, off + wbTotal);
    off += wbTotal;
    final wordFreq = Uint8List.sublistView(bin, off, off + wordCount);
    if (off + wordCount > bin.length) throw const FormatException('truncated');

    final keyStart = Int32List(keyCount + 1);
    for (var i = 0; i < keyCount; i++) {
      keyStart[i + 1] = keyStart[i] + keyLen[i];
    }
    final wordBase = Int32List(keyCount + 1);
    for (var i = 0; i < keyCount; i++) {
      wordBase[i + 1] = wordBase[i] + perKey[i];
    }
    final wordOff = Int32List(wordCount + 1);
    for (var i = 0; i < wordCount; i++) {
      wordOff[i + 1] = wordOff[i] + wordLen[i];
    }
    return FullImeIndex._(
      keyBytes,
      perKey,
      wordBytes,
      wordFreq,
      keyStart,
      wordBase,
      wordOff,
      keyCount,
      wordCount,
    );
  }

  /* ---- 基础访问 ---- */

  /// 键 i 与连写拼音 q 的字典序比较（q 为小写 a-z）。
  int _keyCompare(int i, String q) {
    final s = _keyStart[i], e = _keyStart[i + 1];
    final n = e - s;
    final m = math.min(n, q.length);
    for (var k = 0; k < m; k++) {
      final a = _keyBytes[s + k];
      final b = q.codeUnitAt(k);
      if (a != b) return a - b;
    }
    return n - q.length;
  }

  bool _keyStartsWith(int i, String q) {
    final s = _keyStart[i], e = _keyStart[i + 1];
    if (e - s < q.length) return false;
    for (var k = 0; k < q.length; k++) {
      if (_keyBytes[s + k] != q.codeUnitAt(k)) return false;
    }
    return true;
  }

  int _lowerBoundKey(String q) {
    var lo = 0, hi = keyCount;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_keyCompare(mid, q) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  double _freqOf(int w) {
    final b = _wordFreq[w];
    if (b == 0) return 1.0;
    return math.pow(10, b / 51.0).toDouble();
  }

  List<_Word>? _exactWords(String key) {
    final i = _lowerBoundKey(key);
    if (i >= keyCount || _keyCompare(i, key) != 0) return null;
    return _wordsAt(i);
  }

  List<_Word> _wordsAt(int keyIdx, {int cap = 80}) {
    final n = _perKey[keyIdx];
    final limit = n > cap ? cap : n;
    final base = _wordBase[keyIdx];
    final out = <_Word>[];
    for (var k = 0; k < limit; k++) {
      final w = base + k;
      out.add(
        _Word(
          utf8.decode(
            Uint8List.sublistView(_wordBytes, _wordOff[w], _wordOff[w + 1]),
          ),
          _freqOf(w),
        ),
      );
    }
    return out;
  }

  void _remember(String key, List<String> value) {
    if (_cache.length > 160) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = value;
  }

  static List<String> _rank(Map<String, double> scores) {
    final entries = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final out = <String>[];
    for (final e in entries) {
      if (out.length >= 60) break;
      out.add(e.key);
    }
    return out;
  }

  /* ---- 全拼 ---- */

  @override
  List<String> queryPinyin(String input) {
    final q = input.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (q.isEmpty) return const [];
    final cacheKey = 'p:$q';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    final scores = <String, double>{};
    void add(String w, double score) {
      if (w.isEmpty) return;
      final cur = scores[w];
      if (cur == null || score > cur) scores[w] = score;
    }

    final complete = _kSyllables.contains(q);
    final valid = complete || segmentable(q);
    final exact = _exactWords(q);
    if (exact != null) {
      final boost = complete ? 6.0 : (valid ? 2.0 : 0.5);
      for (final e in exact) {
        add(e.text, e.freq * boost);
      }
    }

    final lo = _lowerBoundKey(q);
    var scanned = 0;
    for (var i = lo; i < keyCount; i++) {
      if (!_keyStartsWith(i, q)) break;
      if (_keyCompare(i, q) == 0) continue;
      final extra = (_keyStart[i + 1] - _keyStart[i]) - q.length;
      final factor = 1.0 / (1.0 + 1.5 * extra);
      for (final e in _wordsAt(i, cap: 8)) {
        add(e.text, e.freq * factor);
      }
      if (++scanned > 6000) break;
    }

    if (q.length >= 2) {
      for (final syls in segmentations(q, 6)) {
        if (syls.length < 2) continue;
        final a = _assembleSyls(syls, _exactWords);
        if (a != null) add(a.word, a.score);
      }
    }

    final out = _rank(scores);
    _remember(cacheKey, out);
    return out;
  }

  /* ---- 九键 ---- */

  void _buildT9() {
    if (_t9Order != null) return;
    final dStart = Int32List(keyCount + 1);
    for (var i = 0; i < keyCount; i++) {
      dStart[i + 1] = dStart[i] + (_keyStart[i + 1] - _keyStart[i]);
    }
    final db = Uint8List(dStart[keyCount]);
    for (var i = 0; i < keyCount; i++) {
      final s = _keyStart[i], e = _keyStart[i + 1];
      final o = dStart[i];
      for (var k = s; k < e; k++) {
        final d = _kDigitMap[String.fromCharCode(_keyBytes[k])];
        db[o + (k - s)] = (d ?? '0').codeUnitAt(0);
      }
    }
    final order = List<int>.generate(keyCount, (i) => i);
    order.sort((a, b) {
      final as = dStart[a], ae = dStart[a + 1];
      final bs = dStart[b], be = dStart[b + 1];
      final n = math.min(ae - as, be - bs);
      for (var k = 0; k < n; k++) {
        final x = db[as + k] - db[bs + k];
        if (x != 0) return x;
      }
      final l = (ae - as) - (be - bs);
      if (l != 0) return l;
      // 数字串相同则按拼音串排序，保证稳定
      final as2 = _keyStart[a], ae2 = _keyStart[a + 1];
      final bs2 = _keyStart[b], be2 = _keyStart[b + 1];
      final kn = math.min(ae2 - as2, be2 - bs2);
      for (var k = 0; k < kn; k++) {
        final x = _keyBytes[as2 + k] - _keyBytes[bs2 + k];
        if (x != 0) return x;
      }
      return (ae2 - as2) - (be2 - bs2);
    });
    _digitBytes = db;
    _digitStart = dStart;
    _t9Order = Int32List.fromList(order);
  }

  int _digitCompare(int orderIdx, String q) {
    final db = _digitBytes!, ds = _digitStart!, ord = _t9Order!;
    final i = ord[orderIdx];
    final s = ds[i], e = ds[i + 1];
    final n = e - s;
    final m = math.min(n, q.length);
    for (var k = 0; k < m; k++) {
      final x = db[s + k] - q.codeUnitAt(k);
      if (x != 0) return x;
    }
    return n - q.length;
  }

  bool _digitStartsWith(int orderIdx, String q) {
    final db = _digitBytes!, ds = _digitStart!, ord = _t9Order!;
    final i = ord[orderIdx];
    final s = ds[i], e = ds[i + 1];
    if (e - s < q.length) return false;
    for (var k = 0; k < q.length; k++) {
      if (db[s + k] != q.codeUnitAt(k)) return false;
    }
    return true;
  }

  int _lowerBoundDigits(String q) {
    var lo = 0, hi = keyCount;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_digitCompare(mid, q) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  @override
  List<String> queryT9(String input) {
    final q = input.replaceAll(RegExp(r'[^2-9]'), '');
    if (q.isEmpty) return const [];
    final cacheKey = 't:$q';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    _buildT9();
    final ord = _t9Order!;
    final ds = _digitStart!;

    final scores = <String, double>{};
    void add(String w, double score) {
      if (w.isEmpty) return;
      final cur = scores[w];
      if (cur == null || score > cur) scores[w] = score;
    }

    final lo = _lowerBoundDigits(q);
    var scanned = 0;
    for (var oi = lo; oi < keyCount; oi++) {
      if (!_digitStartsWith(oi, q)) break;
      final ki = ord[oi];
      final extra = (ds[ki + 1] - ds[ki]) - q.length;
      final factor = extra == 0 ? 2.5 : 1.0 / (1.0 + 1.2 * extra);
      for (final e in _wordsAt(ki, cap: 8)) {
        add(e.text, e.freq * factor);
      }
      if (++scanned > 12000) break;
    }

    for (final syls in t9Segmentations(q, 6)) {
      if (syls.length < 2) continue;
      final a = _assembleSyls(syls, _exactWords);
      if (a != null) add(a.word, a.score);
    }

    final out = _rank(scores);
    _remember(cacheKey, out);
    return out;
  }
}

/* ---------------- 引擎 ---------------- */

/// 词库引擎：仅使用完整词库（合并 blob）。生产环境在后台 Isolate 中解析，
/// 避免阻塞首帧；Web 或 Isolate 不可用时退化为当前 Isolate 解析。
class ImeEngine {
  static ImeEngine instance = ImeEngine.production();

  ImeEngine.production();

  /// 测试 / 预置词库场景：同步解析一段完整词库 blob。
  ImeEngine.fullMemory(Uint8List bin)
    : _memoryFull = FullImeIndex.fromBytes(bin),
      _loaded = true;

  FullImeIndex? _memoryFull;
  bool _loaded = false;
  bool _failed = false;
  bool _releaseWhenLoaded = false;
  Future<void>? _loading;
  SendPort? _requestPort;
  ReceivePort? _receivePort;
  Isolate? _isolate;
  final Map<int, Completer<List<String>>> _pending = {};
  int _nextId = 1;

  bool get _ready => _loaded && (_memoryFull != null || _requestPort != null);

  Future<void> ensureLoaded() {
    if (_failed) return Future.value();
    if (_ready) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    Object payload;
    try {
      final res = await rootBundle.load(_kFullDictAsset);
      final decoded = gzip.decode(res.buffer.asUint8List());
      payload = decoded is Uint8List ? decoded : Uint8List.fromList(decoded);
    } catch (_) {
      _failed = true;
      return;
    }
    if (kIsWeb) {
      try {
        _memoryFull = FullImeIndex.fromBytes(payload as Uint8List);
        _loaded = true;
      } catch (_) {
        _failed = true;
      }
      return;
    }
    try {
      final port = ReceivePort();
      _receivePort = port;
      final ready = Completer<void>();
      port.listen((message) {
        if (identical(message, 'error')) {
          if (!ready.isCompleted) ready.completeError(StateError('ime'));
          return;
        }
        if (message is SendPort) {
          _requestPort = message;
          if (!ready.isCompleted) ready.complete();
          return;
        }
        if (message is List && message.length == 2) {
          final id = message[0] as int;
          final result = (message[1] as List).cast<String>();
          _pending.remove(id)?.complete(result);
        }
      });
      final iso = await Isolate.spawn(_engineIsolateMain, <Object?>[
        port.sendPort,
        payload,
      ]);
      _isolate = iso;
      await ready.future;
      _loaded = true;
      if (_releaseWhenLoaded) {
        _releaseWhenLoaded = false;
        _releaseIsolate();
      }
    } catch (_) {
      // Isolate 不可用（例如受限环境）时退回当前 Isolate 解析
      try {
        _memoryFull = FullImeIndex.fromBytes(payload as Uint8List);
        _loaded = true;
      } catch (_) {
        _failed = true;
      }
    }
  }

  /// 释放后台词库 Isolate 占用的内存（关闭内置输入法时调用）。
  /// 内存解析模式（Web）或未加载时无操作；再次开启会按需重新加载。
  void release() {
    if (_loading != null && !_loaded) {
      _releaseWhenLoaded = true;
      return;
    }
    _releaseIsolate();
  }

  void _releaseIsolate() {
    final iso = _isolate;
    final rp = _receivePort;
    _isolate = null;
    _receivePort = null;
    _requestPort = null;
    _loaded = false;
    _loading = null;
    _failed = false;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(const <String>[]);
    }
    _pending.clear();
    try {
      rp?.close();
    } catch (e) { logIgnored(e); }
    try {
      iso?.kill(priority: Isolate.immediate);
    } catch (e) { logIgnored(e); }
  }

  Future<List<String>> query(String pinyin) async {
    final fm = _memoryFull;
    if (fm != null && _loaded) return fm.queryPinyin(pinyin);
    await ensureLoaded();
    return _send(0, pinyin);
  }

  Future<List<String>> queryT9(String digits) async {
    final fm = _memoryFull;
    if (fm != null && _loaded) return fm.queryT9(digits);
    await ensureLoaded();
    return _send(1, digits);
  }

  Future<List<String>> _send(int kind, String q) {
    final port = _requestPort;
    if (_failed || port == null || !_loaded) {
      return Future.value(const []);
    }
    final id = _nextId++;
    final completer = Completer<List<String>>();
    _pending[id] = completer;
    port.send(<Object?>[id, kind, q]);
    return completer.future;
  }
}

void _engineIsolateMain(List<Object?> args) {
  final SendPort replyPort = args[0] as SendPort;
  final payload = args[1];
  try {
    final index = FullImeIndex.fromBytes(payload as Uint8List);
    final port = ReceivePort();
    replyPort.send(port.sendPort);
    port.listen((message) {
      final list = message as List;
      final id = list[0] as int;
      final qkind = list[1] as int;
      final q = list[2] as String;
      final result = qkind == 0 ? index.queryPinyin(q) : index.queryT9(q);
      replyPort.send(<Object?>[id, result]);
    });
  } catch (_) {
    replyPort.send('error');
  }
}
