import 'dart:convert';

/// 手机扫码同步：纯 Dart 协议与移动端 H5 页面生成（不依赖 dart:io，便于单测与 Web 编译）。
///
/// 电脑端弹二维码 -> 手机同 WiFi 扫码打开本页 -> 拍照 / 选图 / 选文件 / 发文字 / 查看电脑对话。
/// 所有请求路径都带一次性随机 token，弹层关闭即停服务器。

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
/// 请求体上限由服务器读取时限制（45MB 原始字节，base64 后约 60MB）。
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

/// 把电脑端对话摘要编码为 JSON（供手机页展示，纯文本，不含大图 base64）。
String encodePhoneSyncConversation(List<Map<String, String>> messages) =>
    jsonEncode({'messages': messages});

/// 生成手机端「手机联动」页面 HTML（外观与移动端答疑页一致：
/// 顶部会话切换 / 新对话、中间对话区、底部输入框；上传能力收敛到输入框「+」菜单）。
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
<title>TITLE · 拾学 AI · 手机联动</title>
<style>
:root{--bg:#111216;--card:#1d1e23;--card2:#23242b;--line:#ffffff1c;--txt:#f4f4f6;--sub:#a0a0ab;--faint:#6f707c;--accent:#5b8cff;--ok:#5cd693;--err:#ff8b8b;--warn:#f0b24a}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html,body{height:100%;margin:0}
body{background:var(--bg);color:var(--txt);font:15px/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif;overflow:hidden}
.hidden{display:none!important}
.app{height:100dvh;max-width:600px;margin:0 auto;display:flex;flex-direction:column;padding-top:env(safe-area-inset-top)}
/* 顶部栏：会话切换 / 答疑 / 新对话 */
.topbar{height:56px;flex:none;display:flex;align-items:center;justify-content:space-between;padding:0 14px;border-bottom:1px solid var(--line)}
.circle{width:38px;height:38px;border-radius:50%;border:1px solid var(--line);background:#23242b;color:var(--txt);display:flex;align-items:center;justify-content:center;cursor:pointer;font-family:inherit}
.circle:active{background:#32343d}
.circle svg{width:19px;height:19px}
.title-wrap{display:flex;align-items:center;gap:8px;font-size:17px;font-weight:700;letter-spacing:.3px}
.dot{width:7px;height:7px;border-radius:50%;background:var(--ok);box-shadow:0 0 0 3px #5cd69326}
.dot.off{background:var(--err);box-shadow:none}
/* 对话区 */
.conv{flex:1;min-height:0;overflow-y:auto;display:flex;flex-direction:column;gap:14px;padding:16px 14px 20px;-webkit-overflow-scrolling:touch}
.empty{color:var(--faint);font-size:13px;text-align:center;margin:auto}
.msg{max-width:86%;padding:10px 13px;border-radius:16px;font-size:15px;line-height:1.6;white-space:pre-wrap;word-break:break-word}
.msg.user{align-self:flex-end;background:#345aa8;color:#fff;border-bottom-right-radius:5px}
.msg.ai{align-self:flex-start;background:#23242b;color:#e9e9ee;border-bottom-left-radius:5px}
/* 底部输入区 */
.composer-wrap{flex:none;position:relative;padding:8px 12px calc(10px + env(safe-area-inset-bottom));border-top:1px solid var(--line);background:var(--bg)}
.composer{display:flex;align-items:flex-end;gap:8px;background:#1d1e23;border:1px solid var(--line);border-radius:24px;padding:6px 7px 6px 6px}
.composer textarea{flex:1;min-width:0;max-height:120px;min-height:36px;resize:none;border:0;background:transparent;color:var(--txt);font:15px/1.45 inherit;padding:8px 4px;outline:none;overflow-y:auto}
.composer textarea::placeholder{color:#6f707c}
.plus,.send{flex:none;width:34px;height:34px;border-radius:50%;border:0;display:flex;align-items:center;justify-content:center;cursor:pointer;font-family:inherit}
.plus{background:#2a2c34;color:var(--txt);font-size:22px;line-height:1}
.plus:active{background:#393b45}
.send{background:var(--accent);color:#fff;font-size:19px;font-weight:700}
.send:disabled{opacity:.4;pointer-events:none}
.add-menu{position:absolute;left:12px;bottom:calc(72px + env(safe-area-inset-bottom));display:flex;gap:8px;background:var(--card);border:1px solid var(--line);border-radius:14px;padding:8px;box-shadow:0 8px 26px #0008}
.add-menu button{border:1px solid var(--line);background:#2a2c34;color:var(--txt);border-radius:10px;padding:9px 12px;font:13px/1.2 inherit;cursor:pointer}
.add-menu button:active{background:#393b45}
#status{position:absolute;left:50%;bottom:calc(72px + env(safe-area-inset-bottom));transform:translateX(-50%);max-width:86%;background:#2a2c34;border:1px solid var(--line);color:var(--txt);border-radius:999px;padding:7px 14px;font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;box-shadow:0 6px 20px #0006;opacity:0;pointer-events:none;transition:opacity .2s}
#status.show{opacity:1}
#status.err{color:var(--err)}
#status.warn{color:var(--warn)}
#status.ok{color:#8be0ae}
/* 对话切换抽屉 */
.mask{position:fixed;inset:0;background:#0009;z-index:30}
.drawer{position:fixed;top:0;bottom:0;left:0;width:min(82vw,320px);background:var(--card);border-right:1px solid var(--line);z-index:31;display:flex;flex-direction:column;padding:calc(14px + env(safe-area-inset-top)) 12px calc(14px + env(safe-area-inset-bottom));transform:translateX(-100%);transition:transform .22s ease}
.drawer.open{transform:translateX(0)}
.drawer-head{display:flex;align-items:center;justify-content:space-between;padding:6px 6px 14px;font-size:16px;font-weight:700}
.drawer-head button{border:0;background:transparent;color:var(--sub);font-size:20px;cursor:pointer}
.session-list{flex:1;overflow-y:auto;display:flex;flex-direction:column;gap:6px}
.session{padding:11px 12px;border-radius:11px;background:transparent;color:var(--txt);text-align:left;border:1px solid transparent;font:14px/1.4 inherit;cursor:pointer;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.session:active{background:#ffffff10}
.session.active{background:#5b8cff24;border-color:#5b8cff55;color:#cfe0ff;font-weight:600}
.drawer-new{margin-top:10px;border:1px solid var(--line);background:#2a2c34;color:var(--txt);border-radius:12px;padding:12px;font:14px/1.2 inherit;font-weight:600;cursor:pointer}
</style>
</head>
<body>
<div class="app">
  <header class="topbar">
    <button class="circle" id="btnMenu" aria-label="对话切换"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 7h16M4 12h16M4 17h16"/></svg></button>
    <div class="title-wrap"><span>答疑</span><span class="dot" id="linkDot" title="连接状态"></span></div>
    <button class="circle" id="btnNew" aria-label="新对话"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg></button>
  </header>
  <main class="conv" id="conv"><div class="empty">加载中…</div></main>
  <div class="composer-wrap" id="composer">
    <div class="add-menu hidden" id="addMenu">
      <button type="button" id="btnCamera">拍照</button>
      <button type="button" id="btnGallery">相册</button>
      <button type="button" id="btnFile">文件</button>
    </div>
    <div id="status" role="status"></div>
    <div class="composer">
      <button type="button" class="plus" id="btnAdd" aria-label="添加图片或文件">+</button>
      <textarea id="textInput" rows="1" placeholder="发消息…"></textarea>
      <button type="button" class="send" id="btnText" aria-label="发送">↑</button>
    </div>
  </div>
</div>
<input type="file" id="inCamera" accept="image/*" capture="environment" class="hidden">
<input type="file" id="inGallery" accept="image/*" multiple class="hidden">
<input type="file" id="inFile" accept=".pdf,.doc,.docx,.ppt,.pptx,.txt,.md,.csv,.xls,.xlsx,.epub,.zip" class="hidden">
<div class="mask hidden" id="drawerMask"></div>
<aside class="drawer" id="drawer" aria-label="对话切换">
  <div class="drawer-head"><span>对话</span><button type="button" id="btnCloseDrawer" aria-label="关闭">×</button></div>
  <div class="session-list" id="sessionList"><div class="empty">加载中…</div></div>
  <button type="button" class="drawer-new" id="btnDrawerNew">+ 新对话</button>
</aside>
<script>
const BASE = '__BASE__';
const TOKEN = (location.hash || '').replace(/^#/, '');
const AUTH = {'x-sync-token': TOKEN};
const MAX_IMAGES = __MAX_IMAGES__;
const ALLOW_IMAGES = __ALLOW_IMAGES__;
const ALLOW_FILES = __ALLOW_FILES__;
const ALLOW_TEXT = __ALLOW_TEXT__;
const $ = id => document.getElementById(id);
let offline = false;
let convSig = '';
let sessionSig = '';
let sending = false;
let toastTimer = null;

function toast(msg, cls){
  const el = $('status');
  el.textContent = msg;
  el.className = 'show' + (cls ? ' ' + cls : '');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { el.className = ''; }, 2600);
}
function setLink(ok){
  offline = !ok;
  $('linkDot').className = ok ? 'dot' : 'dot off';
}

async function api(path, payload){
  const opt = payload ? {
    method: 'POST', headers: Object.assign({'Content-Type': 'application/json'}, AUTH), body: JSON.stringify(payload)
  } : { cache: 'no-store', headers: AUTH };
  const r = await fetch(BASE + path, opt);
  const j = await r.json().catch(() => ({}));
  if(!r.ok || j.ok === false) throw new Error(j.error || ('HTTP ' + r.status));
  return j;
}
function postUpload(payload, timeoutMs){
  const ctrl = new AbortController();
  const tm = setTimeout(() => ctrl.abort(), timeoutMs || 60000);
  return fetch(BASE + '/upload', {
    method:'POST', headers:Object.assign({'Content-Type':'application/json'}, AUTH), body:JSON.stringify(payload), signal: ctrl.signal
  }).then(async r => {
    const j = await r.json().catch(() => ({}));
    if(!r.ok || !j.ok) throw new Error(j.error || ('HTTP ' + r.status));
    return j;
  }).finally(() => clearTimeout(tm));
}

/* ---------- 选图压缩：最长边 1280，JPEG 0.82，与 App 端一致 ---------- */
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

/* ---------- 发送文字 / 文件（选中即同步） ---------- */
async function sendText(){
  if(!ALLOW_TEXT) return;
  const text = $('textInput').value.trim();
  if(!text || sending) return;
  sending = true;
  $('btnText').disabled = true;
  try {
    await postUpload({ kind: 'text', text }, 30000);
    $('textInput').value = '';
    toast('已同步到电脑 ✓', 'ok');
    await pollHello();
  } catch(e){
    toast('发送失败：' + (e.message || '网络异常'), 'err');
  } finally {
    sending = false;
    $('btnText').disabled = false;
  }
}
async function sendPicked(files, kind){
  const list = Array.from(files || []);
  if(!list.length) return;
  if(kind === 'image' && !ALLOW_IMAGES) return;
  if(kind === 'file' && !ALLOW_FILES) return;
  if(kind === 'image' && list.length > MAX_IMAGES){
    toast('一次最多发送 ' + MAX_IMAGES + ' 张图片', 'warn');
    list.splice(MAX_IMAGES);
  }
  if(sending) return;
  sending = true;
  let ok = 0;
  for(const f of list){
    try {
      if(kind === 'image'){
        const data = await compressImage(f);
        await postUpload({ kind: 'image', data, name: f.name || 'image.jpg', size: f.size }, 90000);
      } else {
        if(f.size > 32 * 1024 * 1024) throw new Error('文件超过 32MB');
        const data = await fileToDataURL(f);
        await postUpload({ kind: 'file', data, name: f.name || 'file', mime: f.type || 'application/octet-stream' }, 120000);
      }
      ok++;
    } catch(e){
      toast('「' + (f.name || '文件') + '」发送失败：' + (e.message || '网络异常'), 'err');
    }
  }
  sending = false;
  if(ok > 0){
    toast('已同步到电脑 ✓', 'ok');
    await pollHello();
  }
}

/* ---------- 对话内容 ---------- */
function renderConv(list){
  const box = $('conv');
  const sig = (list || []).map(m => (m.role || '') + ':' + (m.text || '')).join('|');
  if(sig === convSig) return;
  convSig = sig;
  box.textContent = '';
  if(!list.length){ box.innerHTML = '<div class="empty">暂无对话记录</div>'; return; }
  for(const m of list){
    const div = document.createElement('div');
    div.className = 'msg ' + (m.role === 'user' ? 'user' : 'ai');
    div.textContent = m.text || (m.image ? '[图片]' : (m.docName ? '[文档] ' + m.docName : ''));
    box.appendChild(div);
  }
  box.scrollTop = box.scrollHeight;
}
async function pollConv(){
  try {
    const j = await api('/conversation');
    renderConv(j.messages || []);
  } catch(e){ /* 断开状态由 hello 轮询提示 */ }
}

/* ---------- 会话切换 / 新对话 ---------- */
function renderSessions(list){
  const box = $('sessionList');
  const sig = (list || []).map(s => s.id + ':' + s.title + ':' + (s.current ? '1' : '0')).join('|');
  if(sig === sessionSig) return;
  sessionSig = sig;
  box.textContent = '';
  if(!list.length){ box.innerHTML = '<div class="empty">暂无对话</div>'; return; }
  for(const s of list){
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'session' + (s.current ? ' active' : '');
    btn.textContent = s.title || '新会话';
    btn.onclick = () => switchSession('open', s.id);
    box.appendChild(btn);
  }
}
async function pollSessions(){
  try {
    const j = await api('/sessions');
    renderSessions(j.sessions || []);
  } catch(e){ /* 断开状态由 hello 轮询提示 */ }
}
async function switchSession(action, id){
  try {
    await api('/session', { action, id: id || '' });
    closeDrawer();
    await pollConv();
    await pollSessions();
    toast(action === 'new' ? '已新建对话' : '已切换对话', 'ok');
  } catch(e){
    toast('操作失败：' + (e.message || '网络异常'), 'err');
  }
}
function openDrawer(){
  $('drawer').classList.add('open');
  $('drawerMask').classList.remove('hidden');
  pollSessions();
}
function closeDrawer(){
  $('drawer').classList.remove('open');
  $('drawerMask').classList.add('hidden');
}

async function pollHello(){
  try {
    const j = await api('/hello');
    setLink(true);
    return j;
  } catch(e){
    setLink(false);
    return null;
  }
}

/* ---------- 每 2.5 秒轮询：连接状态 + 对话 ---------- */
let pollTimer = null;
function startPolling(){
  stopPolling();
  pollTimer = setInterval(() => {
    pollHello();
    pollConv();
  }, 2500);
}
function stopPolling(){ if(pollTimer){ clearInterval(pollTimer); pollTimer = null; } }

/* ---------- 绑定 ---------- */
$('btnMenu').onclick = openDrawer;
$('btnCloseDrawer').onclick = closeDrawer;
$('drawerMask').onclick = closeDrawer;
$('btnNew').onclick = () => switchSession('new');
$('btnDrawerNew').onclick = () => switchSession('new');
$('btnText').onclick = sendText;
$('textInput').addEventListener('keydown', e => {
  if(e.key === 'Enter' && !e.shiftKey && !e.isComposing){ e.preventDefault(); sendText(); }
});
$('btnAdd').onclick = () => $('addMenu').classList.toggle('hidden');
const bindPick = (btn, input, kind) => {
  $(btn).onclick = () => {
    $('addMenu').classList.add('hidden');
    $(input).click();
  };
  $(input).onchange = e => {
    sendPicked(e.target.files, kind);
    e.target.value = '';
  };
};
bindPick('btnCamera', 'inCamera', 'image');
bindPick('btnGallery', 'inGallery', 'image');
bindPick('btnFile', 'inFile', 'file');
document.addEventListener('click', e => {
  if(!$('addMenu').classList.contains('hidden') && !e.target.closest('#addMenu') && !e.target.closest('#btnAdd')){
    $('addMenu').classList.add('hidden');
  }
});

window.addEventListener('offline', () => setLink(false));
window.addEventListener('online', () => { pollHello().then(j => { if(j) pollConv(); }); });

(async function init(){
  await pollHello();
  pollConv();
  startPolling();
})();
</script>
</body>
</html>
'''
      .replaceFirst('TITLE', safeTitle)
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
