import 'dart:convert';

/// 手机扫码同步：纯 Dart 协议与移动端 H5 页面生成（不依赖 dart:io，便于单测与 Web 编译）。
///
/// 电脑端（电脑模式）常驻局域网服务 -> 手机同 WiFi 扫码打开本页 -> 直接发送文字 / 图片 / 文档，
/// 发送即同步到电脑端，无需二次确认。服务常驻期间关闭二维码窗口不会断开连接。

/// 上传项类型（与 H5 端 JSON 的 kind 字段一一对应）
class PhoneSyncItem {
  final String kind; // 'image' | 'text' | 'file'
  final String? image; // image: data:image/jpeg;base64,...

  /// image: 原始文件名（仅用于电脑端列表展示，可空）；file: 同上
  final String? name;
  final String? text; // text: 文本内容
  final String? mime; // file: MIME
  final List<int>? bytes; // file: 原始字节
  final int? size; // 原始字节数（image/file，仅用于展示）

  /// 展示用名称：文件/图片有名字就用名字，否则给出占位
  String get displayName {
    final n = (name ?? '').trim();
    if (n.isNotEmpty) return n;
    if (kind == 'image') return '图片';
    if (kind == 'text') return '文字';
    return '文件';
  }

  const PhoneSyncItem({
    required this.kind,
    this.image,
    this.text,
    this.name,
    this.mime,
    this.bytes,
    this.size,
  });

  /// 删除定位键（与电脑端 PhoneSyncRecord.key 对齐）：
  /// image 用内容哈希、file 用文件名、text 固定 'text'。
  String get deleteKey {
    switch (kind) {
      case 'file':
        return name ?? 'file';
      case 'text':
        return 'text';
      default:
        return _fnv1a(image ?? '');
    }
  }

  static String _fnv1a(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h.toRadixString(16);
  }
}

/// 解析手机端 POST /upload 的 JSON 请求体；格式非法时抛 [FormatException]。
/// 请求体上限由服务器读取时限制（60MB 原始字节，base64 后约 80MB）。
PhoneSyncItem parsePhoneSyncPayload(String body) {
  if (body.isEmpty) throw const FormatException('empty body');
  final decoded = jsonDecode(body);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('payload must be an object');
  }
  final kind = decoded['kind']?.toString() ?? '';
  final rawName = decoded['name']?.toString() ?? '';
  switch (kind) {
    case 'image':
      final data = decoded['data']?.toString() ?? '';
      if (!data.startsWith('data:image/') || !data.contains(';base64,')) {
        throw const FormatException('invalid image data url');
      }
      final b64 = data.substring(data.indexOf(';base64,') + 8);
      if (b64.isEmpty) throw const FormatException('empty image');
      final size = (decoded['size'] is num)
          ? (decoded['size'] as num).toInt()
          : (b64.length * 3 ~/ 4);
      return PhoneSyncItem(
        kind: 'image',
        image: data,
        name: rawName.trim().isEmpty ? null : rawName.trim(),
        size: size,
      );
    case 'text':
      final text = decoded['text']?.toString() ?? '';
      if (text.trim().isEmpty) throw const FormatException('empty text');
      return PhoneSyncItem(kind: 'text', text: text, name: '文字');
    case 'file':
      final data = decoded['data']?.toString() ?? '';
      if (!data.contains(';base64,')) {
        throw const FormatException('invalid file data url');
      }
      final name = rawName.isEmpty ? 'file' : rawName;
      final mime = decoded['mime']?.toString() ?? 'application/octet-stream';
      final b64 = data.substring(data.indexOf(';base64,') + 8);
      final bytes = base64Decode(b64);
      if (bytes.isEmpty) throw const FormatException('empty file');
      return PhoneSyncItem(
        kind: 'file',
        name: name,
        mime: mime,
        bytes: bytes,
        size: bytes.length,
      );
    default:
      throw FormatException('unknown kind: $kind');
  }
}

/// 拼出手机扫码访问的地址。token 放在 URL 片段（#）里：
/// 片段不会随请求发往服务器，也不会进入服务端访问日志或 Referer；
/// 页面打开后由 JS 读取并放进 `x-sync-token` 请求头调用接口。
String phoneSyncUrl(String ip, int port, String token) =>
    'http://$ip:$port/#$token';

/// 把电脑端对话摘要编码为 JSON（保留兼容接口，手机页已改为纯传输页不再使用）。
String encodePhoneSyncConversation(List<Map<String, String>> messages) =>
    jsonEncode({'messages': messages});

