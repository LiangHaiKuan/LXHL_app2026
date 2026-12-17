import 'dart:math' as math;

import '../core/logger.dart';
import '../data/api_client.dart';
import '../data/models.dart';

/// 整批信号查询可选的时间范围（下拉框）。
class SignalWindowOption {
  const SignalWindowOption(this.hours, this.label, this.bucketMinutes);

  final int hours;
  final String label;

  /// 趋势图的时间格宽度（分钟）：1h→5m / 2h→10m / 5h→15m / 24h→60m。
  final int bucketMinutes;

  static const List<SignalWindowOption> defaults = [
    SignalWindowOption(1, '最近 1 小时', 5),
    SignalWindowOption(2, '最近 2 小时', 10),
    SignalWindowOption(5, '最近 5 小时', 15),
    SignalWindowOption(24, '最近 24 小时', 60),
  ];
}

/// 整批信号查询阶段。
enum BatchSignalPhase { idle, ledger, heartbeat, analyzing, done }

/// 进度快照。
class BatchSignalProgress {
  const BatchSignalProgress({
    required this.phase,
    required this.fraction,
    required this.message,
    this.imported = 0,
    this.matched = 0,
    this.pagesDone = 0,
    this.pagesTotal = 0,
    this.samples = 0,
    this.elapsed = Duration.zero,
  });

  final BatchSignalPhase phase;
  final double fraction;
  final String message;
  final int imported;
  final int matched;
  final int pagesDone;
  final int pagesTotal;
  final int samples;
  final Duration elapsed;
}

/// 设备落后程度。
enum OutlierLevel { severe, medium, normal }

/// 设备信号波动程度。
enum VolatilityLevel { high, medium, stable, insufficient }

extension OutlierLevelText on OutlierLevel {
  String get label => switch (this) {
        OutlierLevel.severe => '严重落后',
        OutlierLevel.medium => '中等落后',
        OutlierLevel.normal => '正常',
      };
}

extension VolatilityLevelText on VolatilityLevel {
  String get label => switch (this) {
        VolatilityLevel.high => '剧烈波动',
        VolatilityLevel.medium => '中等波动',
        VolatilityLevel.stable => '平稳',
        VolatilityLevel.insufficient => '数据不足',
      };
}

/// 一个时间格（图上一个点 / 表一行）的整批统计。
class SignalBucketStat {
  SignalBucketStat({
    required this.startMs,
    required this.endMs,
    this.avg,
    this.minValue,
    this.maxValue,
    this.std,
    this.deviceCount = 0,
    this.sampleCount = 0,
    this.syncRatio,
    this.coverage,
    this.avgDelta,
  });

  final int startMs;
  final int endMs;

  /// 该格内各设备（各取格内最新一条 002）的平均值；无数据为 null。
  double? avg;
  int? minValue;
  int? maxValue;

  /// 该格内设备之间的标准差（衡量整批是否整齐）。
  double? std;

  /// 该格内有 002 数据的设备数。
  int deviceCount;

  /// 该格内收到的 002 心跳条数。
  int sampleCount;

  /// 相邻两格「同向变化比例」：有变动的设备里，与整批平均同向的占比。
  double? syncRatio;

  /// 覆盖率 = deviceCount / 导入且台账匹配的设备数（抽样模式下为样本覆盖）。
  double? coverage;

  /// 平均信号较上一格的变化（档）。
  double? avgDelta;

  /// 该格备注（同步下降 / 同步改善 / 覆盖骤降 等）。
  String note = '';

  bool get hasData => deviceCount > 0 && avg != null;
}

/// 单台设备在整个窗口内的信号画像 + 判定。
class SignalDeviceStat {
  SignalDeviceStat({
    required this.sn,
    required this.matched,
    this.deviceId = 0,
    this.deviceNo = '',
    this.tenantId = 0,
    this.onlineNow = false,
    this.points = 0,
    this.activeBuckets = 0,
    this.mean,
    this.median,
    this.minValue,
    this.maxValue,
    this.latestValue,
    this.range,
    this.std,
    this.belowThresholdRatio = 0,
    this.largeJumps = 0,
    this.gapToBaseline,
    this.outlierLevel = OutlierLevel.normal,
    this.outlierReason = '',
    this.volatility = VolatilityLevel.insufficient,
    this.volatilityReason = '',
  });

  final String sn;
  final bool matched;
  final int deviceId;
  final String deviceNo;
  final int tenantId;

  /// 当前是否在线（台账 lastHeartbeatTime 在 5 分钟内）。
  final bool onlineNow;

  /// 窗口内有效 002 点数。
  final int points;

  /// 有数据的 5 分钟/10 分钟…格数（看心跳连续性）。
  final int activeBuckets;

  final double? mean;
  final double? median;
  final int? minValue;
  final int? maxValue;
  final int? latestValue;
  final double? range;
  final double? std;

  /// 低于合格线 23 的心跳占比（0~1）。
  final double belowThresholdRatio;

  /// 大跳变次数：相邻两条 002 间隔 ≤30 分钟且变化 ≥6 档。
  final int largeJumps;

  /// 设备中位数 − 整批设备中位数的中位数（负 = 比大货弱）。
  final double? gapToBaseline;

  final OutlierLevel outlierLevel;
  final String outlierReason;
  final VolatilityLevel volatility;
  final String volatilityReason;
}

