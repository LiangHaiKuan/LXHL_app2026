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
  });

  final List<TestStepState> steps;
  final bool running;
  final void Function(int index, bool enabled)? onToggle;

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
              Text(
                statusText(steps[i].status),
                style: TextStyle(
                  color: statusColor(steps[i].status),
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ],
          ),
      ],
    );
  }
}
