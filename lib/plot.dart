import 'dart:convert';
import 'safe_log.dart';
import 'dart:math' as math;

import 'package:math_expressions/math_expressions.dart';

/* ============================================================
 * AI 可编程函数图像规范（PlotSpec）
 *
 * AI 在答疑回复末尾输出：
 *   [PLOT]{"latex":"y=x^{2}-2x-3","curves":[{"expr":"x^2-2*x-3"}], ...}[/PLOT]
 * 客户端用 math_expressions 解析/求值，CustomPaint + CustomPainter 原生绘制坐标系与曲线，
 * flutter_math_fork 排版公式。旧版本存档的 'quad' / 'cubic' 仍然兼容。
 * ============================================================ */

/// 一条函数曲线：原始表达式 + 可用标签 + 编译后的 math_expressions AST
class PlotCurve {
  final String expr;
  final String label;
  final String normalized;
  final Expression? _ast;

  // 复用求值上下文与小部件，全屏拖动时每帧上百次采样可显著减少对象分配
  ContextModel? _ctx;
  Variable? _xVar;

  PlotCurve(this.expr, {this.label = 'y'})
      : normalized = normalizePlotExpression(expr),
        _ast = _compileExpression(normalizePlotExpression(expr));

  bool get valid => _ast != null;

  /// 在 x 处求值；越界/无定义/非有限值返回 null（绘制时自动断开）
  double? eval(double x) {
    final ast = _ast;
    if (ast == null) return null;
    try {
      final cm = _ctx ??= ContextModel();
      final vx = _xVar ??= Variable('x');
      cm.bindVariable(vx, Number(x));
      final v = RealEvaluator(cm, true).evaluate(ast);
      if (v.isFinite) return v.toDouble();
      return null;
    } catch (_) {
      return null;
    }
  }

  static Expression? _compileExpression(String s) {
    if (s.isEmpty) return null;
    try {
      return GrammarParser().parse(s);
    } catch (_) {
      return null;
    }
  }
}

/// 图像上的关键点（零点、顶点、交点、极值点等）
class PlotMark {
  final double x, y;
  final String label;
  const PlotMark(this.x, this.y, [this.label = '']);
}

/// 函数图像完整描述：视口范围、曲线、标注、标题/LaTeX、坐标轴名称
class PlotSpec {
  final List<PlotCurve> curves;
  final List<PlotMark> marks;
  final double xmin, xmax, ymin, ymax;
  final String info; // 纯文本说明（无障碍/兜底）
  final String latex; // LaTeX 公式（flutter_math_fork 排版）
  final String xlabel, ylabel;
  final String? legacyKind;

  const PlotSpec({
    required this.curves,
    required this.marks,
    required this.xmin,
    required this.xmax,
    required this.ymin,
    required this.ymax,
    required this.info,
    required this.latex,
    this.xlabel = 'x',
    this.ylabel = 'y',
    this.legacyKind,
  });

  PlotCurve? get first => curves.isEmpty ? null : curves.first;

  /// 兼容旧接口：第一个曲线的函数求值
  double? eval(double x) => first?.eval(x);

  Map<String, dynamic> toJson() => {
        'title': info,
        'latex': latex,
        'curves': [
          for (final c in curves) {'expr': c.expr, 'label': c.label},
        ],
        'xmin': xmin,
        'xmax': xmax,
        'ymin': ymin,
        'ymax': ymax,
        'xlabel': xlabel,
        'ylabel': ylabel,
        'marks': [
          for (final m in marks) {'x': m.x, 'y': m.y, 'label': m.label},
        ],
      };

  /// 持久化到 ChatMsg.plot 的字符串：旧版存档保持 'quad'/'cubic'，新版存紧凑 JSON
  String toStorageString() {
    if (legacyKind != null) return legacyKind!;
    return jsonEncode(toJson());
  }

  /// 旧版存档 / 内置示例图像
  static final Map<String, PlotSpec> _legacy = {
    'quad': _buildLegacy(
      kind: 'quad',
      info: 'y = x² − 2x − 3',
      latex: r'y = x^{2} - 2x - 3',
      expr: 'x^2 - 2*x - 3',
      xmin: -2,
      xmax: 4,
      ymin: -5.2,
      ymax: 5.4,
      marks: const [
        PlotMark(-1, 0, '−1'),
        PlotMark(3, 0, '3'),
        PlotMark(1, -4, ''),
      ],
    ),
    'cubic': _buildLegacy(
      kind: 'cubic',
      info: 'y = x³ − 3x²',
      latex: r'y = x^{3} - 3x^{2}',
      expr: 'x^3 - 3*x^2',
      xmin: -1.2,
      xmax: 3.5,
      ymin: -5.8,
      ymax: 5.8,
      marks: const [
        PlotMark(0, 0, 'O'),
        PlotMark(3, 0, '3'),
        PlotMark(2, -4, ''),
      ],
    ),
  };

