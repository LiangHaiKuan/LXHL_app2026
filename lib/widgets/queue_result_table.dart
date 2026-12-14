import 'dart:io';

import 'package:flutter/material.dart';

import '../services/batch_queue.dart';
import 'audio_player_dialog.dart';

/// 打开某一台设备的「判定音频」试听弹窗。
///
/// 文件可能已经被系统清掉（临时目录），这种情况用 SnackBar 说清楚，
/// 不要静默什么都不发生。
Future<void> playAudioPath(
  BuildContext context,
  String path, [
  String? caption,
]) async {
  final f = File(path);
  final exists = await f.exists();
  if (!context.mounted) return;
  if (!exists) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('音频文件已不在本机：${path.split(Platform.pathSeparator).last}'),
        duration: const Duration(seconds: 3),
      ),
    );
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (_) => AudioPlayerDialog(file: f, caption: caption),
  );
}

/// 队列进度条：已完成 / 总数 + 通过 / 失败。
class QueueProgressBar extends StatelessWidget {
  const QueueProgressBar({
    super.key,
    required this.total,
    required this.done,
    required this.pass,
    required this.fail,
  });

  final int total;
  final int done;
  final int pass;
  final int fail;

  @override
  Widget build(BuildContext context) {
    final ratio = total == 0 ? 0.0 : done / total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(value: ratio, minHeight: 8),
        const SizedBox(height: 6),
        Text(
          '已完成 $done / $total 台　通过 $pass　失败 $fail',
          style: const TextStyle(fontSize: 12),
        ),
      ],
    );
  }
}

/// 队列结果表。
///
/// 列多且内容长（摘要、时间、指标…），所以**整个表可以左右滑**，
/// 同时限制高度、内部上下滑。点任意一行看这一台的全部信息
/// （摘要 + 详情 + 每一步的结果与关键数据）。
class QueueResultTable extends StatelessWidget {
  const QueueResultTable({
    super.key,
    required this.items,
    this.maxHeight = 380,
    this.showAudio = true,
  });

  final List<QueueItem> items;
  final double maxHeight;

  /// 是否显示「试听」列。
  ///
  /// 只有**老化验收**会把判定用的那段录音留在本机（通过/失败都有），
  /// 发货和 PCB 的队列没有音频，传 false 免得出现一列点不动的灰按钮。
  final bool showAudio;

  // 列宽（总宽 = 各列之和，固定宽才能左右滚）
  static const double _wIdx = 40;
  static const double _wSn = 168;
  static const double _wResult = 58;
  static const double _wStart = 132;
  static const double _wTime = 132;
  static const double _wCost = 62;
  static const double _wMetric = 76;
  static const double _wPeak = 70;
  static const double _wSummary = 320;
  static const double _wPlay = 52;
  static const double _wMore = 46;

