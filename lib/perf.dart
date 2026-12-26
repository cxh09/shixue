import 'package:flutter/services.dart';

/// 原生侧（Android）采集的性能数据
class PerfNativeStats {
  final int totalMem;
  final int availMem;
  final int appPss;
  final int javaHeap;
  final int nativeHeap;
  final int graphics;
  final double? cpuPercent;
  final double? appCpuPercent;
  final bool cpuEstimated;
  final double? gpuPercent;

  const PerfNativeStats({
    this.totalMem = 0,
    this.availMem = 0,
    this.appPss = 0,
    this.javaHeap = 0,
    this.nativeHeap = 0,
    this.graphics = 0,
    this.cpuPercent,
    this.appCpuPercent,
    this.cpuEstimated = false,
    this.gpuPercent,
  });

  static int _i(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static double? _d(Object? v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
  }

  factory PerfNativeStats.fromMap(Map<dynamic, dynamic> m) => PerfNativeStats(
    totalMem: _i(m['totalMem']),
    availMem: _i(m['availMem']),
    appPss: _i(m['appPss']),
    javaHeap: _i(m['javaHeap']),
    nativeHeap: _i(m['nativeHeap']),
    graphics: _i(m['graphics']),
    cpuPercent: _d(m['cpuPercent']),
    appCpuPercent: _d(m['appCpuPercent']),
    cpuEstimated: m['cpuEstimated'] == true,
    gpuPercent: _d(m['gpuPercent']),
  );
}

/// 一次采样生成的监控快照（FPS 由 Flutter 帧回调计算，其余来自原生与 WebView 探针）
class PerfSnapshot {
  final double fps;
  final double uiMs;
  final double rasterMs;
  final double? cpuPercent;
  final double? appCpuPercent;
  final bool cpuEstimated;
  final double? gpuPercent;
  final bool gpuEstimated;
  final int? totalMem;
  final int? usedMem;
  final int? appPss;

  /// 本应用内存（直接等于应用 PSS，不再减去不可靠的 WebView 估算值）
  final int? appBytes;
  final int? otherSystemBytes;
  final bool hasNative;

  const PerfSnapshot({
    this.fps = 0,
    this.uiMs = 0,
    this.rasterMs = 0,
    this.cpuPercent,
    this.appCpuPercent,
    this.cpuEstimated = false,
    this.gpuPercent,
    this.gpuEstimated = false,
    this.totalMem,
    this.usedMem,
    this.appPss,
    this.appBytes,
    this.otherSystemBytes,
    this.hasNative = false,
  });
}

/// 性能监控采样服务：合并 Android 原生内存/CPU/GPU 数据与 Flutter 侧 WebView 探针
class PerfService {
  static const MethodChannel _ch = MethodChannel('shixue/native');

  /// 测试注入：返回伪造的原生统计
  static Future<PerfNativeStats?> Function()? debugNativeStats;

  static Future<PerfSnapshot> sample({
    required double fps,
    required double uiMs,
    required double rasterMs,
  }) async {
    PerfNativeStats? n;
    try {
      final override = debugNativeStats;
      if (override != null) {
        n = await override();
      } else {
        final raw = await _ch.invokeMethod('perfStats');
        if (raw is Map) n = PerfNativeStats.fromMap(raw);
      }
    } catch (_) {
      n = null;
    }

    double? cpu = n?.cpuPercent;
    double? appCpu = n?.appCpuPercent;
    double? gpu = n?.gpuPercent;
    var gpuEstimated = false;
    if (gpu == null) {
      // 部分机型不开放 GPU sysfs 节点：用 Flutter 光栅耗时占帧间隔的比例近似渲染负载
      final frameMs = fps > 0 ? 1000.0 / fps : 0.0;
      if (frameMs > 0 && rasterMs > 0) {
        gpu = (rasterMs / frameMs * 100).clamp(0.0, 100.0).toDouble();
        gpuEstimated = true;
      }
    }

    int? total = n != null && n.totalMem > 0 ? n.totalMem : null;
    int? avail = n != null && n.totalMem > 0 ? n.availMem : null;
    int? used = (total != null && avail != null)
        ? (total - avail).clamp(0, total).toInt()
        : null;
    int? appPss = n != null && n.appPss > 0 ? n.appPss : null;
    int? otherSystemBytes;
    if (total != null && appPss != null && avail != null) {
      final usedByOthers = ((total - avail) - appPss).clamp(0, total).toInt();
      otherSystemBytes = usedByOthers;
    }

    return PerfSnapshot(
      fps: fps,
      uiMs: uiMs,
      rasterMs: rasterMs,
      cpuPercent: cpu?.clamp(0.0, 100.0).toDouble(),
      appCpuPercent: appCpu?.clamp(0.0, 100.0).toDouble(),
      cpuEstimated: n?.cpuEstimated ?? false,
      gpuPercent: gpu?.clamp(0.0, 100.0).toDouble(),
      gpuEstimated: gpuEstimated,
      totalMem: total,
      usedMem: used,
      appPss: appPss,
      appBytes: appPss,
      otherSystemBytes: otherSystemBytes,
      hasNative: n != null,
    );
  }
}

/// 字节数格式化为易读文本：如 1.82 GB / 368 MB / 12.3 MB
String formatBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
  final mb = bytes / (1024 * 1024);
  if (mb >= 100) return '${mb.toStringAsFixed(0)} MB';
  return '${mb.toStringAsFixed(1)} MB';
}
