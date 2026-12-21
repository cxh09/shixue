import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'ime_engine.dart';

/// 内置输入法状态与输入接管：
/// 只在系统输入法被禁用的输入框（readOnly）聚焦时接管，直接改写其 TextEditingController。
class ImeController extends ChangeNotifier {
  bool enabled = false;

  /// 中文模式下的键位布局：qwerty（26 键）| t9（九键）
  String layout = 'qwerty';

  /// 当前模式：zh（中文拼音）| en（英文）| sym（数字与符号）
  String mode = 'zh';
  String _returnMode = 'zh';

  /// 符号面板分页：num（数字）/ sym（符号）
  String symbolPage = 'num';

  String composing = '';
  List<String> candidates = const [];
  int candidateIndex = 0;
  bool loading = false;
  bool shift = false;

  EditableTextState? _target;
  bool _attached = false;
  bool _disposed = false;
  int _querySeq = 0;

  bool get visible {
    final t = _target;
    return enabled && t != null && t.mounted;
  }

  /* ---------------- 生命周期 ---------------- */

  void attach() {
    if (_attached) return;
    _attached = true;
    FocusManager.instance.addListener(_handleFocusChanged);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
    _handleFocusChanged();
  }

  void detach() {
    if (!_attached) return;
    _attached = false;
    FocusManager.instance.removeListener(_handleFocusChanged);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
  }

  /// 物理键盘输入：仅在内置输入法接管输入框（visible）时拦截按键，
  /// 路由到与触屏键盘同一套 composing/候选逻辑。返回 true 表示已处理，
  /// 避免事件继续落到聚焦输入框（readOnly 下本就不会插入字母，双保险）。
  bool _handleHardwareKey(KeyEvent event) {
    if (!visible) return false;
    // 只处理按下与长按重复，抬起事件不处理。
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;

    final key = event.logicalKey;
    // 修饰键组合（Ctrl/Alt/Meta）留给系统快捷键，不拦截。
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return false;
    }