/// 整批信号分析结果。
class BatchSignalResult {
  const BatchSignalResult({
    required this.windowHours,
    required this.bucketMinutes,
    required this.windowStartMs,
    required this.windowEndMs,
    required this.importedCount,
    required this.matchedCount,
    required this.onlyOnline,
    required this.filteredOfflineCount,
    required this.dataDeviceCount,
    required this.onlineNow,
    required this.buckets,
    required this.devices,
    required this.outliers,
    required this.volatileDevices,
    required this.batchMedian,
    required this.minValue,
    required this.minDevices,
    required this.syncAvg,
    required this.syncLabel,
    required this.networkVerdict,
    required this.networkLevel,
    required this.networkEvents,
    required this.sampled,
    required this.sampleRate,
    required this.totalRows,
    required this.totalPages,
    required this.fetchedPages,
    required this.samplePoints,
    required this.elapsed,
  });

  final int windowHours;
  final int bucketMinutes;
  final int windowStartMs;
  final int windowEndMs;

  final int importedCount;

  /// 台账里匹配到的设备数。
  final int matchedCount;

  /// 是否只统计在线设备（开关默认开）。
  final bool onlyOnline;

  /// 因离线/关机被过滤掉、不参与统计与显示的设备数。
  final int filteredOfflineCount;

  /// 窗口内至少有一条有效 002 的设备数。
  final int dataDeviceCount;

  /// 当前在线数（台账心跳 5 分钟内）。
  final int onlineNow;

  final List<SignalBucketStat> buckets;
  final List<SignalDeviceStat> devices;

  /// 落后设备（严重 + 中等），按严重优先排序。
  final List<SignalDeviceStat> outliers;

  /// 波动设备（剧烈 + 中等），按剧烈优先排序。
  final List<SignalDeviceStat> volatileDevices;

  /// 全批设备中位数的中位数（抗个别异常值的整批基准）。
  final double batchMedian;

  /// 窗口内最低读数及命中的设备。
  final int minValue;
  final List<SignalDeviceStat> minDevices;

  /// 相邻格同向比例均值 / 文字结论。
  final double syncAvg;
  final String syncLabel;

  /// 入网/基站压力侧面评估：良好 / 关注 / 风险 / 数据不足。
  final String networkVerdict;
  final String networkLevel;
  final List<String> networkEvents;

  /// 是否因数据量过大启用了抽样拉取。
  final bool sampled;

  /// 抽样的页数占比（0~1）。
  final double sampleRate;
  final int totalRows;
  final int totalPages;
  final int fetchedPages;
  final int samplePoints;
  final Duration elapsed;

  bool get isEmpty => dataDeviceCount <= 0;
}

// ---------------------------------------------------------------- 工具

String _pad2(int v) => v.toString().padLeft(2, '0');

/// 接口时间格式（`yyyy-MM-dd HH:mm:ss`，本机时区）。
String formatSignalApiTime(DateTime t) =>
    '${t.year}-${_pad2(t.month)}-${_pad2(t.day)} '
    '${_pad2(t.hour)}:${_pad2(t.minute)}:${_pad2(t.second)}';

/// 时间格在图上/表里的标签。
String signalBucketLabel(int ms, int bucketMinutes) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  if (bucketMinutes >= 60) {
    final hour = '${_pad2(t.hour)}:00';
    return t.hour == 0 ? '${t.month}/${t.day} $hour' : hour;
  }
  return '${_pad2(t.hour)}:${_pad2(t.minute)}';
}

