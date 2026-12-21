// 将 fcitx5 二进制词库（libime PinyinDictionary v2）+ 谷歌轻量词库
// 合并转换为拾学内置输入法的紧凑二进制 blob（gzip）。
//
// blob 布局 v3（小端）:
//   header: magic u32 | version u32=3 | keyCount u32 | wordCount u32 | kbTotal u32 | wbTotal u32
//   keyLen u8[keyCount] | keyBytes(连写拼音,无隔音符,按字典序)
//   perKey u8[keyCount] | wordLen u8[wordCount] | wordBytes | wordFreq u8[wordCount]
// wordFreq: 0=大词库补充词；谷歌词按 log10 分桶 1..255（已按键内词频降序排列）
// 九键顺序由 App 加载时构建，不再入库
//
// 用法: node tool/ime/convert_fcitx_dict.js <CustomPinyinDictionary_Fcitx.dict> <google_dict.json> <out.bin.gz>
const fs = require('fs');
const zlib = require('zlib');

const [,, inFile, googleFile, outFile] = process.argv;
if (!inFile || !googleFile || !outFile) {
  console.error('usage: node convert_fcitx_dict.js <fcitx.dict> <google.json> <out.bin.gz>');
  process.exit(1);
}

const raw = fs.readFileSync(inFile);
if (raw.readUInt32BE(0) !== 0x000fc613 || raw.readUInt32BE(4) !== 2) {
  throw new Error('not a libime pinyin binary dict (magic/version)');
}
const dec = zlib.zstdDecompressSync(raw.subarray(8));
const tailLen = dec.readUInt32BE(0);
const size = dec.readUInt32BE(4);
const tail = dec.subarray(8, 8 + tailLen);
const arrOff = 8 + tailLen;
const base = new Int32Array(size);
const check = new Int32Array(size);
for (let i = 0; i < size; i++) {
  base[i] = dec.readInt32BE(arrOff + i * 8);
  check[i] = dec.readInt32BE(arrOff + i * 8 + 4);
}

const INITIALS = ['b','p','m','f','d','t','n','l','g','k','h','j','q','x','zh','ch','sh','r','z','c','s','y','w',''];
const FINALS = ['a','ai','an','ang','ao','e','ei','en','eng','er','o','ong','ou','i','ia','ie','iao','iu','ian','in','iang','ing','iong','u','ua','uo','uai','ui','uan','un','uang','v','ve','ue','ng',''];

// 1) 遍历 DATrie，收集 (连写拼音 -> Set(hanzi))
const big = new Map();
let entries = 0, bad = 0;
const stack = [[0, []]];
while (stack.length) {
  const [from, prefix] = stack.pop();
  const b = base[from];
  if (b < 0) {
    let off = -b, end = off;
    while (end < tail.length && tail[end] !== 0) end++;
    const key = Buffer.concat([Buffer.from(prefix), tail.subarray(off, end)]);
    entries++;
    const sep = key.indexOf(0x21);
    if (sep < 0 || sep % 2 !== 0) { bad++; continue; }
    let py = '';
    let ok = true;
    for (let i = 0; i < sep; i += 2) {
      const ini = key[i] - 0x41, fin = key[i + 1] - 0x41;
      if (ini < 0 || ini >= INITIALS.length || fin < 0 || fin >= FINALS.length) { ok = false; break; }
      py += INITIALS[ini] + FINALS[fin];
    }
    const hanzi = key.subarray(sep + 1).toString('utf8');
    if (!ok || !py || !hanzi) { bad++; continue; }
    if (!big.has(py)) big.set(py, new Set());
    big.get(py).add(hanzi);
    continue;
  }
  for (let c = 1; c < 256; c++) {
    const to = b ^ c;
    if (to < size && check[to] === from) stack.push([to, prefix.concat(c)]);
  }
}
console.log('fcitx entries', entries, 'bad', bad, 'distinct keys', big.size);

