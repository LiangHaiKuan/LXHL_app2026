import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/batch_signal.dart';

/// 整批平均信号趋势图：一个点 = 一个时间格（1h→5min / 2h→10min / 5h→15min / 24h→60min）。
///
/// - 蓝色折线 = 该格内所有有数据设备的平均 4g_rssi（每台设备取格内最新 002）；
/// - 浅蓝竖条 = 该格设备最低~最高范围；
/// - 红色虚线 = 合格线 23；无数据的格断开折线并标「无」。
/// 固定每格像素宽、左右滑动查看。
class BatchSignalChart extends StatelessWidget {
  const BatchSignalChart({
    super.key,
    required this.buckets,
    required this.bucketMinutes,
    this.slotWidth = 64,
    this.height = 244,
  });

  final List<SignalBucketStat> buckets;
  final int bucketMinutes;
  final double slotWidth;
  final double height;

  double get _minWidth =>
      _BatchSignalChartPainter.leftPad +
      _BatchSignalChartPainter.rightPad +
      math.max(buckets.length - 1, 1) * slotWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(constraints.maxWidth, _minWidth);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            height: height,
            child: CustomPaint(
              painter: _BatchSignalChartPainter(
                buckets: buckets,
                bucketMinutes: bucketMinutes,
                slotWidth: slotWidth,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BatchSignalChartPainter extends CustomPainter {
  _BatchSignalChartPainter({
    required this.buckets,
    required this.bucketMinutes,
    required this.slotWidth,
  });

  final List<SignalBucketStat> buckets;
  final int bucketMinutes;
  final double slotWidth;

  static const double leftPad = 30;
  static const double rightPad = 18;
  static const double topPad = 26;
  static const double bottomPad = 34;
  static const double _maxValue = 31;

  static const _axisText = TextStyle(fontSize: 10, color: Color(0xFF607D8B));
  static const _valueText = TextStyle(
    fontSize: 9.5,
    fontWeight: FontWeight.w600,
    color: Color(0xFF1565C0),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final plotLeft = leftPad;
    final plotRight = size.width - rightPad;
    final plotTop = topPad;
    final plotBottom = size.height - bottomPad;
    final plotW = plotRight - plotLeft;
    final plotH = plotBottom - plotTop;
    if (buckets.isEmpty || plotW <= 0 || plotH <= 0) return;

    double yOf(double v) =>
        plotBottom - (v.clamp(0, 31).toDouble() / _maxValue) * plotH;
    double xCenter(int i) =>
        plotLeft +
        math.max(plotRight - plotLeft, (buckets.length - 1) * slotWidth) / 2 +
            (i - (buckets.length - 1) / 2) * slotWidth;

    final gridPaint = Paint()
      ..color = const Color(0xFFD9E2EC)
      ..strokeWidth = 1;

    for (final v in const [0, 10, 20, 31]) {
      final y = yOf(v.toDouble());
      canvas.drawLine(Offset(plotLeft, y), Offset(plotRight, y), gridPaint);
      _drawText(canvas, '$v', Offset(plotLeft - 6, y - 6), _axisText,
          align: TextAlign.right);
    }

    // 合格线 23
    final ty = yOf(23);
    _drawDashLine(
      canvas,
      Offset(plotLeft, ty),
      Offset(plotRight, ty),
      Paint()
        ..color = const Color(0xFFE57373)
        ..strokeWidth = 1,
    );
    _drawText(
      canvas,
      '合格线 23',
      Offset(plotRight, ty - 14),
      const TextStyle(fontSize: 9, color: Color(0xFFE57373)),
      align: TextAlign.right,
    );

    final vGrid = Paint()
      ..color = const Color(0xFFEEF2F6)
      ..strokeWidth = 1;
    for (var i = 0; i < buckets.length; i++) {
      final x = xCenter(i);
      canvas.drawLine(Offset(x, plotTop), Offset(x, plotBottom), vGrid);
      _drawText(
        canvas,
        signalBucketLabel(buckets[i].startMs, bucketMinutes),
        Offset(x, plotBottom + 6),
        _axisText,
        align: TextAlign.center,
      );
    }

    final bandPaint = Paint()..color = const Color(0xFF90CAF9).withValues(alpha: 0.35);
    for (var i = 0; i < buckets.length; i++) {
      final b = buckets[i];
      if (!b.hasData || b.minValue == null || b.maxValue == null) continue;
      final x = xCenter(i);
      final yTop = yOf(b.maxValue!.toDouble());
      final yBottom = yOf(b.minValue!.toDouble());
      final rect = Rect.fromLTRB(x - 5, yTop, x + 5, math.max(yBottom, yTop + 1));
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(2)),
        bandPaint,
      );
    }

    // 折线：遇到空数据格断开。
    final linePaint = Paint()
      ..color = const Color(0xFF1E88E5)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final linePath = Path();
    var penDown = false;
    for (var i = 0; i < buckets.length; i++) {
      final b = buckets[i];
      if (!b.hasData || b.avg == null) {
        penDown = false;
        continue;
      }
      final x = xCenter(i);
      final y = yOf(b.avg!);
      if (!penDown) {
        linePath.moveTo(x, y);
        penDown = true;
      } else {
        linePath.lineTo(x, y);
      }
    }
    canvas.drawPath(linePath, linePaint);

    final dotPaint = Paint()..color = const Color(0xFF1E88E5);
    final dotRing = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final emptyDot = Paint()..color = const Color(0xFFB0BEC5);
    for (var i = 0; i < buckets.length; i++) {
      final b = buckets[i];
      final x = xCenter(i);
      if (!b.hasData || b.avg == null) {
        canvas.drawCircle(Offset(x, yOf(0)), 3, emptyDot);
        _drawText(
          canvas,
          '无',
          Offset(x, plotBottom - 16),
          const TextStyle(fontSize: 9, color: Color(0xFF90A4AE)),
          align: TextAlign.center,
        );
        continue;
      }
      final center = Offset(x, yOf(b.avg!));
      canvas.drawCircle(center, 4, dotPaint);
      canvas.drawCircle(center, 4, dotRing);
      var labelY = center.dy - 18;
      if (labelY < plotTop - 12) labelY = center.dy + 6;
      _drawText(
        canvas,
        b.avg!.toStringAsFixed(1),
        Offset(x, labelY),
        _valueText,
        align: TextAlign.center,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BatchSignalChartPainter oldDelegate) =>
      oldDelegate.buckets != buckets ||
      oldDelegate.bucketMinutes != bucketMinutes;
}

/// 整批在线覆盖率折线图（0~100%）：每格 = 有 002 数据的设备 / 台账匹配设备。
///
/// 只看**相对变化**：某一格突然明显掉下去，通常意味着集中掉线/未上报；
/// 抽样模式下绝对值偏低是抽样造成的，掉幅仍然可看。
class BatchCoverageChart extends StatelessWidget {
  const BatchCoverageChart({
    super.key,
    required this.buckets,
    required this.bucketMinutes,
    this.slotWidth = 64,
    this.height = 160,
  });

  final List<SignalBucketStat> buckets;
  final int bucketMinutes;
  final double slotWidth;
  final double height;

  double get _minWidth =>
      _BatchCoveragePainter.leftPad +
      _BatchCoveragePainter.rightPad +
      math.max(buckets.length - 1, 1) * slotWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(constraints.maxWidth, _minWidth);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            height: height,
            child: CustomPaint(
              painter: _BatchCoveragePainter(
                buckets: buckets,
                bucketMinutes: bucketMinutes,
                slotWidth: slotWidth,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BatchCoveragePainter extends CustomPainter {
  _BatchCoveragePainter({
    required this.buckets,
    required this.bucketMinutes,
    required this.slotWidth,
  });

  final List<SignalBucketStat> buckets;
  final int bucketMinutes;
  final double slotWidth;

  static const double leftPad = 38;
  static const double rightPad = 18;
  static const double topPad = 18;
  static const double bottomPad = 30;

  static const _axisText = TextStyle(fontSize: 10, color: Color(0xFF607D8B));
  static const _valueText = TextStyle(
    fontSize: 9.5,
    fontWeight: FontWeight.w600,
    color: Color(0xFF00695C),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final plotLeft = leftPad;
    final plotRight = size.width - rightPad;
    final plotTop = topPad;
    final plotBottom = size.height - bottomPad;
    final plotH = plotBottom - plotTop;
    if (buckets.isEmpty || plotH <= 0) return;

    double yOf(double v) => plotBottom - v.clamp(0.0, 1.0) * plotH;
    double xCenter(int i) =>
        plotLeft +
        math.max(plotRight - plotLeft, (buckets.length - 1) * slotWidth) / 2 +
            (i - (buckets.length - 1) / 2) * slotWidth;

    final gridPaint = Paint()
      ..color = const Color(0xFFD9E2EC)
      ..strokeWidth = 1;
    for (final pct in const [0, 50, 100]) {
      final y = yOf(pct / 100);
      canvas.drawLine(Offset(plotLeft, y), Offset(plotRight, y), gridPaint);
      _drawText(canvas, '$pct%', Offset(plotLeft - 6, y - 6), _axisText,
          align: TextAlign.right);
    }

    final vGrid = Paint()
      ..color = const Color(0xFFEEF2F6)
      ..strokeWidth = 1;
    for (var i = 0; i < buckets.length; i++) {
      final x = xCenter(i);
      canvas.drawLine(Offset(x, plotTop), Offset(x, plotBottom), vGrid);
      _drawText(
        canvas,
        signalBucketLabel(buckets[i].startMs, bucketMinutes),
        Offset(x, plotBottom + 6),
        _axisText,
        align: TextAlign.center,
      );
    }

    final linePath = Path();
    var penDown = false;
    final dotPaint = Paint()..color = const Color(0xFF00897B);
    for (var i = 0; i < buckets.length; i++) {
      final b = buckets[i];
      final cov = b.hasData ? b.coverage : null;
      final x = xCenter(i);
      if (cov == null) {
        penDown = false;
        _drawText(
          canvas,
          '无',
          Offset(x, plotBottom - 14),
          const TextStyle(fontSize: 9, color: Color(0xFF90A4AE)),
          align: TextAlign.center,
        );
        continue;
      }
      final y = yOf(cov);
      if (!penDown) {
        linePath.moveTo(x, y);
        penDown = true;
      } else {
        linePath.lineTo(x, y);
      }
      canvas.drawCircle(Offset(x, y), 3.5, dotPaint);
      var labelY = y - 16;
      if (labelY < plotTop - 8) labelY = y + 5;
      _drawText(
        canvas,
        '${(cov * 100).round()}%',
        Offset(x, labelY),
        _valueText,
        align: TextAlign.center,
      );
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..color = const Color(0xFF00897B)
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _BatchCoveragePainter oldDelegate) =>
      oldDelegate.buckets != buckets ||
      oldDelegate.bucketMinutes != bucketMinutes;
}

// ---------------------------------------------------------------- 表格公共

const _headStyle = TextStyle(
  fontSize: 11.5,
  fontWeight: FontWeight.bold,
  color: Colors.black87,
);
const _cellStyle = TextStyle(fontSize: 11.5, color: Colors.black87);

class _HeadCell extends StatelessWidget {
  const _HeadCell(this.label, this.width);
  final String label;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Text(label, style: _headStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell(this.width, this.child);
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: child,
      ),
    );
  }
}

class _TableShell extends StatelessWidget {
  const _TableShell({
    required this.totalWidth,
    required this.header,
    required this.headerWidths,
    required this.rows,
    required this.rowHeight,
    this.emptyText = '暂无数据',
  });

  final double totalWidth;
  final List<String> header;
  final List<TableCellData> headerWidths;
  final List<Widget> rows;
  final double rowHeight;
  final String emptyText;

  static const int _maxVisibleRows = 8;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return Text(
        emptyText,
        style: const TextStyle(fontSize: 12, color: Colors.grey),
      );
    }
    const headerHeight = 34.0;
    final visible = math.min(rows.length, _maxVisibleRows);
    final height = headerHeight + visible * rowHeight + 2;
    // header 参数在构建行时用于列宽（见各表 build）；这里只用它生成标题行。
    return Container(
      height: height,
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(6),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: totalWidth,
          height: height,
          child: Column(
            children: [
              Container(
                height: headerHeight,
                color: const Color(0xFFE8EEF7),
                child: Row(
                  children: header
                      .asMap()
                      .entries
                      .map((e) => _HeadCell(e.value, headerWidths[e.key].width))
                      .toList(),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemExtent: rowHeight,
                  itemCount: rows.length,
                  itemBuilder: (context, index) => rows[index],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 仅用于携带表头列宽的占位类型。
class TableCellData {
  const TableCellData(this.width);
  final double width;
}

// ---------------------------------------------------------------- 时间格表

/// 整批趋势数据表：时间格 / 平均 / 最低 / 最高 / 标准差 / 参与设备 /
/// 002心跳 / 覆盖 / 同向比 / 较上格 / 备注。
class BatchBucketTable extends StatelessWidget {
  const BatchBucketTable({
    super.key,
    required this.buckets,
    required this.bucketMinutes,
  });

  final List<SignalBucketStat> buckets;
  final int bucketMinutes;

  static const double _wTime = 76;
  static const double _wAvg = 52;
  static const double _wMin = 44;
  static const double _wMax = 44;
  static const double _wStd = 50;
  static const double _wDev = 60;
  static const double _wSamples = 58;
  static const double _wCov = 52;
  static const double _wSync = 52;
  static const double _wDelta = 56;
  static const double _wNote = 150;
  static const double totalWidth = _wTime +
      _wAvg +
      _wMin +
      _wMax +
      _wStd +
      _wDev +
      _wSamples +
      _wCov +
      _wSync +
      _wDelta +
      _wNote;

  @override
  Widget build(BuildContext context) {
    const widths = [
      _wTime,
      _wAvg,
      _wMin,
      _wMax,
      _wStd,
      _wDev,
      _wSamples,
      _wCov,
      _wSync,
      _wDelta,
      _wNote,
    ];
    const header = [
      '时间格',
      '平均',
      '最低',
      '最高',
      '标准差',
      '参与设备',
      '002心跳',
      '覆盖',
      '同向比',
      '较上格',
      '备注',
    ];
    final rows = <Widget>[];
    for (var i = 0; i < buckets.length; i++) {
      final b = buckets[i];
      final delta = b.avgDelta;
      final String deltaText = delta == null
          ? '—'
          : delta > 0
              ? '+${delta.toStringAsFixed(1)}'
              : delta.toStringAsFixed(1);
      final Color deltaColor = delta == null || delta.abs() < 0.05
          ? Colors.grey.shade700
          : delta > 0
              ? const Color(0xFF2E7D32)
              : const Color(0xFFC62828);
      rows.add(
        Container(
          decoration: BoxDecoration(
            color: b.hasData ? null : const Color(0xFFF5F7FA),
            border: Border(
              bottom: BorderSide(color: Colors.grey.shade200, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              _Cell(
                _wTime,
                Text(signalBucketLabel(b.startMs, bucketMinutes),
                    style: _cellStyle),
              ),
              _Cell(
                _wAvg,
                Text(
                  b.avg?.toStringAsFixed(1) ?? '—',
                  style: _cellStyle.copyWith(
                    fontWeight: b.hasData ? FontWeight.w600 : FontWeight.normal,
                    color: b.hasData ? Colors.black87 : Colors.grey,
                  ),
                ),
              ),
              _Cell(_wMin, Text(b.minValue?.toString() ?? '—', style: _cellStyle)),
              _Cell(_wMax, Text(b.maxValue?.toString() ?? '—', style: _cellStyle)),
              _Cell(
                _wStd,
                Text(b.std?.toStringAsFixed(1) ?? '—', style: _cellStyle),
              ),
              _Cell(_wDev, Text('${b.deviceCount}', style: _cellStyle)),
              _Cell(_wSamples, Text('${b.sampleCount}', style: _cellStyle)),
              _Cell(
                _wCov,
                Text(
                  b.coverage == null ? '—' : '${(b.coverage! * 100).round()}%',
                  style: _cellStyle,
                ),
              ),
              _Cell(
                _wSync,
                Text(
                  b.syncRatio == null
                      ? '—'
                      : '${(b.syncRatio! * 100).round()}%',
                  style: _cellStyle,
                ),
              ),
              _Cell(
                _wDelta,
                Text('$deltaText',
                    style: _cellStyle.copyWith(
                      color: deltaColor,
                      fontWeight: FontWeight.w600,
                    )),
              ),
              _Cell(
                _wNote,
                Text(
                  b.note.isEmpty ? '' : b.note,
                  style: _cellStyle.copyWith(
                    color: const Color(0xFFC62828),
                    fontSize: 11,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return _TableShell(
      totalWidth: totalWidth,
      header: header,
      headerWidths: [for (final w in widths) TableCellData(w)],
      rows: rows,
      rowHeight: 38,
      emptyText: '暂无时间格数据',
    );
  }
}

// ---------------------------------------------------------------- 落后设备表

/// 落后/最低设备表：等级 / SM码 / 设备编号 / 点数 / 中位数 / 均值 / 最低 /
/// 最新 / 与整批差 / 低于23 / 心跳格 / 原因。
class BatchOutlierTable extends StatelessWidget {
  const BatchOutlierTable({
    super.key,
    required this.devices,
    required this.bucketCount,
  });

  final List<SignalDeviceStat> devices;
  final int bucketCount;

  static const double _wLevel = 74;
  static const double _wSn = 156;
  static const double _wDevNo = 68;
  static const double _wPoints = 44;
  static const double _wMedian = 52;
  static const double _wMean = 50;
  static const double _wMin = 42;
  static const double _wLatest = 42;
  static const double _wGap = 68;
  static const double _wBelow = 58;
  static const double _wBuckets = 58;
  static const double _wReason = 250;
  static const double totalWidth = _wLevel +
      _wSn +
      _wDevNo +
      _wPoints +
      _wMedian +
      _wMean +
      _wMin +
      _wLatest +
      _wGap +
      _wBelow +
      _wBuckets +
      _wReason;

  @override
  Widget build(BuildContext context) {
    const widths = [
      _wLevel,
      _wSn,
      _wDevNo,
      _wPoints,
      _wMedian,
      _wMean,
      _wMin,
      _wLatest,
      _wGap,
      _wBelow,
      _wBuckets,
      _wReason,
    ];
    const header = [
      '等级',
      'SM码',
      '设备编号',
      '点数',
      '中位数',
      '均值',
      '最低',
      '最新',
      '与整批差',
      '低于23',
      '心跳格',
      '原因',
    ];
    final rows = <Widget>[];
    for (final d in devices) {
      final severe = d.outlierLevel == OutlierLevel.severe;
      final Color color =
          severe ? const Color(0xFFC62828) : const Color(0xFFEF6C00);
      final gap = d.gapToBaseline;
      final String gapText = gap == null
          ? '—'
          : gap > 0
              ? '+${gap.toStringAsFixed(1)}'
              : gap.toStringAsFixed(1);
      final hasData = d.points > 0;
      rows.add(
        Container(
          decoration: BoxDecoration(
            color: severe
                ? const Color(0xFFFFF5F5)
                : const Color(0xFFFFF8E1).withValues(alpha: 0.6),
            border: Border(
              bottom: BorderSide(color: Colors.grey.shade200, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              _Cell(
                _wLevel,
                Text(
                  d.outlierLevel.label,
                  style: _cellStyle.copyWith(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _Cell(
                _wSn,
                Text(d.sn, style: _cellStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              _Cell(
                _wDevNo,
                Text(d.deviceNo.isEmpty ? '—' : d.deviceNo,
                    style: _cellStyle, maxLines: 1),
              ),
              _Cell(_wPoints, Text('${d.points}', style: _cellStyle)),
              _Cell(
                _wMedian,
                Text(d.median?.toStringAsFixed(1) ?? '—', style: _cellStyle),
              ),
              _Cell(
                _wMean,
                Text(d.mean?.toStringAsFixed(1) ?? '—', style: _cellStyle),
              ),
              _Cell(_wMin, Text(d.minValue?.toString() ?? '—', style: _cellStyle)),
              _Cell(
                _wLatest,
                Text(d.latestValue?.toString() ?? '—', style: _cellStyle),
              ),
              _Cell(
                _wGap,
                Text(
                  gapText,
                  style: _cellStyle.copyWith(
                    color: gap != null && gap < 0
                        ? const Color(0xFFC62828)
                        : Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              _Cell(
                _wBelow,
                Text(
                  hasData ? '${(d.belowThresholdRatio * 100).round()}%' : '—',
                  style: _cellStyle,
                ),
              ),
              _Cell(
                _wBuckets,
                Text('${d.activeBuckets}/$bucketCount', style: _cellStyle),
              ),
              _Cell(
                _wReason,
                Text(
                  d.outlierReason.isEmpty ? '—' : d.outlierReason,
                  style: _cellStyle.copyWith(fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return _TableShell(
      totalWidth: totalWidth,
      header: header,
      headerWidths: [for (final w in widths) TableCellData(w)],
      rows: rows,
      rowHeight: 40,
      emptyText: '没有发现明显落后/异常的设备。',
    );
  }
}

// ---------------------------------------------------------------- 波动设备表

/// 剧烈波动设备表：等级 / SM码 / 设备编号 / 点数 / 极差 / 标准差 /
/// 大跳变 / 最低 / 最高 / 最新 / 原因。
class BatchVolatileTable extends StatelessWidget {
  const BatchVolatileTable({super.key, required this.devices});

  final List<SignalDeviceStat> devices;

  static const double _wLevel = 74;
  static const double _wSn = 156;
  static const double _wDevNo = 68;
  static const double _wPoints = 44;
  static const double _wRange = 48;
  static const double _wStd = 50;
  static const double _wJumps = 56;
  static const double _wMin = 42;
  static const double _wMax = 42;
  static const double _wLatest = 42;
  static const double _wReason = 220;
  static const double totalWidth = _wLevel +
      _wSn +
      _wDevNo +
      _wPoints +
      _wRange +
      _wStd +
      _wJumps +
      _wMin +
      _wMax +
      _wLatest +
      _wReason;

  @override
  Widget build(BuildContext context) {
    const widths = [
      _wLevel,
      _wSn,
      _wDevNo,
      _wPoints,
      _wRange,
      _wStd,
      _wJumps,
      _wMin,
      _wMax,
      _wLatest,
      _wReason,
    ];
    const header = [
      '等级',
      'SM码',
      '设备编号',
      '点数',
      '极差',
      '标准差',
      '大跳变',
      '最低',
      '最高',
      '最新',
      '原因',
    ];
    final rows = <Widget>[];
    for (final d in devices) {
      final high = d.volatility == VolatilityLevel.high;
      final Color color =
          high ? const Color(0xFFC62828) : const Color(0xFFEF6C00);
      rows.add(
        Container(
          decoration: BoxDecoration(
            color: high
                ? const Color(0xFFFFF5F5)
                : const Color(0xFFFFF8E1).withValues(alpha: 0.6),
            border: Border(
              bottom: BorderSide(color: Colors.grey.shade200, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              _Cell(
                _wLevel,
                Text(
                  d.volatility.label,
                  style: _cellStyle.copyWith(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _Cell(
                _wSn,
                Text(d.sn, style: _cellStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              _Cell(
                _wDevNo,
                Text(d.deviceNo.isEmpty ? '—' : d.deviceNo,
                    style: _cellStyle, maxLines: 1),
              ),
              _Cell(_wPoints, Text('${d.points}', style: _cellStyle)),
              _Cell(
                _wRange,
                Text(d.range?.toStringAsFixed(0) ?? '—', style: _cellStyle),
              ),
              _Cell(
                _wStd,
                Text(d.std?.toStringAsFixed(1) ?? '—', style: _cellStyle),
              ),
              _Cell(
                _wJumps,
                Text('${d.largeJumps}', style: _cellStyle),
              ),
              _Cell(_wMin, Text(d.minValue?.toString() ?? '—', style: _cellStyle)),
              _Cell(_wMax, Text(d.maxValue?.toString() ?? '—', style: _cellStyle)),
              _Cell(
                _wLatest,
                Text(d.latestValue?.toString() ?? '—', style: _cellStyle),
              ),
              _Cell(
                _wReason,
                Text(
                  d.volatilityReason.isEmpty ? '—' : d.volatilityReason,
                  style: _cellStyle.copyWith(fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return _TableShell(
      totalWidth: totalWidth,
      header: header,
      headerWidths: [for (final w in widths) TableCellData(w)],
      rows: rows,
      rowHeight: 40,
      emptyText: '没有发现剧烈波动的设备。',
    );
  }
}

// ---------------------------------------------------------------- 绘制辅助

void _drawText(
  Canvas canvas,
  String text,
  Offset offset,
  TextStyle style, {
  TextAlign align = TextAlign.left,
}) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  var dx = offset.dx;
  if (align == TextAlign.center) {
    dx -= tp.width / 2;
  } else if (align == TextAlign.right) {
    dx -= tp.width;
  }
  tp.paint(canvas, Offset(dx, offset.dy));
}

void _drawDashLine(Canvas canvas, Offset from, Offset to, Paint paint) {
  const dash = 5.0;
  const gap = 4.0;
  var x = from.dx;
  while (x < to.dx) {
    final end = math.min(x + dash, to.dx);
    canvas.drawLine(Offset(x, from.dy), Offset(end, to.dy), paint);
    x = end + gap;
  }
}