double _medianOf(List<double> sorted) {
  if (sorted.isEmpty) return 0;
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

double _meanOf(List<double> values) {
  if (values.isEmpty) return 0;
  var sum = 0.0;
  for (final v in values) {
    sum += v;
  }
  return sum / values.length;
}

double _stdOf(List<double> values, double mean) {
  if (values.isEmpty) return 0;
  var sum = 0.0;
  for (final v in values) {
    final d = v - mean;
    sum += d * d;
  }
  return math.sqrt(sum / values.length);
}

String _fmt1(double? v) => v == null ? '—' : v.toStringAsFixed(1);

String _mmss(int ms, int bucketMinutes) => signalBucketLabel(ms, bucketMinutes);

// ---------------------------------------------------------------- 分析

/// 对整批样本做统计：趋势、落后设备、波动设备、入网/拥塞侧面评估。
///
/// 设计原则：
/// - **每格每台设备只算一次**（取该设备在该格内最新的 002），避免心跳密的设备刷权重；
/// - **整批基准用中位数**（设备中位数的中位数），个别异常值不拉偏基准；
/// - **落后 ≠ 波动**：落后看相对大货的差值 + 绝对值/合格线占比，波动看极差/标准差/大跳变；
/// - 所有阈值是经验值，页面会把判定原因写出来，方便人工复核。
BatchSignalResult analyzeBatchSignal({
  required List<String> importedSns,
  required Map<String, LedgerDeviceStatus> ledger,
  required List<HeartbeatSignalSample> samples,
  required int windowHours,
  int? bucketMinutes,
  DateTime? now,
  bool onlyOnline = true,
  bool sampled = false,
  double sampleRate = 1,
  int totalRows = 0,
  int totalPages = 0,
  int fetchedPages = 0,
  Duration elapsed = Duration.zero,
}) {
  final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final startMs = nowMs - windowHours * 3600 * 1000;
  final minutes = bucketMinutes ?? _defaultBucketMinutes(windowHours);
  const threshold = 23;

  final sns = <String>[];
  final snSet = <String>{};
  for (final raw in importedSns) {
    final sn = raw.trim();
    if (sn.isNotEmpty && snSet.add(sn)) sns.add(sn);
  }

  // 0. 在线判定（台账最近心跳 5 分钟内）与统计对象筛选。
  //    `onlyOnline=true` 时：关机/离线设备的信号按 0/缺失处理，混进平均值、中位数、
  //    落后设备与覆盖率会把整批统计带偏，所以整台设备直接不参与统计、也不在结果里显示；
  //    每个时间格本来就只算有 002 心跳的设备，关机时段不会补 0。
  bool isOnline(String sn) {
    final row = ledger[sn];
    final hbMs = row?.lastHeartbeatMs ?? 0;
    return row != null && hbMs > 0 && (nowMs - hbMs) <= 300 * 1000;
  }

  final allMatchedCount = sns.where((sn) => ledger.containsKey(sn)).length;
  final statSns = onlyOnline
      ? sns.where((sn) => ledger.containsKey(sn) && isOnline(sn)).toList()
      : sns;
  final statSet = statSns.toSet();
  final filteredOfflineCount = onlyOnline
      ? sns.where((sn) => ledger.containsKey(sn) && !isOnline(sn)).length
      : 0;

  // 1. 收集窗口内、属于统计对象的样本（同一设备同一时间戳去重）。
  final pointsBySn = <String, Map<int, int>>{};
  for (final s in samples) {
    if (!statSet.contains(s.sn)) continue;
    if (s.timeMs < startMs || s.timeMs > nowMs) continue;
    pointsBySn.putIfAbsent(s.sn, () => <int, int>{})[s.timeMs] = s.rssi;
  }

  // 2. 时间格（对齐到格宽整点，含当前格）。
  final step = minutes * 60 * 1000;
  final firstSlot = (startMs ~/ step) * step;
  final lastSlot = (nowMs ~/ step) * step;
  final bucketCount = math.max(1, (lastSlot - firstSlot) ~/ step + 1);
  final bucketStart = [for (var i = 0; i < bucketCount; i++) firstSlot + i * step];

  // 每格：sn -> 该格最新值。
  final bucketDevices = <Map<String, int>>[
    for (var i = 0; i < bucketCount; i++) <String, int>{},
  ];
  final bucketSampleCount = List<int>.filled(bucketCount, 0);
  for (final entry in pointsBySn.entries) {
    final times = entry.value.keys.toList()..sort();
    for (final t in times) {
      final idx = (t - firstSlot) ~/ step;
      if (idx < 0 || idx >= bucketCount) continue;
      bucketDevices[idx][entry.key] = entry.value[t]!;
      bucketSampleCount[idx]++;
    }
  }

  final matchedCount = allMatchedCount;
  final coverageBase = statSns.length;

  // 3. 逐格统计。
  final buckets = <SignalBucketStat>[];
  Map<String, int> prevMap = const {};
  double? prevAvg;
  for (var i = 0; i < bucketCount; i++) {
    final map = bucketDevices[i];
    final values = map.values.map((e) => e.toDouble()).toList();
    final b = SignalBucketStat(
      startMs: bucketStart[i],
      endMs: bucketStart[i] + step,
      deviceCount: values.length,
      sampleCount: bucketSampleCount[i],
    );
    if (values.isNotEmpty) {
      final avg = _meanOf(values);
      final sorted = List<double>.of(values)..sort();
      b.avg = avg;
      b.minValue = sorted.first.toInt();
      b.maxValue = sorted.last.toInt();
      b.std = _stdOf(values, avg);
      b.coverage = coverageBase <= 0 ? null : values.length / coverageBase;
    }
    if (prevAvg != null && b.avg != null) {
      b.avgDelta = b.avg! - prevAvg;
    }
    // 同向变化比例：只统计「本格 vs 上格都有数据且真的动了」的设备。
    if (prevMap.isNotEmpty && map.isNotEmpty && prevAvg != null && b.avg != null) {
      final meanDelta = b.avg! - prevAvg;
      if (meanDelta.abs() >= 0.5) {
        var moved = 0;
        var same = 0;
        for (final e in map.entries) {
          final old = prevMap[e.key];
          if (old == null) continue;
          final d = e.value - old;
          if (d == 0) continue;
          moved++;
          if ((d > 0 && meanDelta > 0) || (d < 0 && meanDelta < 0)) same++;
        }
        if (moved >= 3) b.syncRatio = same / moved;
      }
    }
    buckets.add(b);
    prevMap = map;
    prevAvg = b.avg;
  }

  // 4. 逐台设备统计。
  final devices = <SignalDeviceStat>[];
  final withData = <SignalDeviceStat>[];
  final deviceData = <String, SignalDeviceStat>{}; // 先记录中位数等，后面回填判定
  for (final sn in statSns) {
    final row = ledger[sn];
    final map = pointsBySn[sn];
    final times = map?.keys.toList() ?? <int>[];
    times.sort();
    final values = <double>[];
    for (final t in times) {
      values.add(map![t]!.toDouble());
    }
    final activeBuckets = bucketDevices
        .where((m) => m.containsKey(sn))
        .length;
    final hbMs = row?.lastHeartbeatMs ?? 0;
    final onlineNow = hbMs > 0 && (nowMs - hbMs) <= 300 * 1000;

    double? mean;
    double? median;
    int? minV;
    int? maxV;
    int? latest;
    double? range;
    double? std;
    var below = 0;
    var jumps = 0;
    if (values.isNotEmpty) {
      mean = _meanOf(values);
      final sorted = List<double>.of(values)..sort();
      median = _medianOf(sorted);
      final minI = sorted.first.toInt();
      final maxI = sorted.last.toInt();
      minV = minI;
      maxV = maxI;
      latest = map![times.last];
      range = (maxI - minI).toDouble();
      std = _stdOf(values, mean);
      for (final v in values) {
        if (v < threshold) below++;
      }
      for (var i = 1; i < times.length; i++) {
        final gap = times[i] - times[i - 1];
        if (gap <= 0 || gap > 30 * 60 * 1000) continue;
        final d = (map[times[i]]! - map[times[i - 1]]!).abs();
        if (d >= 6) jumps++;
      }
    }
    final volReasons = <String>[];
    VolatilityLevel vol = VolatilityLevel.insufficient;
    if (values.length >= 2) {
      final high = (range != null && range >= 12) ||
          jumps >= 3 ||
          (values.length >= 4 && (std ?? 0) >= 4.0);
      final medium = (range != null && range >= 7) ||
          jumps >= 2 ||
          (values.length >= 4 && (std ?? 0) >= 2.8);
      vol = high
          ? VolatilityLevel.high
          : medium
              ? VolatilityLevel.medium
              : VolatilityLevel.stable;
      if (range != null && range >= 7) {
        volReasons.add('极差 ${range.toStringAsFixed(0)} 档（$minV~$maxV）');
      }
      if (jumps >= 2) volReasons.add('大跳变 $jumps 次（相邻 ≥6 档）');
      if (values.length >= 4 && (std ?? 0) >= 2.8) {
        volReasons.add('标准差 ${std!.toStringAsFixed(1)} 档');
      }
    }
    final stat = SignalDeviceStat(
      sn: sn,
      matched: row != null,
      deviceId: row?.deviceId ?? 0,
      deviceNo: row?.deviceNo ?? '',
      tenantId: row?.tenantId ?? 0,
      onlineNow: onlineNow,
      points: values.length,
      activeBuckets: activeBuckets,
      mean: mean,
      median: median,
      minValue: minV,
      maxValue: maxV,
      latestValue: latest,
      range: range,
      std: std,
      belowThresholdRatio: values.isEmpty ? 0 : below / values.length,
      largeJumps: jumps,
      volatility: vol,
      volatilityReason: volReasons.join('；'),
    );
    devices.add(stat);
    deviceData[sn] = stat;
    if (values.isNotEmpty) withData.add(stat);
  }

  // 5. 整批基准（中位数的中位数）+ 活跃格中位数。
  final allMedians = withData.map((d) => d.median!).toList()..sort();
  final batchMedian = withData.isEmpty ? 0.0 : _medianOf(allMedians);
  final allActive = withData.map((d) => d.activeBuckets.toDouble()).toList()
    ..sort();
  final medianActive =
      withData.isEmpty ? 0.0 : _medianOf(allActive).round();

  final outliers = <SignalDeviceStat>[];
  for (final d in devices) {
    if (d.points == 0) {
      final updated = _withOutlier(
        d,
        OutlierLevel.severe,
        d.matched
            ? '窗口内没有 002 心跳（离线/未上报）'
            : '台账未查到该 SM 码，窗口内也没有 002 心跳',
      );
      deviceData[d.sn] = updated;
      outliers.add(updated);
      continue;
    }
    final median = d.median!;
    final gap = median - batchMedian;
    final gapD = double.parse(gap.toStringAsFixed(2));
    final belowPct = (d.belowThresholdRatio * 100).round();
    final severeReasons = <String>[];
    final mediumReasons = <String>[];
    if (gap <= -6) {
      severeReasons.add('中位数比整批低 ${(-gap).toStringAsFixed(1)} 档');
    } else if (gap <= -3) {
      mediumReasons.add('中位数比整批低 ${(-gap).toStringAsFixed(1)} 档');
    }
    if (median <= 16) {
      severeReasons.add('中位数仅 ${median.toStringAsFixed(1)}（≤16，严重偏弱）');
    } else if (median < 20 && d.belowThresholdRatio >= 0.7) {
      severeReasons.add('中位数 ${median.toStringAsFixed(1)}，$belowPct% 低于 23');
    } else if (median < threshold && batchMedian >= threshold) {
      mediumReasons.add('中位数 ${median.toStringAsFixed(1)} 低于合格线 23');
    }
    if (d.belowThresholdRatio >= 0.8 && median >= 20 && median < threshold) {
      mediumReasons.add('$belowPct% 心跳低于 23');
    }
    // 心跳连续性（只在数据够多时判断，避免抽样/刚上线设备误伤）：
    // 覆盖低只能说明「掉线/上报少」，不代表信号弱，所以最多判中等，原因写清楚。
    if (medianActive >= 4 &&
        d.activeBuckets <= medianActive * 0.4 &&
        d.activeBuckets <= medianActive - 2) {
      mediumReasons.add(
        '心跳只覆盖 ${d.activeBuckets}/$bucketCount 格（整批中位 $medianActive 格，疑似掉线/上报少）',
      );
    }
    final level = severeReasons.isNotEmpty
        ? OutlierLevel.severe
        : mediumReasons.isNotEmpty
            ? OutlierLevel.medium
            : OutlierLevel.normal;
    final reasons = [...severeReasons, ...mediumReasons];
    final updated = _withOutlier(
      d,
      level,
      reasons.isEmpty ? '' : reasons.join('；'),
      gapToBaseline: gapD,
    );
    deviceData[d.sn] = updated;
    if (level != OutlierLevel.normal) outliers.add(updated);
  }
  // 用回填后的对象重建 devices（保证界面/CSV 的落后判定一致）。
  final finalDevices = [
    for (final d in devices) deviceData[d.sn] ?? d,
  ];
  outliers.sort((a, b) {
    if (a.outlierLevel != b.outlierLevel) {
      return a.outlierLevel == OutlierLevel.severe ? -1 : 1;
    }
    final ga = a.gapToBaseline ?? -999;
    final gb = b.gapToBaseline ?? -999;
    final c = ga.compareTo(gb);
    return c != 0 ? c : a.sn.compareTo(b.sn);
  });

  final volatileDevices = finalDevices
      .where((d) =>
          d.volatility == VolatilityLevel.high ||
          d.volatility == VolatilityLevel.medium)
      .toList()
    ..sort((a, b) {
      if (a.volatility != b.volatility) {
        return a.volatility == VolatilityLevel.high ? -1 : 1;
      }
      final ra = a.range ?? 0;
      final rb = b.range ?? 0;
      final c = rb.compareTo(ra);
      return c != 0 ? c : a.sn.compareTo(b.sn);
    });

  // 6. 最低读数与命中设备。
  var minValue = 0;
  var hasMin = false;
  for (final d in withData) {
    final m = d.minValue;
    if (m == null) continue;
    if (!hasMin || m < minValue) {
      minValue = m;
      hasMin = true;
    }
  }
  final minDevices = hasMin
      ? withData.where((d) => d.minValue == minValue).toList()
    : <SignalDeviceStat>[];

  // 7. 同步性结论。
  final syncValues = <double>[];
  for (final b in buckets) {
    if (b.syncRatio == null) continue;
    if ((b.avgDelta?.abs() ?? 0) < 0.5) continue;
    syncValues.add(b.syncRatio!);
  }
  final syncAvg = syncValues.isEmpty ? 0.0 : _meanOf(syncValues);
  final syncLabel = syncValues.isEmpty
      ? '整批信号基本平稳（没有明显同步变化）'
      : syncAvg >= 0.75
          ? '同步性高（多数设备同涨同跌）'
          : syncAvg >= 0.55
              ? '部分同步（部分时段同向变化）'
              : '各自波动（设备变化方向不一致）';

  // 8. 入网/基站压力侧面评估（只看设备侧症状）。
  final networkEvents = <String>[];
  var level = 'good';
  final activeBucketsWithData = buckets.where((b) => b.hasData).toList();
  // 相邻格覆盖率相对骤降 + 同步恶化。
  for (var i = 0; i < buckets.length; i++) {
    final b = buckets[i];
    final prev = i > 0 ? buckets[i - 1] : null;
    if (b.hasData && prev != null && prev.hasData) {
      final c = b.coverage ?? 0;
      final pc = prev.coverage ?? 0;
      if (pc > 0 && prev.deviceCount >= 3 && c <= pc * 0.7) {
        final dropPct = ((1 - c / pc) * 100).round();
        b.note = '${b.note.isEmpty ? '' : '${b.note}、'}覆盖骤降 -$dropPct%';
        networkEvents.add(
          '${_mmss(b.startMs, minutes)} 格：有信号设备从 ${prev.deviceCount} 台降到 '
          '${b.deviceCount} 台（覆盖 ${(pc * 100).round()}%→${(c * 100).round()}%，'
          '相对下降 $dropPct%）',
        );
        if (c <= pc * 0.6) {
          level = 'risk';
        } else if (level == 'good') {
          level = 'watch';
        }
      }
    }
    if (b.hasData &&
        b.avgDelta != null &&
        b.avgDelta! <= -3 &&
        b.syncRatio != null &&
        b.syncRatio! >= 0.7) {
      final syncPct = (b.syncRatio! * 100).round();
      b.note = '${b.note.isEmpty ? '' : '${b.note}、'}同步下降';
      networkEvents.add(
        '${_mmss(b.startMs, minutes)} 格：整批平均信号 '
        '${b.avgDelta!.toStringAsFixed(1)} 档，$syncPct% 设备同向下降（同步恶化）',
      );
      if (b.avgDelta! <= -5) {
        level = 'risk';
      } else if (level == 'good') {
        level = 'watch';
      }
    } else if (b.hasData &&
        b.avgDelta != null &&
        b.avgDelta! >= 3 &&
        b.syncRatio != null &&
        b.syncRatio! >= 0.7) {
      final syncPct = (b.syncRatio! * 100).round();
      b.note = '${b.note.isEmpty ? '' : '${b.note}、'}同步改善';
      networkEvents.add(
        '${_mmss(b.startMs, minutes)} 格：整批平均信号 +'
        '${b.avgDelta!.toStringAsFixed(1)} 档，$syncPct% 设备同向回升',
      );
    }
  }
  if (activeBucketsWithData.isEmpty) {
    level = 'unknown';
  }
  final networkVerdict = switch (level) {
    'risk' => '风险：疑似群体掉线 / 同步恶化（可能网络或基站拥塞）',
    'watch' => '关注：出现覆盖率下降或整批信号同步回落',
    'unknown' => '数据不足：窗口内没有取到 002 心跳',
    _ => '良好：整批信号与在线覆盖基本稳定',
  };

  return BatchSignalResult(
    windowHours: windowHours,
    bucketMinutes: minutes,
    windowStartMs: startMs,
    windowEndMs: nowMs,
    importedCount: sns.length,
    matchedCount: matchedCount,
    onlyOnline: onlyOnline,
    filteredOfflineCount: filteredOfflineCount,
    dataDeviceCount: withData.length,
    onlineNow: finalDevices.where((d) => d.onlineNow).length,
    buckets: buckets,
    devices: finalDevices,
    outliers: outliers,
    volatileDevices: volatileDevices,
    batchMedian: double.parse(batchMedian.toStringAsFixed(2)),
    minValue: hasMin ? minValue : 0,
    minDevices: minDevices,
    syncAvg: syncAvg,
    syncLabel: syncLabel,
    networkVerdict: networkVerdict,
    networkLevel: level,
    networkEvents: networkEvents,
    sampled: sampled,
    sampleRate: sampleRate.clamp(0.0, 1.0).toDouble(),
    totalRows: totalRows,
    totalPages: totalPages,
    fetchedPages: fetchedPages,
    samplePoints: samples.length,
    elapsed: elapsed,
  );
}

SignalDeviceStat _withOutlier(
  SignalDeviceStat d,
  OutlierLevel level,
  String reason, {
  double? gapToBaseline,
}) {
  return SignalDeviceStat(
    sn: d.sn,
    matched: d.matched,
    deviceId: d.deviceId,
    deviceNo: d.deviceNo,
    tenantId: d.tenantId,
    onlineNow: d.onlineNow,
    points: d.points,
    activeBuckets: d.activeBuckets,
    mean: d.mean,
    median: d.median,
    minValue: d.minValue,
    maxValue: d.maxValue,
    latestValue: d.latestValue,
    range: d.range,
    std: d.std,
    belowThresholdRatio: d.belowThresholdRatio,
    largeJumps: d.largeJumps,
    gapToBaseline: gapToBaseline ?? d.gapToBaseline,
    outlierLevel: level,
    outlierReason: reason,
    volatility: d.volatility,
    volatilityReason: d.volatilityReason,
  );
}

int _defaultBucketMinutes(int hours) {
  for (final o in SignalWindowOption.defaults) {
    if (o.hours == hours) return o.bucketMinutes;
  }
  return 15;
}

/// 单台设备在界面/CSV 里的文字摘要。
String signalDeviceSummary(SignalDeviceStat d) {
  if (d.points == 0) return '无数据';
  return '点数 ${d.points}，中位 ${_fmt1(d.median)}，最低 ${d.minValue}，'
      '最新 ${d.latestValue}，极差 ${d.range?.toStringAsFixed(0) ?? '—'}';
}

// ---------------------------------------------------------------- 执行器

/// 整批信号查询执行器：台账匹配 → 租户级按时间窗口批量拉心跳 → 统计分析。
///
/// 为什么不是逐台查心跳：1 万台逐台查至少 1 万次请求，2~3 分钟做不完且易被风控。
/// 心跳日志接口不带 `sn` 时返回**整租户**心跳且支持 `beginTime/endTime`，
/// 所以按页拉（200 条/页、4 并发、每页间隔 25ms）即可一次拿全批；
/// 数据量过大时（超过 [maxHeartbeatPages] 页）自动等间隔抽样页，保证 2~3 分钟内返回。
class BatchSignalRunner {
  BatchSignalRunner({
    required this.api,
    this.onProgress,
    this.onLog,
  });

  final ApiClient api;
  final void Function(BatchSignalProgress progress)? onProgress;
  final void Function(String message)? onLog;

  /// 平台限制每页最大 200 条。
  static const int ledgerPageSize = 200;
  static const int heartbeatPageSize = 200;

  /// 台账读取并发（与控制台一致，4 并发 + 30ms 间隔）。
  static const int ledgerConcurrency = 4;

  /// 心跳拉取并发：实测服务端吞吐约 3.4 页/秒，4 并发已经打满，加到 8 也没更快。
  static const int heartbeatConcurrency = 4;

  /// 每页请求后的间隔（毫秒），避免瞬时打满网关。
  static const int heartbeatGapMs = 25;

  /// 单次查询最多拉取的页数（200 条/页 → 12 万条），超过则等间隔抽样页。
  /// 实测约 3.4 页/秒，600 页约 3 分钟内完成。
  static const int maxHeartbeatPages = 600;

  /// 在线判定窗口：最近 5 分钟内有心跳。
  static const int onlineWindowSeconds = 300;

  bool _canceled = false;
  bool get canceled => _canceled;

  void cancel() {
    _canceled = true;
  }

  void _log(String message) {
    AppLogger.instance.info('整批信号查询：$message');
    onLog?.call(message);
  }

  Future<BatchSignalResult> run(
    List<String> rawSns, {
    required SignalWindowOption option,
    bool onlyOnline = true,
  }) async {
    final timer = Stopwatch()..start();
    final sns = <String>[];
    final snSet = <String>{};
    for (final raw in rawSns) {
      final sn = raw.trim();
      if (sn.isNotEmpty && snSet.add(sn)) sns.add(sn);
    }
    if (sns.isEmpty) {
      throw const ApiException('请先导入 Excel / CSV 并确认已识别到 SM 码');
    }

    void emit(
      BatchSignalPhase phase,
      double fraction,
      String message, {
      int matched = 0,
      int pagesDone = 0,
      int pagesTotal = 0,
      int samples = 0,
    }) {
      onProgress?.call(BatchSignalProgress(
        phase: phase,
        fraction: fraction.clamp(0.0, 1.0).toDouble(),
        message: message,
        imported: sns.length,
        matched: matched,
        pagesDone: pagesDone,
        pagesTotal: pagesTotal,
        samples: samples,
        elapsed: timer.elapsed,
      ));
    }

    // 1. 租户列表（台账按租户隔离）。
    var tenantIds = <int>[];
    try {
      tenantIds = await api.listTenantIds();
    } catch (e) {
      _log('读取租户列表失败，改用首台设备所属租户：$e');
    }
    if (tenantIds.isEmpty) {
      try {
        final first = await api.queryDevice(sns.first);
        tenantIds = [first.tenantId];
      } catch (_) {
        tenantIds = [1];
      }
    }

    // 2. 批量读台账（按 200 条/页，4 并发 + 30ms 间隔）。
    final found = <String, LedgerDeviceStatus>{};
    var ledgerPagesDone = 0;
    var ledgerPagesTotal = 0;

    void collect(Iterable<LedgerDeviceStatus> rows) {
      for (final row in rows) {
        if (row.deviceId <= 0 || !snSet.contains(row.sn)) continue;
        final old = found[row.sn];
        if (old == null || row.lastHeartbeatMs > old.lastHeartbeatMs) {
          found[row.sn] = row;
        }
      }
    }

    void emitLedger([String? custom]) {
      final p = ledgerPagesTotal <= 0
          ? 0.0
          : 0.08 * (ledgerPagesDone / ledgerPagesTotal);
      emit(
        BatchSignalPhase.ledger,
        p,
        custom ??
            '正在批量读取设备台账（$ledgerPagesDone/$ledgerPagesTotal 页，每页 $ledgerPageSize 台）…',
        matched: found.length,
      );
    }

    final firstPages = <int, LedgerDeviceStatusPage>{};
    for (final tenantId in tenantIds) {
      if (_canceled) throw const ApiException('已手动停止查询');
      try {
        final page = await api.fetchLedgerPage(
          tenantId: tenantId,
          pageNo: 1,
          pageSize: ledgerPageSize,
        );
        firstPages[tenantId] = page;
        collect(page.rows);
        ledgerPagesTotal += math.max(
          1,
          (page.total + ledgerPageSize - 1) ~/ ledgerPageSize,
        );
      } catch (e) {
        ledgerPagesTotal += 1;
        _log('租户 $tenantId 台账第 1 页读取失败：$e');
      }
      ledgerPagesDone++;
      emitLedger();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    if (firstPages.isEmpty) {
      throw const ApiException('读取设备台账失败：请检查网络或平台登录状态');
    }

    final extraLedger = <MapEntry<int, int>>[];
    for (final entry in firstPages.entries) {
      final totalPages = math.max(
        1,
        (entry.value.total + ledgerPageSize - 1) ~/ ledgerPageSize,
      );
      for (var pageNo = 2; pageNo <= totalPages; pageNo++) {
        extraLedger.add(MapEntry(entry.key, pageNo));
      }
    }
    if (extraLedger.isNotEmpty && !_canceled) {
      var cursor = 0;
      Future<void> worker() async {
        while (true) {
          if (_canceled) return;
          final index = cursor++;
          if (index >= extraLedger.length) return;
          final task = extraLedger[index];
          try {
            final page = await api.fetchLedgerPage(
              tenantId: task.key,
              pageNo: task.value,
              pageSize: ledgerPageSize,
            );
            collect(page.rows);
          } catch (e) {
            _log('租户 ${task.key} 台账第 ${task.value} 页读取失败：$e');
          }
          ledgerPagesDone++;
          emitLedger();
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      }

      final workers = math.min(ledgerConcurrency, extraLedger.length);
      await Future.wait(List.generate(workers, (_) => worker()));
    }
    if (_canceled) throw const ApiException('已手动停止查询');

    // 3. 时间窗口（服务端按 `yyyy-MM-dd HH:mm:ss` 过滤，结束时间多给 1 分钟防时钟差）。
    final now = DateTime.now();
    final begin = now.subtract(Duration(hours: option.hours));
    final beginTime = formatSignalApiTime(begin);
    final endTime = formatSignalApiTime(now.add(const Duration(minutes: 1)));

    // 心跳要查哪些租户：优先只查匹配到设备的租户；一个都没匹配到就查全部租户。
    final hbTenantSet = <int>{};
    for (final row in found.values) {
      if (row.tenantId > 0) hbTenantSet.add(row.tenantId);
    }
    final hbTenants = hbTenantSet.isEmpty ? tenantIds : hbTenantSet.toList();

    // 4. 先读每租户第 1 页，拿 total 规划分页 / 抽样。
    final samples = <HeartbeatSignalSample>[];
    final tenantTotalPages = <int, int>{};
    final tenantFirstDone = <int>{};
    var totalRows = 0;
    var totalPagesAll = 0;
    for (final tenantId in hbTenants) {
      if (_canceled) throw const ApiException('已手动停止查询');
      try {
        final page = await api.fetchHeartbeatWindowPage(
          tenantId: tenantId,
          beginTime: beginTime,
          endTime: endTime,
          pageNo: 1,
          pageSize: heartbeatPageSize,
        );
        totalRows += page.total;
        final pages = math.max(1, (page.total + heartbeatPageSize - 1) ~/ heartbeatPageSize);
        tenantTotalPages[tenantId] = pages;
        tenantFirstDone.add(tenantId);
        totalPagesAll += pages;
        for (final s in page.samples) {
          if (snSet.contains(s.sn)) samples.add(s);
        }
      } catch (e) {
        _log('租户 $tenantId 心跳第 1 页读取失败：$e');
      }
      await Future<void>.delayed(const Duration(milliseconds: heartbeatGapMs));
    }

    // 规划要拉的页：全量 or 等间隔抽样。
    final sampled = totalPagesAll > maxHeartbeatPages;
    final tasks = <MapEntry<int, int>>[]; // tenantId -> pageNo
    if (!sampled) {
      for (final entry in tenantTotalPages.entries) {
        for (var pg = 2; pg <= entry.value; pg++) {
          tasks.add(MapEntry(entry.key, pg));
        }
      }
    } else {
      for (final entry in tenantTotalPages.entries) {
        final tPages = entry.value;
        if (tPages <= 1) continue;
        final share = math.max(
          1,
          (tPages * maxHeartbeatPages / totalPagesAll).floor(),
        );
        final stride = math.max(1, (tPages / share).ceil());
        for (var pg = 1 + stride; pg <= tPages; pg += stride) {
          tasks.add(MapEntry(entry.key, pg));
        }
      }
    }
    final plannedPages = tenantFirstDone.length + tasks.length;
    var pagesDone = tenantFirstDone.length;
    final rate =
        totalPagesAll <= 0 ? 1.0 : (plannedPages / totalPagesAll).clamp(0.0, 1.0);
    final ratePct = (rate * 100).toStringAsFixed(rate >= 0.1 ? 0 : 1);

    void emitHeartbeat([String? custom]) {
      final frac =
          0.08 + 0.86 * (plannedPages <= 0 ? 1.0 : pagesDone / plannedPages);
      emit(
        BatchSignalPhase.heartbeat,
        frac,
        custom ??
            (sampled
                ? '数据量较大，抽样拉取心跳（$pagesDone/$plannedPages 页，全量 $totalPagesAll 页约 $ratePct%），已取 ${samples.length} 条 002…'
                : '正在批量拉取心跳（$pagesDone/$plannedPages 页，每页 $heartbeatPageSize 条），已取 ${samples.length} 条 002…'),
        matched: found.length,
        pagesDone: pagesDone,
        pagesTotal: plannedPages,
        samples: samples.length,
      );
    }

    if (!_canceled && plannedPages > 1) {
      emitHeartbeat(
        sampled
            ? '数据量较大：全量 $totalPagesAll 页（$totalRows 条），改为等间隔抽样 $plannedPages 页（约 $ratePct%）…'
            : '开始拉取心跳：共 $plannedPages 页（$totalRows 条记录，每页 $heartbeatPageSize 条）…',
      );
      var cursor = 0;
      var failedPages = 0;
      Future<void> worker() async {
        while (true) {
          if (_canceled) return;
          final index = cursor++;
          if (index >= tasks.length) return;
          final task = tasks[index];
          try {
            final page = await api.fetchHeartbeatWindowPage(
              tenantId: task.key,
              beginTime: beginTime,
              endTime: endTime,
              pageNo: task.value,
              pageSize: heartbeatPageSize,
            );
            for (final s in page.samples) {
              if (snSet.contains(s.sn)) samples.add(s);
            }
          } catch (e) {
            failedPages++;
            _log('租户 ${task.key} 心跳第 ${task.value} 页读取失败：$e');
          }
          pagesDone++;
          emitHeartbeat();
          await Future<void>.delayed(const Duration(milliseconds: heartbeatGapMs));
        }
      }

      final workers = math.min(heartbeatConcurrency, tasks.length);
      await Future.wait(List.generate(workers, (_) => worker()));
      if (failedPages > 0) {
        _log('心跳拉取有 $failedPages/${tasks.length} 页失败，按已取到的数据继续分析');
      }
    }
    if (_canceled) throw const ApiException('已手动停止查询');

    emit(
      BatchSignalPhase.analyzing,
      0.95,
      '正在统计整批信号（${samples.length} 条 002 样本，${sns.length} 个 SM 码）…',
      matched: found.length,
      pagesDone: pagesDone,
      pagesTotal: plannedPages,
      samples: samples.length,
    );

    final result = analyzeBatchSignal(
      importedSns: sns,
      ledger: found,
      samples: samples,
      windowHours: option.hours,
      bucketMinutes: option.bucketMinutes,
      now: now,
      onlyOnline: onlyOnline,
      sampled: sampled,
      sampleRate: rate,
      totalRows: totalRows,
      totalPages: totalPagesAll,
      fetchedPages: pagesDone,
      elapsed: timer.elapsed,
    );

    final summary = '完成：导入 ${sns.length} 个 SM 码，台账匹配 ${found.length} 台'
        '${onlyOnline ? '（已过滤离线/关机 ${result.filteredOfflineCount} 台）' : ''}，'
        '窗口内有 002 心跳 ${result.dataDeviceCount} 台，样本 ${samples.length} 条；'
        '整批中位数 ${result.batchMedian.toStringAsFixed(1)}，'
        '落后设备 ${result.outliers.length} 台，波动设备 ${result.volatileDevices.length} 台；'
        '耗时 ${(timer.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} 秒'
        '${sampled ? '（抽样约 $ratePct%）' : ''}';
    emit(
      BatchSignalPhase.done,
      1,
      summary,
      matched: found.length,
      pagesDone: pagesDone,
      pagesTotal: plannedPages,
      samples: samples.length,
    );
    _log(summary);
    return result;
  }
}

/// 整批信号分析导出 CSV 的列定义（逐设备一行，含落后/波动判定与原因）。
class BatchSignalCsv {
  const BatchSignalCsv._();

  static List<List<dynamic>> rows(BatchSignalResult r) {
    final list = List<SignalDeviceStat>.of(r.devices)
      ..sort((a, b) {
        final la = a.outlierLevel.index;
        final lb = b.outlierLevel.index;
        if (la != lb) return la.compareTo(lb);
        return a.sn.compareTo(b.sn);
      });
    return [
      [
        '序号',
        'SM码',
        '设备编号',
        '租户',
        '设备ID',
        '在线',
        '落后等级',
        '落后原因',
        '波动等级',
        '波动原因',
        '002点数',
        '中位数',
        '均值',
        '最低',
        '最新',
        '极差',
        '标准差',
        '大跳变次数',
        '低于23占比%',
        '心跳覆盖格数',
        '有数据格数总数',
        '时间窗(小时)',
        '时间格(分钟)',
        '抽样',
      ],
      for (var i = 0; i < list.length; i++) _row(i, list[i], r),
    ];
  }

  static List<dynamic> _row(int i, SignalDeviceStat d, BatchSignalResult r) => [
        i + 1,
        d.sn,
        d.deviceNo,
        d.tenantId,
        d.deviceId,
        d.onlineNow ? '在线' : '离线',
        d.outlierLevel.label,
        d.outlierReason,
        d.volatility.label,
        d.volatilityReason,
        d.points,
        d.median == null ? '' : double.parse(d.median!.toStringAsFixed(2)),
        d.mean == null ? '' : double.parse(d.mean!.toStringAsFixed(2)),
        d.minValue ?? '',
        d.latestValue ?? '',
        d.range?.toStringAsFixed(0) ?? '',
        d.std == null ? '' : double.parse(d.std!.toStringAsFixed(2)),
        d.largeJumps,
        (d.belowThresholdRatio * 100).round(),
        d.activeBuckets,
        r.buckets.length,
        r.windowHours,
        r.bucketMinutes,
        r.sampled ? '是(约${(r.sampleRate * 100).round()}%)' : '否',
      ];
}
