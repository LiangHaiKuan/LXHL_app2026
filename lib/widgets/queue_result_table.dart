import 'package:flutter/material.dart';

import '../services/batch_queue.dart';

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

/// 队列结果表（只显示最近 30 条，避免长队列表格过大）。
class QueueResultTable extends StatelessWidget {
  const QueueResultTable({super.key, required this.items});

  final List<QueueItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const Text('还没有执行记录', style: TextStyle(fontSize: 13));
    }
    final shown = items.length > 30 ? items.sublist(items.length - 30) : items;
    return Table(
      border: TableBorder.all(color: Colors.grey.shade300),
      columnWidths: const <int, TableColumnWidth>{
        0: FixedColumnWidth(30),
        1: FlexColumnWidth(2),
        2: FixedColumnWidth(52),
        3: FlexColumnWidth(3),
      },
      children: [
        const TableRow(
          decoration: BoxDecoration(color: Color(0xFFE8EEF7)),
          children: [
            Text('#', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            Text('SM码', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            Text('结果', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            Text('摘要', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
          ],
        ),
        for (var i = 0; i < shown.length; i++)
          TableRow(
            children: [
              Text('${items.length - shown.length + i + 1}',
                  style: const TextStyle(fontSize: 11)),
              Text(shown[i].sn, style: const TextStyle(fontSize: 11)),
              Text(
                shown[i].status.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: shown[i].status == QueueStatus.pass
                      ? Colors.green
                      : shown[i].status == QueueStatus.fail
                          ? Colors.red
                          : shown[i].status == QueueStatus.running
                              ? Colors.orange
                              : Colors.grey,
                ),
              ),
              Text(
                shown[i].result?.summary ?? '',
                style: const TextStyle(fontSize: 11),
              ),
            ],
          ),
      ],
    );
  }
}