  static const double totalWidth = _wIdx +
      _wSn +
      _wResult +
      _wStart +
      _wTime +
      _wCost +
      _wMetric +
      _wPeak +
      _wSummary +
      _wPlay +
      _wMore;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const Text('还没有执行记录', style: TextStyle(fontSize: 13));
    }

    const head = TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5);
    const cell = TextStyle(fontSize: 11.5);
    final wPlay = showAudio ? _wPlay : 0.0;
    final tableWidth = totalWidth - (showAudio ? 0.0 : _wPlay);

    Widget box(String text, double width, TextStyle style) => SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Text(text, style: style, softWrap: true),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '左右滑动看「开始/完成时间、耗时、音频指标、峰值、完整摘要」等列；'
          '${showAudio ? '「试听」放这一段 20 秒分析录音（通过、失败都能听）；' : ''}'
          '「详情」看这一台的全部记录',
          style: const TextStyle(fontSize: 11, color: Colors.grey),
        ),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            // 横向：整表左右滑
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
              child: SingleChildScrollView(
                // 纵向：内部上下滑
                child: Table(
                  border: TableBorder.all(color: Colors.grey.shade300),
                  columnWidths: <int, TableColumnWidth>{
                    0: const FixedColumnWidth(_wIdx),
                    1: const FixedColumnWidth(_wSn),
                    2: const FixedColumnWidth(_wResult),
                    3: const FixedColumnWidth(_wStart),
                    4: const FixedColumnWidth(_wTime),
                    5: const FixedColumnWidth(_wCost),
                    6: const FixedColumnWidth(_wMetric),
                    7: const FixedColumnWidth(_wPeak),
                    8: const FixedColumnWidth(_wSummary),
                    9: FixedColumnWidth(wPlay),
                    10: const FixedColumnWidth(_wMore),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(color: Color(0xFFE8EEF7)),
                      children: [
                        SizedBox(
                            width: _wIdx,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('#', style: head),
                            )),
                        SizedBox(
                            width: _wSn,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('SM码', style: head),
                            )),
                        SizedBox(
                            width: _wResult,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('结果', style: head),
                            )),
                        SizedBox(
                            width: _wStart,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('开始时间', style: head),
                            )),
                        SizedBox(
                            width: _wTime,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('完成时间', style: head),
                            )),
                        SizedBox(
                            width: _wCost,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('耗时s', style: head),
                            )),
                        SizedBox(
                            width: _wMetric,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('音频指标', style: head),
                            )),
                        SizedBox(
                            width: _wPeak,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('峰值Hz', style: head),
                            )),
                        SizedBox(
                            width: _wSummary,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('摘要', style: head),
                            )),
                        SizedBox(
                            width: wPlay,
                            child: showAudio
                                ? const Padding(
                                    padding: EdgeInsets.all(6),
                                    child: Text('试听', style: head),
                                  )
                                : const SizedBox.shrink()),
                        SizedBox(
                            width: _wMore,
                            child: Padding(
                              padding: EdgeInsets.all(6),
                              child: Text('详情', style: head),
                            )),
                      ],
                    ),
                    for (var i = 0; i < items.length; i++)
                      TableRow(
                        children: [
                          box('${i + 1}', _wIdx, cell),
                          box(items[i].sn, _wSn, cell),
                          box(
                            items[i].status.label,
                            _wResult,
                            TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                              color: items[i].status == QueueStatus.pass
                                  ? Colors.green
                                  : items[i].status == QueueStatus.fail
                                      ? Colors.red
                                      : items[i].status == QueueStatus.running
                                          ? Colors.orange
                                          : Colors.grey,
                            ),
                          ),
                          box(_fmt(items[i].startedAt), _wStart, cell),
                          box(_fmt(items[i].result?.finishedAt), _wTime, cell),
                          box(_cost(items[i]), _wCost, cell),
                          box(
                            items[i].result == null
                                ? '-'
                                : items[i].result!.audioMetric
                                    .toStringAsFixed(4),
                            _wMetric,
                            cell,
                          ),
                          box(
                            items[i].result == null ||
                                    items[i].result!.peakFrequency <= 0
                                ? '-'
                                : items[i].result!.peakFrequency
                                    .toStringAsFixed(0),
                            _wPeak,
                            cell,
                          ),
                          box(items[i].result?.summary ?? '-', _wSummary, cell),
                          SizedBox(
                            width: wPlay,
                            child: !showAudio
                                ? const SizedBox.shrink()
                                : IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                    iconSize: 18,
                                    tooltip: items[i].result?.audioCaption ??
                                        '试听这一段分析录音',
                                    icon: Icon(
                                      Icons.play_circle_outline,
                                      color:
                                          (items[i].result?.audioPath ?? '')
                                                  .isEmpty
                                              ? Colors.grey.shade400
                                              : Colors.blue,
                                    ),
                                    onPressed:
                                        (items[i].result?.audioPath ?? '').isEmpty
                                            ? null
                                            : () => playAudioPath(
                                                  context,
                                                  items[i].result!.audioPath!,
                                                  items[i].result!.audioCaption,
                                                ),
                                  ),
                          ),
                          SizedBox(
                            width: _wMore,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              iconSize: 16,
                              tooltip: '查看全部记录',
                              icon: const Icon(Icons.open_in_new),
                              onPressed: () =>
                                  QueueDetailDialog.show(context, items[i]),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static String _fmt(DateTime? t) {
    if (t == null) return '-';
    String p(int v, [int n = 2]) => v.toString().padLeft(n, '0');
    return '${t.year}-${p(t.month)}-${p(t.day)} '
        '${p(t.hour)}:${p(t.minute)}:${p(t.second)}';
  }

  /// 单台耗时（秒）：开始 → 完成。
  static String _cost(QueueItem item) {
    final from = item.startedAt;
    final to = item.result?.finishedAt;
    if (from == null || to == null) return '-';
    return (to.difference(from).inMilliseconds / 1000).toStringAsFixed(1);
  }
}

/// 单台设备的完整记录（结果表里点「详情」打开）。
///
/// 内容 = 结果表所有列 + 详情块 + 每一步的结果和关键数据，
/// 与 CSV 一致，方便现场对账时直接照着念。
class QueueDetailDialog {
  static Future<void> show(BuildContext context, QueueItem item) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(item.sn, style: const TextStyle(fontSize: 15)),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: SelectableText(
              _text(item),
              style: const TextStyle(
                  fontSize: 12.5, height: 1.6, fontFamily: 'monospace'),
            ),
          ),
        ),
        actions: [
          if ((item.result?.audioPath ?? '').isNotEmpty)
            TextButton.icon(
              icon: const Icon(Icons.play_circle_outline, size: 18),
              label: const Text('试听这段录音'),
              onPressed: () => playAudioPath(
                ctx,
                item.result!.audioPath!,
                item.result!.audioCaption,
              ),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    ).then((_) {});
  }

  static String _text(QueueItem item) {
    final r = item.result;
    final b = StringBuffer()
      ..writeln('结果：${item.status.label}')
      ..writeln('开始时间：${QueueResultTable._fmt(item.startedAt)}')
      ..writeln('完成时间：${QueueResultTable._fmt(r?.finishedAt)}')
      ..writeln('耗时：${QueueResultTable._cost(item)} 秒')
      ..writeln('音频指标：${r == null ? '-' : r.audioMetric.toStringAsFixed(4)}')
      ..writeln('峰值频率：'
          '${r == null || r.peakFrequency <= 0 ? '-' : '${r.peakFrequency.toStringAsFixed(0)}Hz'}')
      ..writeln('摘要：${r?.summary ?? '-'}')
      ..writeln('判定音频：${(r?.audioCaption ?? '').isEmpty ? '-' : r!.audioCaption}')
      ..writeln()
      ..writeln('—— 关键信息 ——')
      ..writeln((r?.detail ?? '').trim().isEmpty ? '-' : r!.detail.trim())
      ..writeln()
      ..writeln('—— 步骤明细 ——');
    if (item.stepLines.isEmpty) {
      b.writeln('-');
    } else {
      for (final line in item.stepLines) {
        b.writeln(line);
      }
    }
    return b.toString().trimRight();
  }
}
