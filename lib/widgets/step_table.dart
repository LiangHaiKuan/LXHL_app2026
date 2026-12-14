import 'package:flutter/material.dart';

import '../services/test_runner.dart' show StepStatus, TestStepState;

/// 流程步骤表：勾选框 + 项目 + 进度/关键信息 + 结果。
///
/// 老化验收 / 发货两个页面共用；PCB 测试页有一份自己的一直在跑的老实现，
/// 这里不去动它，避免影响已经验证过的产线流程。
class StepTable extends StatelessWidget {
  const StepTable({
    super.key,
    required this.steps,
    this.running = false,
    this.onToggle,
    this.canPlay,
    this.onPlay,
  });

  final List<TestStepState> steps;
  final bool running;
  final void Function(int index, bool enabled)? onToggle;

  /// 这一行的「通过 / 失败」能不能点开试听（和 PCB 测试页一致）。
  final bool Function(int index)? canPlay;

  /// 点了可试听那一行的状态文字。
  final void Function(int index)? onPlay;

  static Color statusColor(StepStatus status) {
    switch (status) {
      case StepStatus.pass:
        return Colors.green;
      case StepStatus.fail:
        return Colors.red;
      case StepStatus.running:
        return Colors.orange;
      case StepStatus.skipped:
        return Colors.grey;
      case StepStatus.pending:
        return Colors.blueGrey;
    }
  }

  static String statusText(StepStatus status) {
    switch (status) {
      case StepStatus.pass:
        return '通过';
      case StepStatus.fail:
        return '失败';
      case StepStatus.running:
        return '执行中';
      case StepStatus.skipped:
        return '跳过';
      case StepStatus.pending:
        return '等待';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Table(
      border: TableBorder.all(color: Colors.grey.shade300),
      columnWidths: const <int, TableColumnWidth>{
        0: FixedColumnWidth(42),
        1: FixedColumnWidth(126),
        2: FlexColumnWidth(),
        3: FixedColumnWidth(64),
      },
      children: [
        const TableRow(
          decoration: BoxDecoration(color: Color(0xFFE8EEF7)),
          children: [
            Text('启用', style: TextStyle(fontWeight: FontWeight.bold)),
            Text('项目', style: TextStyle(fontWeight: FontWeight.bold)),
            Text('进度 / 关键信息', style: TextStyle(fontWeight: FontWeight.bold)),
            Text('结果', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        for (var i = 0; i < steps.length; i++)
          TableRow(
            children: [
              Checkbox(
                value: steps[i].enabled,
                onChanged: running
                    ? null
                    : (v) => onToggle?.call(i, v ?? true),
              ),
              Text(steps[i].name, style: const TextStyle(fontSize: 12)),
              Text(
                steps[i].countdown != null
                    ? '${steps[i].detail} ${steps[i].countdown}s'
                    : steps[i].detail,
                style: const TextStyle(fontSize: 12),
              ),
              _StatusCell(
                status: steps[i].status,
                playable: canPlay?.call(i) ?? false,
                onPlay: () => onPlay?.call(i),
              ),
            ],
          ),
      ],
    );
  }
}

/// 结果单元格：可试听时加下划线 + 手型，点「通过 / 失败」直接放那段音频。
class _StatusCell extends StatelessWidget {
  const _StatusCell({
    required this.status,
    required this.playable,
    required this.onPlay,
  });

  final StepStatus status;
  final bool playable;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      StepTable.statusText(status),
      style: TextStyle(
        color: StepTable.statusColor(status),
        fontWeight: FontWeight.bold,
        fontSize: 12,
        decoration: playable ? TextDecoration.underline : null,
      ),
    );
    if (!playable) return text;
    return InkWell(
      onTap: onPlay,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          text,
          const SizedBox(width: 3),
          Icon(
            Icons.play_circle_outline,
            size: 14,
            color: StepTable.statusColor(status),
          ),
        ],
      ),
    );
  }
}