  static PlotSpec _buildLegacy({
    required String kind,
    required String info,
    required String latex,
    required String expr,
    required double xmin,
    required double xmax,
    required double ymin,
    required double ymax,
    required List<PlotMark> marks,
  }) {
    return PlotSpec(
      curves: [PlotCurve(expr, label: 'y')],
      marks: marks,
      xmin: xmin,
      xmax: xmax,
      ymin: ymin,
      ymax: ymax,
      info: info,
      latex: latex,
      legacyKind: kind,
    );
  }

  static PlotSpec? legacy(String kind) => _legacy[kind.toLowerCase()];

  /// 解析 ChatMsg.plot / AI 输出；无法解析返回 null
  static PlotSpec? tryParse(String? raw) {
    if (raw == null) return null;
    final t = raw.trim();
    if (t.isEmpty) return null;
    final key = t.toLowerCase();
    if (_legacy.containsKey(key)) return _legacy[key];
    // 允许直接传入 [PLOT]...[/PLOT] 或裸 JSON
    final tagged = RegExp(r'\[PLOT\]([\s\S]*?)\[/PLOT\]', caseSensitive: false)
        .firstMatch(t);
    var jsonText = tagged?.group(1)?.trim() ?? t;
    // 容错：AI 偶尔把 JSON 包在 Markdown 代码块里
    if (jsonText.startsWith('```')) {
      jsonText = jsonText
          .replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '')
          .replaceFirst(RegExp(r'\s*```\s*$'), '')
          .trim();
    }
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is Map) {
        return _fromJson(decoded.cast<String, dynamic>());
      }
    } catch (e) { logIgnored(e); }
    return null;
  }

  /// 从 AI 回复中提取 [PLOT]...[/PLOT] 或旧版 [PLOT:quad] 并生成 PlotSpec
  static PlotSpec? extractFromReply(String reply) {
    final block = RegExp(r'\[PLOT\]\s*([\s\S]*?)\s*\[/PLOT\]',
            caseSensitive: false)
        .firstMatch(reply);
    if (block != null) {
      final spec = tryParse(block.group(1)!.trim());
      if (spec != null) return spec;
    }
    final legacyTag = RegExp(r'\[PLOT:\s*([A-Za-z0-9_-]+)\s*\]',
            caseSensitive: false)
        .firstMatch(reply);
    if (legacyTag != null) {
      return tryParse(legacyTag.group(1));
    }
    return null;
  }

  /// 去除文本中的绘图标记（流式输出时也调用，未闭合的 [PLOT... 一并截断）
  static String stripTags(String text) {
    var s = text
        .replaceAll(
            RegExp(r'\[PLOT\][\s\S]*?\[/PLOT\]', caseSensitive: false), '')
        .replaceAll(
            RegExp(r'\[PLOT:\s*[A-Za-z0-9_-]+\s*\]', caseSensitive: false),
            '');
    // 流式过程中 JSON 尚未输出完：隐藏从 [PLOT 开始到结尾的片段
    final idx = s.toUpperCase().lastIndexOf('[PLOT');
    if (idx >= 0) {
      s = s.substring(0, idx);
    }
    return s.trim();
  }

  static PlotSpec? _fromJson(Map<String, dynamic> j) {
    final curves = <PlotCurve>[];

    void addCurve(dynamic item) {
      if (item == null) return;
      if (item is String) {
        final c = PlotCurve(item, label: 'y');
        if (c.valid) curves.add(c);
      } else if (item is Map) {
        final m = item.cast<String, dynamic>();
        final raw = m['expr'] ??
            m['expression'] ??
            m['formula'] ??
            m['function'] ??
            m['fn'] ??
            m['y'];
        if (raw == null) return;
        final label = (m['label'] ?? 'y').toString();
        final c = PlotCurve(raw.toString(), label: label);
        if (c.valid) curves.add(c);
      }
    }

    for (final key in const ['curves', 'functions', 'lines', 'expressions']) {
      final list = j[key];
      if (list is List) {
        for (final item in list) {
          addCurve(item);
        }
      } else if (list != null) {
        addCurve(list);
      }
    }
    if (curves.isEmpty) {
      addCurve(j['expr'] ??
          j['expression'] ??
          j['formula'] ??
          j['function'] ??
          j['fn'] ??
          j['y']);
    }
    if (curves.isEmpty) return null;
    // 最多 3 条曲线，防止渲染过载
    final activeCurves = curves.take(3).toList();

    double? numOf(dynamic v) {
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v.trim());
      return null;
    }

    var xmin = numOf(j['xmin'] ?? j['xMin'] ?? j['minX']);
    var xmax = numOf(j['xmax'] ?? j['xMax'] ?? j['maxX']);
    if (xmin == null && xmax == null) {
      xmin = -5;
      xmax = 5;
    } else if (xmin == null) {
      xmin = xmax! - 10;
    } else if (xmax == null) {
      xmax = xmin + 10;
    }
    if (!xmin.isFinite || !xmax.isFinite) {
      xmin = -5;
      xmax = 5;
    }
    if (xmax <= xmin) {
      final mid = (xmin + xmax) / 2;
      xmin = mid - 5;
      xmax = mid + 5;
    }
    if (xmax - xmin > 2000) {
      final mid = (xmin + xmax) / 2;
      xmin = mid - 1000;
      xmax = mid + 1000;
    }

    var ymin = numOf(j['ymin'] ?? j['yMin'] ?? j['minY']);
    var ymax = numOf(j['ymax'] ?? j['yMax'] ?? j['maxY']);
    if (ymin == null ||
        ymax == null ||
        !ymin.isFinite ||
        !ymax.isFinite ||
        ymax <= ymin) {
      final r = _autoYRange(activeCurves, xmin, xmax);
      ymin = r.$1;
      ymax = r.$2;
    }

    // 关键点
    final marks = <PlotMark>[];
    final rawMarks = j['marks'] ?? j['points'] ?? j['dots'];
    if (rawMarks is List) {
      for (final item in rawMarks) {
        if (marks.length >= 12) break;
        double? mx, my;
        var label = '';
        if (item is Map) {
          mx = numOf(item['x']);
          my = numOf(item['y'] ?? item['value']);
          label = (item['label'] ?? item['name'] ?? '').toString();
        } else if (item is List && item.length >= 2) {
          mx = numOf(item[0]);
          my = numOf(item[1]);
          if (item.length > 2) label = item[2].toString();
        }
        if (mx == null || my == null || !mx.isFinite || !my.isFinite) continue;
        if (mx < xmin || mx > xmax) continue;
        marks.add(PlotMark(mx, my, label));
      }
    }

    final xlabel = (j['xlabel'] ?? j['xLabel'] ?? 'x').toString();
    final ylabel = (j['ylabel'] ?? j['yLabel'] ?? 'y').toString();
    var latex = (j['latex'] ?? j['tex'] ?? j['latexFormula'] ?? '').toString().trim();
    if (latex.startsWith(r'$')) latex = latex.replaceAll(r'$', '').trim();
    if (latex.isEmpty) {
      final c = activeCurves.first;
      latex = '${c.label.isEmpty ? 'y' : c.label} = ${_exprToLatex(c.normalized)}';
    }
    var info = (j['title'] ?? j['caption'] ?? '').toString().trim();
    if (info.isEmpty) {
      final c = activeCurves.first;
      info = '${c.label.isEmpty ? 'y' : c.label} = ${_prettyExpr(c.normalized)}';
    }
    return PlotSpec(
      curves: activeCurves,
      marks: marks,
      xmin: xmin,
      xmax: xmax,
      ymin: ymin,
      ymax: ymax,
      info: info,
      latex: latex,
      xlabel: xlabel,
      ylabel: ylabel,
    );
  }

  /// 未显式给 ymin/ymax 时，按曲线在定义域内的取值自动确定视口
  static (double, double) _autoYRange(
      List<PlotCurve> curves, double xmin, double xmax) {
    var lo = double.infinity;
    var hi = double.negativeInfinity;
    const steps = 240;
    for (final c in curves) {
      for (var i = 0; i <= steps; i++) {
        final x = xmin + (xmax - xmin) * i / steps;
        final y = c.eval(x);
        if (y == null || y.abs() > 1e6) continue;
        if (y < lo) lo = y;
        if (y > hi) hi = y;
      }
    }
    if (!lo.isFinite || !hi.isFinite) return (-10, 10);
    if (hi - lo < 1e-9) {
      final pad = math.max(hi.abs() * 0.25, 1.0);
      return (lo - pad, hi + pad);
    }
    // 尽量把 x 轴 (y=0) 纳入视口，方便观察零点
    if (lo > 0 && lo < (hi - lo) * 1.2) lo = 0;
    if (hi < 0 && -hi < (hi - lo) * 1.2) hi = 0;
    final pad = (hi - lo) * 0.1;
    final outLo = lo - pad;
    final outHi = hi + pad;
    if (outHi > outLo) return (outLo, outHi);
    return (lo - 1, hi + 1);
  }
}

