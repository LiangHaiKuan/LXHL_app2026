import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../scan_input/scan_input.dart';
import '../services/rssi_history.dart';
import '../widgets/section_card.dart';

/// 「4G信号查询平台」：输入 SM 码，查询某台设备近 2 小时（dataType=002）心跳
/// 里的 4G 信号值，按 15 分钟一格画折线图 + 数据表；双击图表横屏查看。
///
/// 只查一台设备；2 小时内没有心跳的时间格补 0（图上落到 0 线）。
class RssiQueryPage extends StatefulWidget {
  const RssiQueryPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<RssiQueryPage> createState() => _RssiQueryPageState();
}

class _RssiQueryPageState extends State<RssiQueryPage> {
  final TextEditingController _sn = TextEditingController();
  bool _loading = false;
  String? _error;
  String _lastSn = '';
  RssiHistoryResult? _result;

  @override
  void dispose() {
    _sn.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _scan() async {
    final codes = await ScanInput.open(context);
    if (codes == null || codes.isEmpty || !mounted) return;
    setState(() => _sn.text = codes.first.trim());
  }

  void _clear() {
    setState(() {
      _sn.clear();
      _result = null;
      _error = null;
      _lastSn = '';
    });
  }

  Future<void> _query() async {
    final sn = _sn.text.trim();
    if (sn.isEmpty) {
      _toast('请先输入或扫描 SM 码');
      return;
    }
    if (_loading) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final points = await widget.api.queryRssiHistory(sn: sn, hours: 2);
      final result = buildRssiHistory(points);
      if (!mounted) return;
      setState(() {
        _lastSn = sn;
        _result = result;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _result = null;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openLandscape(RssiHistoryResult result) {
    if (_lastSn.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _RssiLandscapePage(sn: _lastSn, result: result),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return Scaffold(
      appBar: AppBar(
        title: const Text('4G信号查询平台'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _buildQueryCard(),
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: LinearProgressIndicator(),
            ),
          _buildChartCard(r),
          _buildTableCard(r),
        ],
      ),
    );
  }

  Widget _buildQueryCard() {
    return SectionCard(
      title: 'SM码容器',
      child: Column(
        children: [
          TextField(
            controller: _sn,
            enabled: !_loading,
            decoration: const InputDecoration(
              labelText: 'SM码',
              hintText: '手输或扫码，例如 ZEEKR20260102800146',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onSubmitted: (_) => _query(),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.clear),
                  label: const Text('清空'),
                  onPressed: _loading ? null : _clear,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('扫码输入'),
                  onPressed: _loading ? null : _scan,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: Icon(_loading ? Icons.hourglass_bottom : Icons.search),
            label: Text(_loading ? '查询中…' : '查询'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 44),
            ),
            onPressed: _loading ? null : _query,
          ),
        ],
      ),
    );
  }

  Widget _buildChartCard(RssiHistoryResult? r) {
    final Widget body;
    if (_error != null) {
      body = Text(
        '查询失败：$_error',
        style: const TextStyle(color: Colors.red, fontSize: 13),
      );
    } else if (r == null) {
      body = const Text(
        '输入 SM 码并点「查询」，显示该设备近 2 小时的 4G 信号变化'
        '（每 15 分钟一个刻度，空档显示为 0）。\n双击图表可横屏查看。',
        style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.6),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SM码 $_lastSn ｜ 窗口 ${_hhmm(r.windowStartMs)}~${_hhmm(r.windowEndMs)} ｜ '
            '002心跳 ${r.points.length} 条 ｜ 最新 ${r.latestValue} ｜ '
            '最高 ${r.maxValue} / 最低 ${r.minValue}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          if (r.isEmpty) ...[
            const SizedBox(height: 4),
            const Text(
              '近 2 小时没有查到这个 SM 码的 dataType=002 心跳，曲线按 0 显示。',
              style: TextStyle(fontSize: 12, color: Colors.orange),
            ),
          ],
          const SizedBox(height: 8),
          RssiChart(
            buckets: r.buckets,
            onDoubleTap: () => _openLandscape(r),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: const [
              _LegendDot(color: Color(0xFF1E88E5), label: '有002心跳（该格最新值）'),
              _LegendDot(color: Color(0xFFB0BEC5), label: '无心跳（补0）'),
              _LegendDot(color: Color(0xFFE57373), label: '合格线 23'),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            '每个点 = 15 分钟一格；左右滑动查看完整时间轴；双击图表横屏查看',
            style: TextStyle(fontSize: 11, color: Colors.grey),
          ),
        ],
      );
    }
    return SectionCard(title: '4G信号变化图（近2小时 / 15分钟刻度）', child: body);
  }

  Widget _buildTableCard(RssiHistoryResult? r) {
    final Widget body;
    if (r == null) {
      body = const Text(
        '查询后在这里显示每 15 分钟格的时间、信号值，以及比上一格增加/减少了多少。',
        style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.6),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RssiTable(buckets: r.buckets),
          const SizedBox(height: 6),
          const Text(
            '每格 15 分钟，取该格内最新一条 dataType=002 心跳的 4g_rssi（0~31，越大越好）；'
            '该格没有心跳补 0；「较上一格」= 本格值 − 上一格值。',
            style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
          ),
        ],
      );
    }
    return SectionCard(title: '4G信号数据表（每15分钟一格）', child: body);
  }

  static String _hhmm(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(t.hour)}:${p(t.minute)}';
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.black87)),
      ],
    );
  }
}