    // 字母 a-z
    if (key.keyId >= LogicalKeyboardKey.keyA.keyId &&
        key.keyId <= LogicalKeyboardKey.keyZ.keyId) {
      final letter = String.fromCharCode(
          'a'.codeUnitAt(0) + (key.keyId - LogicalKeyboardKey.keyA.keyId));
      if (mode == 'zh' && layout == 't9') {
        // 九键布局下物理全键盘字母仍按拼音处理，直觉上更符合用户预期。
        composing += letter;
        _query();
      } else {
        inputLetter(letter);
      }
      return true;
    }
    // 数字 0-9（主键盘区 + 小键盘）
    final digit = _digitOf(key);
    if (digit != null) {
      if (mode == 'zh' && composing.isNotEmpty && layout == 'qwerty') {
        // 拼音待选时，数字键选第 N 个候选（1-9）
        final n = int.tryParse(digit);
        if (n != null && n >= 1 && n <= candidates.length) {
          candidateIndex = n - 1;
          commitCandidate(candidates[candidateIndex]);
          return true;
        }
      }
      if (mode == 'zh' && layout == 't9') {
        inputDigit(digit);
      } else {
        insertText(digit);
      }
      return true;
    }
    if (key == LogicalKeyboardKey.space) {
      space();
      return true;
    }
    if (key == LogicalKeyboardKey.backspace) {
      backspace();
      return true;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      enter();
      return true;
    }
    if (key == LogicalKeyboardKey.escape) {
      hide();
      return true;
    }
    // 左右方向键：有 composing 时移动候选（简化为上下候选切换）
    if (key == LogicalKeyboardKey.arrowLeft && composing.isNotEmpty) {
      _cycleCandidate(-1);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowRight && composing.isNotEmpty) {
      _cycleCandidate(1);
      return true;
    }
    return false;
  }

  String? _digitOf(LogicalKeyboardKey key) {
    const mainKeys = [
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
    ];
    const numKeys = [
      LogicalKeyboardKey.numpad0,
      LogicalKeyboardKey.numpad1,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4,
      LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6,
      LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8,
      LogicalKeyboardKey.numpad9,
    ];
    final i = mainKeys.indexOf(key);
    if (i >= 0) return '$i';
    final j = numKeys.indexOf(key);
    if (j >= 0) return '$j';
    return null;
  }

  void _cycleCandidate(int delta) {
    if (candidates.isEmpty) return;
    var idx = candidateIndex + delta;
    if (idx < 0) idx += candidates.length;
    if (idx >= candidates.length) idx -= candidates.length;
    candidateIndex = idx;
    _notify();
  }

  void _handleFocusChanged() {
    EditableTextState? next;
    if (enabled) {
      final f = FocusManager.instance.primaryFocus;
      final ctx = f?.context;
      if (ctx != null && f!.hasFocus) {
        try {
          next = ctx.findAncestorStateOfType<EditableTextState>();
        } catch (_) {
          next = null;
        }
      }
    }
    if (!identical(next, _target)) {
      _target = next;
      _resetComposition();
      if (next != null) {
        ImeEngine.instance.ensureLoaded();
      }
      _notify();
    }
  }

  void setEnabled(bool value) {
    if (enabled == value) return;
    enabled = value;
    if (!value) {
      if (_target != null) {
        FocusManager.instance.primaryFocus?.unfocus();
      }
      _target = null;
      _resetComposition();
      _notify();
    } else {
      ImeEngine.instance.ensureLoaded();
      _handleFocusChanged();
      _notify();
    }
  }

  void setLayout(String value) {
    final next = value == 't9' ? 't9' : 'qwerty';
    if (layout == next) return;
    _flushComposition();
    layout = next;
    shift = false;
    _resetComposition();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    detach();
    super.dispose();
  }

  /* ---------------- 输入控制 ---------------- */

  void inputLetter(String ch) {
    if (mode == 'zh') {
      if (layout == 't9') return;
      composing += ch.toLowerCase();
      _query();
    } else if (mode == 'en') {
      final out = shift ? ch.toUpperCase() : ch.toLowerCase();
      if (shift) shift = false;
      insertText(out);
      _notify();
    }
  }

  void inputDigit(String digit) {
    if (mode != 'zh' || layout != 't9') return;
    composing += digit;
    _query();
  }

  void inputSymbol(String s) {
    insertText(s);
  }

  void space() {
    if (mode == 'zh' && composing.isNotEmpty) {
      _commitFirst();
      return;
    }
    insertText(' ');
  }

  void enter() {
    if (mode == 'zh' && composing.isNotEmpty) {
      _commitFirst();
      return;
    }
    final et = _target;
    if (et == null || !et.mounted) return;
    final w = et.widget;
    final submit = w.onSubmitted;
    if (submit != null) {
      submit(w.controller.text);
    } else if (w.maxLines == 1) {
      FocusManager.instance.primaryFocus?.unfocus();
    } else {
      insertText('\n');
    }
  }

  void backspace() {
    if (mode == 'zh' && composing.isNotEmpty) {
      composing = composing.substring(0, composing.length - 1);
      _query();
      return;
    }
    _deleteBackward();
  }

  void toggleShift() {
    if (mode == 'zh') {
      _flushComposition();
      mode = 'en';
      _returnMode = 'en';
      shift = true;
      _resetComposition();
      _notify();
    } else if (mode == 'en') {
      shift = !shift;
      _notify();
    }
  }

  void setMode(String m) {
    if (m == 'sym') {
      openSymbols();
      return;
    }
    final next = m == 'en' ? 'en' : 'zh';
    if (mode == next) return;
    _flushComposition();
    mode = next;
    _returnMode = next;
    shift = false;
    _resetComposition();
    _notify();
  }

  void toggleLanguage() {
    if (mode == 'sym') {
      _applyMode(_returnMode);
    } else {
      _applyMode(mode == 'zh' ? 'en' : 'zh');
    }
  }

  void _applyMode(String m) {
    final next = m == 'en' ? 'en' : 'zh';
    _flushComposition();
    mode = next;
    _returnMode = next;
    shift = false;
    _resetComposition();
    _notify();
  }

  void openSymbols() {
    if (mode == 'sym') return;
    _flushComposition();
    _returnMode = mode;
    mode = 'sym';
    shift = false;
    _resetComposition();
    _notify();
  }

  void setSymbolPage(String page) {
    final next = page == 'sym' ? 'sym' : 'num';
    if (symbolPage == next) return;
    symbolPage = next;
    _notify();
  }

  void commitCandidate(String word) {
    insertText(word);
    _resetComposition();
    _notify();
  }

  void commitCandidateAt(int index) {
    if (index < 0 || index >= candidates.length) return;
    candidateIndex = index;
    commitCandidate(candidates[index]);
  }

  void _commitFirst() {
    if (candidates.isNotEmpty) {
      final i = candidateIndex.clamp(0, candidates.length - 1);
      commitCandidate(candidates[i]);
      return;
    }
    final raw = composing;
    final isT9 = layout == 't9';
    _resetComposition();
    if (mode == 'zh' && raw.isNotEmpty && !isT9) {
      insertText(raw);
    }
    _notify();
  }

  void hide() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_target != null) {
      _target = null;
      _resetComposition();
      _notify();
    }
  }

  /* ---------------- 内部实现 ---------------- */

  void _resetComposition() {
    composing = '';
    candidates = const [];
    candidateIndex = 0;
    loading = false;
    _querySeq++;
  }

  /// 切换语言/布局/符号前把未上屏的拼音落到输入框，避免白打的拼音丢失
  void _flushComposition() {
    if (mode == 'zh' && composing.isNotEmpty) {
      if (candidates.isNotEmpty) {
        insertText(candidates.first);
      } else if (layout != 't9') {
        insertText(composing);
      }
    }
    _resetComposition();
  }

  Future<void> _query() async {
    final q = composing;
    final seq = ++_querySeq;
    if (q.isEmpty) {
      candidates = const [];
      loading = false;
      _notify();
      return;
    }
    loading = true;
    _notify();
    final isT9 = mode == 'zh' && layout == 't9';
    final res = isT9
        ? await ImeEngine.instance.queryT9(q)
        : await ImeEngine.instance.query(q);
    if (_disposed || seq != _querySeq) return;
    candidates = res;
    candidateIndex = 0;
    loading = false;
    _notify();
  }

  void insertText(String s) {
    final et = _target;
    if (et == null || !et.mounted) return;
    final ctrl = et.widget.controller;
    final val = ctrl.value;
    final text = val.text;
    var start = val.selection.isValid ? val.selection.start : text.length;
    var end = val.selection.isValid ? val.selection.end : text.length;
    if (start > text.length) start = text.length;
    if (end > text.length) end = text.length;
    if (end < start) {
      final tmp = start;
      start = end;
      end = tmp;
    }
    final newText = text.replaceRange(start, end, s);
    et.userUpdateTextEditingValue(
      TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: start + s.length),
      ),
      SelectionChangedCause.keyboard,
    );
  }

  void _deleteBackward() {
    final et = _target;
    if (et == null || !et.mounted) return;
    final ctrl = et.widget.controller;
    final val = ctrl.value;
    final text = val.text;
    final sel = val.selection;
    int start;
    int end;
    if (sel.isValid && !sel.isCollapsed) {
      start = sel.start;
      end = sel.end;
    } else {
      end = sel.isValid ? sel.start : text.length;
      if (end <= 0) return;
      start = end - 1;
      // 代理对（emoji 等）整体删除
      if (start > 0) {
        final cu = text.codeUnitAt(start);
        if (cu >= 0xDC00 && cu <= 0xDFFF) {
          final prev = text.codeUnitAt(start - 1);
          if (prev >= 0xD800 && prev <= 0xDBFF) start -= 1;
        }
      }
    }
    if (start < 0) start = 0;
    if (end > text.length) end = text.length;
    if (end <= start) return;
    final newText = text.replaceRange(start, end, '');
    et.userUpdateTextEditingValue(
      TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: start),
      ),
      SelectionChangedCause.keyboard,
    );
  }
}