/// 把 AI/用户写的数学表达式规范化为 math_expressions 可解析的语法：
/// 支持 Unicode 负号/上标/×÷、LaTeX 花括号指数、隐式乘法（2x、3x²、(x+1)(x-3)）
String normalizePlotExpression(String raw) {
  var s = raw.trim();
  // 去掉 "y =" / "f(x) =" 前缀
  s = s.replaceFirst(
      RegExp(r'^\s*(?:y|f\s*\(\s*x\s*\))\s*=\s*', caseSensitive: false), '');
  s = s
      .replaceAll('−', '-')
      .replaceAll('–', '-')
      .replaceAll('—', '-')
      .replaceAll('－', '-')
      .replaceAll('＋', '+')
      .replaceAll('×', '*')
      .replaceAll('·', '*')
      .replaceAll('÷', '/')
      .replaceAll('π', 'pi')
      .replaceAll('∞', 'Infinity');
  // Unicode 上标：x² / x³ → x^2 / x^3
  const sup = {
    '⁰': '0',
    '¹': '1',
    '²': '2',
    '³': '3',
    '⁴': '4',
    '⁵': '5',
    '⁶': '6',
    '⁷': '7',
    '⁸': '8',
    '⁹': '9',
    '⁻': '-',
  };
  s = s.replaceAllMapped(
      RegExp(r'[⁰¹²³⁴⁵⁶⁷⁸⁹⁻]+'),
      (m) => '^${m.group(0)!.split('').map((c) => sup[c] ?? c).join()}');
  // LaTeX 指数 x^{2} → x^(2)
  s = s.replaceAllMapped(RegExp(r'\^\{([^{}]+)\}'), (m) => '^(${m.group(1)})');
  s = s.replaceAll('{', '(').replaceAll('}', ')').replaceAll(r'\cdot', '*');
  s = s.replaceAll(RegExp(r'\s+'), '');
  // 隐式乘法：2x、3(x+1)、2sin(x)
  s = s.replaceAllMapped(RegExp(r'(\d)(?=[a-zA-Z(])'), (m) => '${m.group(1)}*');
  // )( 、)x 、)2
  s = s.replaceAllMapped(RegExp(r'\)(?=[a-zA-Z0-9(])'), (m) => ')*');
  // 变量/括号与函数名调用：x(x+1) → x*(x+1)，sin( 保持不变
  const funcs = {
    'sin', 'cos', 'tan', 'asin', 'acos', 'atan', 'sinh', 'cosh', 'tanh',
    'sqrt', 'abs', 'log', 'ln', 'exp', 'floor', 'ceil', 'sgn', 'min', 'max',
  };
  s = s.replaceAllMapped(RegExp(r'([a-zA-Z]+)\('), (m) {
    final word = m.group(1)!;
    if (funcs.contains(word)) return '$word(';
    return '$word*(';
  });
  // 常见常数/函数小写归一化
  s = s.replaceAll('PI', 'pi').replaceAll('Sqrt', 'sqrt');
  return s;
}

String _prettyExpr(String s) {
  return s
      .replaceAll('^2', '²')
      .replaceAll('^3', '³')
      .replaceAll('*', '')
      .replaceAll('-', '−');
}

String _exprToLatex(String s) {
  var out = s.replaceAll('*', '');
  out = out.replaceAllMapped(RegExp(r'\^(\d+)'), (m) => '^{${m.group(1)}}');
  out = out.replaceAllMapped(
      RegExp(r'\^(\([^)]*\))'), (m) => '^{${m.group(1)!.substring(1, m.group(1)!.length - 1)}}');
  out = out.replaceAllMapped(
      RegExp(r'sqrt\(([^()]*)\)'), (m) => '\\sqrt{${m.group(1)}}');
  out = out.replaceAllMapped(
      RegExp(r'abs\(([^()]*)\)'), (m) => '\\left|${m.group(1)}\\right|');
  // 简单函数 → LaTeX 命令
  for (final fn in const ['sin', 'cos', 'tan', 'ln', 'log']) {
    out = out.replaceAll('$fn(', '\\$fn(');
  }
  return out;
}