/// 4G 信号折线图：一个点 = 一个 15 分钟格，无心跳的格补 0（落在 0 线）。
///
/// 固定每格像素宽度、整体可横向滚动；双击交给 [onDoubleTap]（打开横屏页）。
class RssiChart extends StatelessWidget {
  const RssiChart({
    super.key,
    required this.buckets,
    this.slotWidth = 64,
    this.height = 236,
    this.onDoubleTap,
  });

  final List<RssiBucket> buckets;
  final double slotWidth;
  final double height;
  final VoidCallback? onDoubleTap;

  double get _minWidth =>
      _RssiChartPainter.leftPad +
      _RssiChartPainter.rightPad +
      math.max(buckets.length - 1, 1) * slotWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(constraints.maxWidth, _minWidth);
        final Widget chart = SizedBox(
          width: width,
          height: height,
          child: CustomPaint(painter: _RssiChartPainter(buckets: buckets)),
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: onDoubleTap == null
              ? chart
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: onDoubleTap,
                  child: chart,
                ),
        );
      },
    );
  }
}

class _RssiChartPainter extends CustomPainter {
  _RssiChartPainter({required this.buckets});

  final List<RssiBucket> buckets;

  static const double leftPad = 30;
  static const double rightPad = 16;
  static const double topPad = 22;
  static const double bottomPad = 34;
  static const double _maxValue = 31;

  static const _axisText = TextStyle(fontSize: 10, color: Color(0xFF607D8B));
  static const _valueText = TextStyle(
    fontSize: 10,
    fontWeight: FontWeight.w600,
    color: Color(0xFF1565C0),
  );
  static const _zeroText = TextStyle(fontSize: 10, color: Color(0xFF90A4AE));

  @override
  void paint(Canvas canvas, Size size) {
    final plotLeft = leftPad;
    final plotRight = size.width - rightPad;
    final plotTop = topPad;
    final plotBottom = size.height - bottomPad;
    final plotW = plotRight - plotLeft;
    final plotH = plotBottom - plotTop;
    if (buckets.isEmpty || plotW <= 0 || plotH <= 0) return;

    double yOf(int v) =>
        plotBottom - (v.clamp(0, 31).toDouble() / _maxValue) * plotH;
    double xOf(int i) => buckets.length == 1
        ? plotLeft + plotW / 2
        : plotLeft + plotW * i / (buckets.length - 1);

    final gridPaint = Paint()
      ..color = const Color(0xFFD9E2EC)
      ..strokeWidth = 1;

    // Y 轴刻度与横向网格线
    for (final v in const [0, 10, 20, 31]) {
      final y = yOf(v);
      canvas.drawLine(Offset(plotLeft, y), Offset(plotRight, y), gridPaint);
      _drawText(canvas, '$v', Offset(plotLeft - 6, y - 6), _axisText,
          align: TextAlign.right);
    }

    // 合格线 23（红色虚线）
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

    // 竖向网格 + 横轴时间标签
    final vGrid = Paint()
      ..color = const Color(0xFFEEF2F6)
      ..strokeWidth = 1;
    for (var i = 0; i < buckets.length; i++) {
      final x = xOf(i);
      canvas.drawLine(Offset(x, plotTop), Offset(x, plotBottom), vGrid);
      _drawText(
        canvas,
        _hhmm(buckets[i].startMs),
        Offset(x, plotBottom + 6),
        _axisText,
        align: TextAlign.center,
      );
    }

    // 折线（含补 0 的格，断层落到 0 线）
    final linePath = Path();
    for (var i = 0; i < buckets.length; i++) {
      final x = xOf(i);
      final y = yOf(buckets[i].value);
      if (i == 0) {
        linePath.moveTo(x, y);
      } else {
        linePath.lineTo(x, y);
      }
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..color = const Color(0xFF1E88E5)
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );

    // 数据点 + 数值标签
    final dotPaint = Paint()..color = const Color(0xFF1E88E5);
    final dotRing = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final emptyDot = Paint()..color = const Color(0xFFB0BEC5);
    for (var i = 0; i < buckets.length; i++) {
      final b = buckets[i];
      final center = Offset(xOf(i), yOf(b.value));
      if (b.hasData) {
        canvas.drawCircle(center, 4, dotPaint);
        canvas.drawCircle(center, 4, dotRing);
      } else {
        canvas.drawCircle(center, 3, emptyDot);
      }
      _drawText(
        canvas,
        '${b.value}',
        Offset(center.dx, center.dy - 18),
        b.hasData ? _valueText : _zeroText,
        align: TextAlign.center,
      );
    }
  }