// 2) 谷歌词库（键为连写），按词频降序保留
const google = JSON.parse(fs.readFileSync(googleFile, 'utf8'));
const merged = new Map(); // py -> [{w, f, tier}]
let gk = 0, ge = 0;
for (const [py, list] of Object.entries(google)) {
  if (!/^[a-z]+$/.test(py)) continue;
  gk++;
  const arr = list
    .slice()
    .sort((a, b) => b.f - a.f)
    .map((e) => ({ w: e.w, f: e.f, tier: 3 }));
  merged.set(py, arr);
  ge += arr.length;
}
console.log('google keys', gk, 'entries', ge);

// 3) 合并大词库（同拼音同词去重）
let added = 0;
for (const [py, set] of big) {
  const cur = merged.get(py) || [];
  const exist = new Set(cur.map((x) => x.w));
  for (const w of set) {
    if (exist.has(w)) continue;
    exist.add(w);
    cur.push({ w, f: 1, tier: 1 });
    added++;
  }
  if (!merged.has(py)) merged.set(py, cur);
}
console.log('added from fcitx', added);

// 4) 生成 blob
const keys = [...merged.keys()].sort();
const keyCount = keys.length;
const keyBufs = keys.map((k) => Buffer.from(k, 'ascii'));
const wordBufs = [];
const freqs = [];
const perKey = [];
// 谷歌词频 log10 分桶到 1..255，大词库词记 0
function freqBucket(f, tier) {
  if (tier !== 3) return 0;
  if (f <= 1) return 1;
  return Math.max(1, Math.min(255, Math.round(Math.log10(f) * 51)));
}
for (const k of keys) {
  const list = merged.get(k);
  // 谷歌词在前（保持词频序），大词库词在后
  list.sort((a, b) => (b.tier - a.tier) || (b.f - a.f));
  let n = list.length;
  if (n > 255) n = 255; // u8 上限
  perKey.push(n);
  for (let i = 0; i < n; i++) {
    wordBufs.push(Buffer.from(list[i].w, 'utf8'));
    freqs.push(freqBucket(list[i].f, list[i].tier));
  }
}
const wordCount = wordBufs.length;
console.log('blob keys', keyCount, 'words', wordCount);

const kbTotal = keyBufs.reduce((a, b) => a + b.length, 0);
const wbTotal = wordBufs.reduce((a, b) => a + b.length, 0);

// t9 顺序由 App 加载时构建，此处不再写入

const HEADER = 24;
const total = HEADER + keyCount + kbTotal + keyCount + wordCount + wbTotal + wordCount;
const buf = Buffer.alloc(total);
let p = 0;
buf.writeUInt32LE(0x5348494d, p); p += 4; // SHIM
buf.writeUInt32LE(3, p); p += 4;          // version
buf.writeUInt32LE(keyCount, p); p += 4;
buf.writeUInt32LE(wordCount, p); p += 4;
buf.writeUInt32LE(kbTotal, p); p += 4;
buf.writeUInt32LE(wbTotal, p); p += 4;
for (let i = 0; i < keyCount; i++) { buf.writeUInt8(keyBufs[i].length, p); p += 1; }
for (const kb of keyBufs) { kb.copy(buf, p); p += kb.length; }
for (let i = 0; i < keyCount; i++) { buf.writeUInt8(perKey[i], p); p += 1; }
for (let i = 0; i < wordCount; i++) { buf.writeUInt8(wordBufs[i].length, p); p += 1; }
for (const wb of wordBufs) { wb.copy(buf, p); p += wb.length; }
for (let i = 0; i < wordCount; i++) { buf.writeUInt8(freqs[i], p); p += 1; }
if (p !== total) throw new Error('layout mismatch');

const gz = zlib.gzipSync(buf, { level: 9 });
fs.writeFileSync(outFile, gz);
console.log('raw', buf.length, 'gz', gz.length, '->', outFile);