/// 生成手机端「手机联动」页面 HTML：极简直接传输页。
/// 手机端输入文字 / 选择图片 / 选择文档后立即上传到电脑端，无需选择是否同步。
/// 页面为无状态静态壳，token 从 URL 片段读取，并以 `x-sync-token` 请求头调用 `/api/*`。
String buildPhoneSyncHtml(
  String token,
  String title, {
  bool allowImages = true,
  bool allowFiles = true,
  bool allowText = true,
  int maxImages = 9,
}) {
  const base = '/api';
  final safeTitle = _escapeHtml(title);
  return r'''<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover,maximum-scale=1,user-scalable=no">
<meta name="theme-color" content="#111216">
<title>__TITLE__ · 拾学 AI · 手机联动</title>
<style>
:root{--bg:#111216;--card:#1d1e23;--card2:#23242b;--line:#ffffff1c;--txt:#f4f4f6;--sub:#a0a0ab;--faint:#6f707c;--accent:#5b8cff;--ok:#5cd693;--err:#ff8b8b;--warn:#f0b24a}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html,body{height:100%;margin:0}
body{background:var(--bg);color:var(--txt);font:15px/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif;overflow:hidden}
.hidden{display:none!important}
.app{height:100dvh;max-width:600px;margin:0 auto;display:flex;flex-direction:column;padding-top:env(safe-area-inset-top)}
.topbar{height:56px;flex:none;display:flex;align-items:center;justify-content:space-between;padding:0 16px;border-bottom:1px solid var(--line)}
.title-wrap{display:flex;align-items:center;gap:8px;min-width:0;font-size:16px;font-weight:700;letter-spacing:.3px}
.title-wrap .title{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.link{flex:none;display:flex;align-items:center;gap:6px;padding:5px 10px;border:1px solid var(--line);border-radius:999px;background:var(--card);font-size:12px;color:var(--sub)}
.dot{width:7px;height:7px;border-radius:50%;background:var(--ok);box-shadow:0 0 0 3px #5cd69326}
.dot.off{background:var(--err);box-shadow:none}
.sent{flex:1;min-height:0;overflow-y:auto;display:flex;flex-direction:column;gap:8px;padding:14px 14px 18px;-webkit-overflow-scrolling:touch}
.empty{color:var(--faint);font-size:13px;line-height:1.7;text-align:center;margin:auto;padding:0 18px}
.sent-title{font-size:12px;color:var(--sub);padding:0 2px 2px}
.item{display:flex;align-items:center;gap:9px;padding:10px 11px;border-radius:12px;background:var(--card);border:1px solid var(--line)}
.badge{flex:none;font-size:11px;font-weight:600;padding:3px 7px;border-radius:6px;background:#5b8cff22;color:#a9c4ff}
.badge.image{background:#5cd69322;color:#8be0ae}
.badge.file{background:#f0b24a22;color:#f0c777}
.item-text{flex:1;min-width:0;font-size:13.5px;line-height:1.45;word-break:break-word;white-space:pre-wrap;max-height:4.4em;overflow:hidden}
.item-del{flex:none;border:1px solid var(--line);background:transparent;color:var(--sub);border-radius:8px;padding:5px 9px;font:12px/1.2 inherit;cursor:pointer}
.item-del:active{background:#ffffff10}
.composer-wrap{flex:none;position:relative;padding:8px 12px calc(10px + env(safe-area-inset-bottom));border-top:1px solid var(--line);background:var(--bg)}
.composer{display:flex;align-items:flex-end;gap:8px;background:#1d1e23;border:1px solid var(--line);border-radius:24px;padding:6px 7px 6px 6px}
.composer textarea{flex:1;min-width:0;max-height:120px;min-height:36px;resize:none;border:0;background:transparent;color:var(--txt);font:15px/1.45 inherit;padding:8px 4px;outline:none;overflow-y:auto}
.composer textarea::placeholder{color:#6f707c}
.plus,.send{flex:none;width:34px;height:34px;border-radius:50%;border:0;display:flex;align-items:center;justify-content:center;cursor:pointer;font-family:inherit}
.plus{background:#2a2c34;color:var(--txt);font-size:22px;line-height:1}
.plus:active{background:#393b45}
.send{background:var(--accent);color:#fff;font-size:19px;font-weight:700}
.send:disabled{opacity:.4;pointer-events:none}
.add-menu{position:absolute;left:12px;bottom:calc(72px + env(safe-area-inset-bottom));display:flex;gap:8px;background:var(--card);border:1px solid var(--line);border-radius:14px;padding:8px;box-shadow:0 8px 26px #0008;z-index:5}
.add-menu button{border:1px solid var(--line);background:#2a2c34;color:var(--txt);border-radius:10px;padding:9px 12px;font:13px/1.2 inherit;cursor:pointer}
.add-menu button:active{background:#393b45}
#status{position:absolute;left:50%;bottom:calc(72px + env(safe-area-inset-bottom));transform:translateX(-50%);max-width:86%;background:#2a2c34;border:1px solid var(--line);color:var(--txt);border-radius:999px;padding:7px 14px;font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;box-shadow:0 6px 20px #0006;opacity:0;pointer-events:none;transition:opacity .2s;z-index:6}
#status.show{opacity:1}
#status.err{color:var(--err)}
#status.warn{color:var(--warn)}
#status.ok{color:#8be0ae}
</style>
</head>
<body>
<div class="app">
  <header class="topbar">
    <div class="title-wrap"><span class="title">__TITLE__</span></div>
    <div class="link"><span class="dot off" id="linkDot"></span><span id="linkText">连接中…</span></div>
  </header>
  <main class="sent" id="sentList"></main>
  <div class="composer-wrap" id="composer">
    <div class="add-menu hidden" id="addMenu">
      <button type="button" id="btnCamera">拍照</button>
      <button type="button" id="btnGallery">相册</button>
      <button type="button" id="btnFile">文件</button>
    </div>
    <div id="status" role="status"></div>
    <div class="composer">
      <button type="button" class="plus" id="btnAdd" aria-label="添加图片或文档">+</button>
      <textarea id="textInput" rows="1" placeholder="输入文字，直接同步到电脑…"></textarea>
      <button type="button" class="send" id="btnText" aria-label="发送">↑</button>
    </div>
  </div>
</div>
<input type="file" id="inCamera" accept="image/*" capture="environment" class="hidden">
<input type="file" id="inGallery" accept="image/*" multiple class="hidden">
<input type="file" id="inFile" accept=".pdf,.doc,.docx,.ppt,.pptx,.txt,.md,.csv,.xls,.xlsx,.epub,.zip" class="hidden">
<script>
const BASE = '__BASE__';
const TOKEN = (location.hash || '').replace(/^#/, '');
const AUTH = {'x-sync-token': TOKEN};
const MAX_IMAGES = __MAX_IMAGES__;
const ALLOW_IMAGES = __ALLOW_IMAGES__;
const ALLOW_FILES = __ALLOW_FILES__;
const ALLOW_TEXT = __ALLOW_TEXT__;
const $ = id => document.getElementById(id);
let toastTimer = null;
let sendingText = false;
let items = [];

function toast(msg, cls){
  const el = $('status');
  el.textContent = msg;
  el.className = 'show' + (cls ? ' ' + cls : '');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { el.className = ''; }, 2600);
}
function setLink(ok){
  $('linkDot').className = ok ? 'dot' : 'dot off';
  $('linkText').textContent = ok ? '已连接电脑' : '未连接，正在重试';
}
function errMsg(e){
  const s = (e && e.message) ? e.message : String(e || '');
  if(!s || s === 'Failed to fetch' || s.indexOf('NetworkError') >= 0){
    return '网络异常，请确认手机与电脑在同一 WiFi';
  }
  return s;
}
async function api(path, payload, timeoutMs){
  const opt = payload ? {
    method: 'POST',
    headers: Object.assign({'Content-Type': 'application/json'}, AUTH),
    body: JSON.stringify(payload)
  } : { cache: 'no-store', headers: AUTH };
  let timer = null;
  let ctrl = null;
  if(typeof AbortController !== 'undefined'){
    ctrl = new AbortController();
    opt.signal = ctrl.signal;
    timer = setTimeout(() => ctrl.abort(), timeoutMs || 60000);
  }
  try {
    const r = await fetch(BASE + path, opt);
    const j = await r.json().catch(() => ({}));
    if(!r.ok || j.ok === false) throw new Error(j.error || ('HTTP ' + r.status));
    return j;
  } catch(e){
    if(e && e.name === 'AbortError') throw new Error('请求超时，请重试');
    throw e;
  } finally {
    if(timer) clearTimeout(timer);
  }
}

/* ---------- 选图压缩：最长边 1280，JPEG 0.82 ---------- */
function compressImage(file){
  return new Promise((resolve, reject) => {
    const img = new Image();
    const url = URL.createObjectURL(file);
    img.onload = () => {
      try {
        const max = 1280;
        let w = img.naturalWidth, h = img.naturalHeight;
        const s = Math.min(1, max / Math.max(w, h));
        w = Math.max(1, Math.round(w * s));
        h = Math.max(1, Math.round(h * s));
        const c = document.createElement('canvas');
        c.width = w; c.height = h;
        const ctx = c.getContext('2d');
        ctx.fillStyle = '#fff';
        ctx.fillRect(0, 0, w, h);
        ctx.drawImage(img, 0, 0, w, h);
        const data = c.toDataURL('image/jpeg', 0.82);
        URL.revokeObjectURL(url);
        resolve(data);
      } catch(e) { URL.revokeObjectURL(url); reject(e); }
    };
    img.onerror = () => { URL.revokeObjectURL(url); reject(new Error('图片读取失败')); };
    img.src = url;
  });
}
function fileToDataURL(file){
  return new Promise((res, rej) => {
    const rd = new FileReader();
    rd.onload = () => res(rd.result);
    rd.onerror = () => rej(new Error('读取失败'));
    rd.readAsDataURL(file);
  });
}

/* ---------- 已同步列表 ---------- */
function renderSent(){
  const box = $('sentList');
  box.textContent = '';
  if(!items.length){
    const empty = document.createElement('div');
    empty.className = 'empty';
    empty.textContent = '还没有发送内容。在下方输入文字，或点 + 选择图片、文档，发送后直接同步到电脑。';
    box.appendChild(empty);
    return;
  }
  const head = document.createElement('div');
  head.className = 'sent-title';
  head.textContent = '已同步到电脑（' + items.length + '）';
  box.appendChild(head);
  for(let i = items.length - 1; i >= 0; i--){
    const it = items[i];
    const row = document.createElement('div');
    row.className = 'item';
    const badge = document.createElement('span');
    badge.className = 'badge ' + (it.kind || 'file');
    badge.textContent = it.kind === 'image' ? '图片' : (it.kind === 'file' ? '文档' : '文字');
    const text = document.createElement('span');
    text.className = 'item-text';
    text.textContent = it.preview || it.name || '';
    const del = document.createElement('button');
    del.type = 'button';
    del.className = 'item-del';
    del.textContent = '撤回';
    del.onclick = () => removeItem(it);
    row.appendChild(badge);
    row.appendChild(text);
    row.appendChild(del);
    box.appendChild(row);
  }
}
async function refreshHello(){
  try {
    const j = await api('/hello', null, 10000);
    setLink(true);
    items = Array.isArray(j.items) ? j.items : [];
    renderSent();
    return true;
  } catch(e){
    setLink(false);
    return false;
  }
}
async function removeItem(it){
  try {
    const r = await api('/upload', {kind: 'delete', id: it.id, key: it.key}, 15000);
    // 电脑端已找不到该项（被删/已消费）：如实提示，不说「已撤回」
    if(r && r.removed === false){
      toast('电脑端未找到该项目，可能已被移除', 'warn');
    } else {
      toast('已撤回', 'ok');
    }
    await refreshHello();
  } catch(e){
    toast('撤回失败：' + errMsg(e), 'err');
  }
}

/* ---------- 发送即同步：文字 / 图片 / 文档 ---------- */
async function sendText(){
  if(sendingText) return;
  const el = $('textInput');
  const text = el.value.trim();
  if(!text) return;
  if(!ALLOW_TEXT){ toast('当前模式不支持文字', 'warn'); return; }
  sendingText = true;
  $('btnText').disabled = true;
  try {
    await api('/upload', {kind: 'text', text: text}, 30000);
    el.value = '';
    autoGrow();
    toast('文字已同步到电脑 ✓', 'ok');
    await refreshHello();
  } catch(e){
    toast('发送失败：' + errMsg(e), 'err');
  } finally {
    sendingText = false;
    $('btnText').disabled = false;
  }
}
async function sendImages(files){
  if(!ALLOW_IMAGES){ toast('当前模式不支持图片', 'warn'); return; }
  const list = Array.from(files || []);
  if(!list.length) return;
  const max = Math.max(1, MAX_IMAGES);
  const batch = list.slice(0, max);
  if(list.length > max) toast('一次最多同步 ' + max + ' 张图片', 'warn');
  let sent = 0;
  for(let i = 0; i < batch.length; i++){
    const f = batch[i];
    toast('正在同步图片 ' + (i + 1) + '/' + batch.length + '…', '');
    try {
      const data = await compressImage(f);
      await api('/upload', {
        kind: 'image',
        data: data,
        name: f.name || ('图片' + (i + 1)),
        size: f.size || 0
      }, 120000);
      sent++;
    } catch(e){
      toast('「' + (f.name || '图片') + '」同步失败：' + errMsg(e), 'err');
    }
  }
  if(sent > 0){
    toast('已同步 ' + sent + ' 张图片到电脑 ✓', 'ok');
    await refreshHello();
  }
}
async function sendFiles(files){
  if(!ALLOW_FILES){ toast('当前模式不支持文档', 'warn'); return; }
  const list = Array.from(files || []);
  if(!list.length) return;
  let sent = 0;
  for(let i = 0; i < list.length; i++){
    const f = list[i];
    try {
      if(f.size > 32 * 1024 * 1024) throw new Error('文件超过 32MB');
      toast('正在同步「' + (f.name || '文件') + '」…', '');
      const data = await fileToDataURL(f);
      await api('/upload', {
        kind: 'file',
        data: data,
        name: f.name || 'file',
        mime: f.type || 'application/octet-stream'
      }, 120000);
      sent++;
    } catch(e){
      toast('「' + (f.name || '文件') + '」同步失败：' + errMsg(e), 'err');
    }
  }
  if(sent > 0){
    toast('已同步 ' + sent + ' 个文档到电脑 ✓', 'ok');
    await refreshHello();
  }
}

function autoGrow(){
  const el = $('textInput');
  el.style.height = 'auto';
  el.style.height = Math.min(el.scrollHeight, 120) + 'px';
}

let pollTimer = null;
function startPolling(){
  if(pollTimer) clearInterval(pollTimer);
  pollTimer = setInterval(() => { refreshHello(); }, 3000);
}

/* ---------- 绑定 ---------- */
$('btnText').onclick = sendText;
$('textInput').addEventListener('input', autoGrow);
$('textInput').addEventListener('keydown', e => {
  if(e.key === 'Enter' && !e.shiftKey && !e.isComposing){ e.preventDefault(); sendText(); }
});
$('btnAdd').onclick = () => $('addMenu').classList.toggle('hidden');
$('btnCamera').onclick = () => { $('addMenu').classList.add('hidden'); $('inCamera').click(); };
$('btnGallery').onclick = () => { $('addMenu').classList.add('hidden'); $('inGallery').click(); };
$('btnFile').onclick = () => { $('addMenu').classList.add('hidden'); $('inFile').click(); };
$('inCamera').onchange = e => { sendImages(e.target.files); e.target.value = ''; };
$('inGallery').onchange = e => { sendImages(e.target.files); e.target.value = ''; };
$('inFile').onchange = e => { sendFiles(e.target.files); e.target.value = ''; };
document.addEventListener('click', e => {
  if(!$('addMenu').classList.contains('hidden') && !e.target.closest('#addMenu') && !e.target.closest('#btnAdd')){
    $('addMenu').classList.add('hidden');
  }
});
window.addEventListener('offline', () => setLink(false));
window.addEventListener('online', () => { refreshHello(); });
document.addEventListener('visibilitychange', () => { if(!document.hidden) refreshHello(); });

(function init(){
  renderSent();
  autoGrow();
  refreshHello();
  startPolling();
})();
</script>
</body>
</html>
'''
      .replaceAll('__TITLE__', safeTitle)
      .replaceFirst('__BASE__', base)
      .replaceFirst('__MAX_IMAGES__', '$maxImages')
      .replaceFirst('__ALLOW_IMAGES__', allowImages ? 'true' : 'false')
      .replaceFirst('__ALLOW_FILES__', allowFiles ? 'true' : 'false')
      .replaceFirst('__ALLOW_TEXT__', allowText ? 'true' : 'false')
      .replaceFirst('id="btnCamera"',
          allowImages ? 'id="btnCamera"' : 'id="btnCamera" class="hidden"')
      .replaceFirst('id="btnGallery"',
          allowImages ? 'id="btnGallery"' : 'id="btnGallery" class="hidden"')
      .replaceFirst('id="btnFile"',
          allowFiles ? 'id="btnFile"' : 'id="btnFile" class="hidden"')
      .replaceFirst('id="btnText"',
          allowText ? 'id="btnText"' : 'id="btnText" class="hidden"')
      .replaceFirst('id="btnAdd"',
          (allowImages || allowFiles)
              ? 'id="btnAdd"'
              : 'id="btnAdd" class="hidden"')
      .replaceFirst('class="composer-wrap" id="composer"',
          (allowText || allowImages || allowFiles)
              ? 'class="composer-wrap" id="composer"'
              : 'class="composer-wrap hidden" id="composer"');
}

String _escapeHtml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