  static String _hhmm(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(t.hour)}:${p(t.minute)}';
  }

  static void _drawText(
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

  static void _drawDashLine(
    Canvas canvas,
    Offset from,
    Offset to,
    Paint paint,
  ) {
    const dash = 5.0;
    const gap = 4.0;
    var x = from.dx;
    while (x < to.dx) {
      final end = math.min(x + dash, to.dx);
      canvas.drawLine(Offset(x, from.dy), Offset(end, to.dy), paint);
      x = end + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _RssiChartPainter oldDelegate) =>
      oldDelegate.buckets != buckets;
}

/// 4G 信号数据表：时间（15 分钟格）/ 信号值 / 较上一格增减；横向可滚动。
class RssiTable extends StatelessWidget {
  const RssiTable({super.key, required this.buckets});

  final List<RssiBucket> buckets;

  static const double _wTime = 92;
  static const double _wValue = 80;
  static const double _wDiff = 96;
  static const double totalWidth = _wTime + _wValue + _wDiff;

  static const TextStyle _head = TextStyle(
    fontWeight: FontWeight.bold,
    fontSize: 12,
  );
  static const TextStyle _cell = TextStyle(fontSize: 12);

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: totalWidth,
        child: Table(
          border: TableBorder.all(color: Colors.grey.shade300),
          columnWidths: const <int, TableColumnWidth>{
            0: FixedColumnWidth(_wTime),
            1: FixedColumnWidth(_wValue),
            2: FixedColumnWidth(_wDiff),
          },
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            TableRow(
              decoration: const BoxDecoration(color: Color(0xFFE8EEF7)),
              children: const [
                _Td(Text('时间（15分钟格）', style: _head)),
                _Td(Text('信号值', style: _head)),
                _Td(Text('较上一格', style: _head)),
              ],
            ),
            for (var i = 0; i < buckets.length; i++) _buildRow(i),
          ],
        ),
      ),
    );
  }

  TableRow _buildRow(int i) {
    final b = buckets[i];
    final prev = i == 0 ? null : buckets[i - 1];
    final diff = prev == null ? null : b.value - prev.value;
    final String diffText =
        diff == null ? '—' : diff > 0 ? '+$diff' : '$diff';
    final Color diffColor = diff == null || diff == 0
        ? Colors.grey.shade700
        : diff > 0
            ? const Color(0xFF2E7D32)
            : const Color(0xFFC62828);
    return TableRow(
      decoration: BoxDecoration(
        color: b.hasData ? null : const Color(0xFFF5F7FA),
      ),
      children: [
        _Td(Text(_hhmm(b.startMs), style: _cell)),
        _Td(Text(
          '${b.value}',
          style: _cell.copyWith(
            color: b.hasData ? Colors.black87 : Colors.grey,
            fontWeight: b.hasData ? FontWeight.w600 : FontWeight.normal,
          ),
        )),
        _Td(Text(
          diffText,
          style: _cell.copyWith(
            color: diffColor,
            fontWeight: diff == null || diff == 0
                ? FontWeight.normal
                : FontWeight.w600,
          ),
        )),
      ],
    );
  }

  static String _hhmm(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(t.hour)}:${p(t.minute)}';
  }
}

class _Td extends StatelessWidget {
  const _Td(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(padding: const EdgeInsets.all(6), child: child);
  }
}

/// 双击图表进入的横屏全屏查看页。退出时恢复竖屏与系统栏。
class _RssiLandscapePage extends StatefulWidget {
  const _RssiLandscapePage({required this.sn, required this.result});

  final String sn;
  final RssiHistoryResult result;

  @override
  State<_RssiLandscapePage> createState() => _RssiLandscapePageState();
}

class _RssiLandscapePageState extends State<_RssiLandscapePage> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(const []);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9FC),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '退出横屏',
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Text(
                      '${widget.sn} · 近2小时 4G 信号（15分钟/格）· 最新 ${r.latestValue} · '
                      '最高 ${r.maxValue} / 最低 ${r.minValue} · 002心跳 ${r.points.length} 条',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    '双击图表退出横屏',
                    style: TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return RssiChart(
                      buckets: r.buckets,
                      slotWidth: 96,
                      height: math.max(160.0, constraints.maxHeight),
                      onDoubleTap: () => Navigator.of(context).pop(),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
