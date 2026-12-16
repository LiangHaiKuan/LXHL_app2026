import 'dart:math' as math;

import '../data/models.dart';

/// 15 分钟时间格（图上的一个刻度点 / 表格的一行）。
class RssiBucket {
  const RssiBucket({
    required this.startMs,
    required this.endMs,
    required this.value,
    required this.count,
  });

  /// 时间格起止（毫秒）。格宽默认 15 分钟。
  final int startMs;
  final int endMs;

  /// 该格内最新一条 002 心跳的 4g_rssi；无心跳记 0（图上落到 0 线）。
  final int value;

  /// 该格内 002 心跳条数（0 表示断层）。
  final int count;

  bool get hasData => count > 0;
}

/// 一台设备近 [windowHours] 小时的 4G 信号整理结果。
class RssiHistoryResult {
  const RssiHistoryResult({
    required this.points,
    required this.buckets,
    required this.windowStartMs,
    required this.windowEndMs,
    required this.bucketMinutes,
  });

  /// 原始 002 心跳点（时间升序）。
  final List<RssiPoint> points;

  /// 按 15 分钟对齐的时间格（断层补 0）。
  final List<RssiBucket> buckets;

  final int windowStartMs;
  final int windowEndMs;
  final int bucketMinutes;

  bool get isEmpty => points.isEmpty;

  int get latestValue => points.isEmpty ? 0 : points.last.rssi;

  int get maxValue => points.isEmpty ? 0 : points.map((e) => e.rssi).reduce(math.max);

  int get minValue => points.isEmpty ? 0 : points.map((e) => e.rssi).reduce(math.min);
}

/// 把近 2 小时的 002 心跳点整理成「15 分钟一格」的时间轴。
///
/// 规则：
/// - 窗口 = [now - windowHours, now]；
/// - 时间格对齐到 15 分钟整点（如 08:00 / 08:15），最多 9 格（15 分钟对齐会多出一点边界）；
/// - 每格取格内最新一条 002 心跳的值，**没有心跳的格补 0**（中间断层显示 0 线）；
/// - 该设备上线不到 2 小时时，前面没数据的格同样补 0，有多少显示多少。
RssiHistoryResult buildRssiHistory(
  List<RssiPoint> points, {
  int windowHours = 2,
  int bucketMinutes = 15,
  DateTime? now,
}) {
  final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final startMs = nowMs - windowHours * 3600 * 1000;
  final step = bucketMinutes * 60 * 1000;
  final firstSlot = (startMs ~/ step) * step;
  final lastSlot = (nowMs ~/ step) * step;
  final count = (lastSlot - firstSlot) ~/ step + 1;

  final values = List<int?>.filled(count, null);
  final counts = List<int>.filled(count, 0);
  for (final p in points) {
    if (p.timeMs < startMs || p.timeMs > nowMs) continue;
    final idx = (p.timeMs - firstSlot) ~/ step;
    if (idx < 0 || idx >= count) continue;
    values[idx] = p.rssi;
    counts[idx]++;
  }

  final buckets = <RssiBucket>[
    for (var i = 0; i < count; i++)
      RssiBucket(
        startMs: firstSlot + i * step,
        endMs: firstSlot + (i + 1) * step,
        value: values[i] ?? 0,
        count: counts[i],
      ),
  ];

  return RssiHistoryResult(
    points: points,
    buckets: buckets,
    windowStartMs: startMs,
    windowEndMs: nowMs,
    bucketMinutes: bucketMinutes,
  );
}
