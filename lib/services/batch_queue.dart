import 'package:flutter/foundation.dart';

import '../data/models.dart';
import 'csv_auto_export.dart';
import 'test_runner.dart' show StepStatus, TestStepState;

enum QueueStatus { waiting, running, pass, fail, stopped }

extension QueueStatusX on QueueStatus {
  String get label {
    switch (this) {
      case QueueStatus.waiting:
        return '等待';
      case QueueStatus.running:
        return '执行中';
      case QueueStatus.pass:
        return 'PASS';
      case QueueStatus.fail:
        return 'FAIL';
      case QueueStatus.stopped:
        return '已停止';
    }
  }
}

class QueueItem {
  QueueItem(this.sn);

  final String sn;
  QueueStatus status = QueueStatus.waiting;
  BatchItemResult? result;

  /// 这一台**开始执行**的本地时间。配合 `result.finishedAt` 能算出单台耗时，
  /// 现场对账时（比如「这台怎么跑了 6 分钟」）有据可查。
  DateTime? startedAt;

  /// 这一台跑完后每一步的快照：`1.项目=结果｜详情`。
  /// 步骤表会随下一台重置，所以必须在这里留档，否则事后查不到。
  List<String> stepLines = [];
}

/// 多设备串行队列。
///
/// 产线用法：一次贴 10~20 个 SM 码，一台跑完自动跑下一台；
/// 中途某一台失败**不影响**后面的设备（继续往下跑），
/// 只有手动点「停止」才会在当前这台结束后停下。
class BatchQueueController extends ChangeNotifier {
  BatchQueueController({
    required this.stepNames,
    required this.runOne,
    this.csvBusinessName = '',
  }) : steps = List.generate(stepNames.length, (i) => TestStepState(stepNames[i]));

  final List<String> stepNames;

  /// 对应 CSV 自动导出队列的业务名（老化验收记录 / 发货整备记录）。
  final String csvBusinessName;

  /// 跑单台设备。onStep 用于把每一步的状态回吐给界面。
  final Future<BatchItemResult> Function(
    String sn,
    List<bool> enabled,
    void Function(int index, TestStepState state) onStep,
  ) runOne;

  final List<QueueItem> items = [];
  List<TestStepState> steps;

  bool running = false;
  bool _stop = false;
  int current = -1;

  int get passCount => items.where((e) => e.status == QueueStatus.pass).length;
  int get failCount => items.where((e) => e.status == QueueStatus.fail).length;

  List<bool> get enabledFlags => steps.map((e) => e.enabled).toList();

  void toggle(int index, bool value) {
    if (running) return;
    steps[index].enabled = value;
    notifyListeners();
  }

  void stop() {
    _stop = true;
    notifyListeners();
  }

  Future<void> start(List<String> sns) async {
    if (running || sns.isEmpty) return;
    running = true;
    _stop = false;
    items
      ..clear()
      ..addAll(sns.map((s) => QueueItem(s)));
    final enabled = enabledFlags;
    notifyListeners();

    for (var i = 0; i < items.length; i++) {
      if (_stop) {
        items[i].status = QueueStatus.stopped;
        notifyListeners();
        continue;
      }
      current = i;
      items[i].status = QueueStatus.running;
      items[i].startedAt = DateTime.now();
      // 每台设备从干净的步骤表开始，否则上一台的绿勾会误导判断。
      steps = List.generate(
        stepNames.length,
        (k) => TestStepState(stepNames[k], enabled: enabled[k]),
      );
      notifyListeners();

      try {
        final result = await runOne(items[i].sn, enabled, (index, state) {
          if (index >= 0 && index < steps.length) steps[index] = state;
          notifyListeners();
        });
        items[i].result = result;
        items[i].status =
            result.passed ? QueueStatus.pass : QueueStatus.fail;
      } catch (e) {
        items[i].status = QueueStatus.fail;
        items[i].result = BatchItemResult(
          sn: items[i].sn,
          passed: false,
          summary: 'FAIL | 流程异常：$e',
          detail: '$e',
          finishedAt: DateTime.now(),
        );
      }
      // 步骤表马上要被下一台覆盖，先存快照供结果表 / CSV 追溯。
      items[i].stepLines = [
        for (var k = 0; k < steps.length; k++)
          '${k + 1}.${steps[k].name}=${_stepText(steps[k].status)}'
              '${steps[k].detail.trim().isEmpty ? '' : '｜${steps[k].detail.trim()}'}',
      ];
      if (csvBusinessName.isNotEmpty) {
        try {
          await CsvAutoExport.instance.addRows(
            csvBusinessName,
            [csvHeader, _itemRow(i, items[i])],
          );
        } catch (e) {
          debugPrint('$csvBusinessName CSV待导出登记失败：$e');
        }
      }
      notifyListeners();
    }

    current = -1;
    running = false;
    notifyListeners();
  }

  /// CSV 表头（与界面结果表列一致）。
  static const List<dynamic> csvHeader = [
    '序号',
    'SM码',
    '结果',
    '开始时间',
    '完成时间',
    '耗时(秒)',
    '音频指标',
    '峰值(Hz)',
    '判定录音',
    '摘要',
    '详情',
    '步骤明细',
  ];

  /// 单台设备的一行结果数据（界面结果表与 CSV 共用）。
  List<dynamic> _itemRow(int index, QueueItem item) => [
        '${index + 1}',
        item.sn,
        item.status.label,
        _ts(item.startedAt),
        _ts(item.result?.finishedAt),
        _elapsed(item.startedAt, item.result?.finishedAt),
        item.result == null
            ? ''
            : item.result!.audioMetric.toStringAsFixed(4),
        item.result == null
            ? ''
            : item.result!.peakFrequency.toStringAsFixed(0),
        item.result?.audioCaption ?? '',
        item.result?.summary ?? '',
        _flat(item.result?.detail ?? ''),
        item.stepLines.join(' / '),
      ];

  /// 结果表 / CSV 的完整列。**界面里能看到的东西都在这里**，方便事后追。
  ///
  /// 顺序：先定位（序号/SM码/结果）→ 时间（开始/完成/耗时）→ 判定数据
  /// （音频指标/峰值/判定录音编号）→ 文字（摘要/详情）→ 逐步骤明细。
  ///
  /// 「判定录音」只记编号和指标文本，**不写音频文件/路径**：
  /// CSV 是留档对账用的，音频留在手机上试听即可。
  List<List<dynamic>> tableRows() => [
        csvHeader,
        for (var i = 0; i < items.length; i++) _itemRow(i, items[i]),
      ];

  static String _ts(DateTime? t) {
    if (t == null) return '';
    String p(int v, [int n = 2]) => v.toString().padLeft(n, '0');
    return '${t.year}-${p(t.month)}-${p(t.day)} '
        '${p(t.hour)}:${p(t.minute)}:${p(t.second)}';
  }

  static String _elapsed(DateTime? from, DateTime? to) {
    if (from == null || to == null) return '';
    return (to.difference(from).inMilliseconds / 1000).toStringAsFixed(1);
  }

  /// CSV 里单元格不能换行，多行内容压成一行。
  static String _flat(String s) => s.replaceAll('\r', ' ').replaceAll('\n', ' / ');

  static String _stepText(StepStatus s) {
    switch (s) {
      case StepStatus.pass:
        return '通过';
      case StepStatus.fail:
        return '失败';
      case StepStatus.running:
        return '执行中';
      case StepStatus.skipped:
        return '跳过';
      case StepStatus.pending:
        return '未执行';
    }
  }

  /// 手动（离线）导出该类型全部记录（含之前已自动导出过的；不上传、不改已导出标记）。
  Future<List<String>> exportCsv(String tag) {
    final name = csvBusinessName.isEmpty ? tag : csvBusinessName;
    return CsvAutoExport.instance.exportOfflineAll(name, share: true);
  }
}

/// 把一段粘贴文本切成 SM 码列表：按换行/逗号/分号/空白切，去重去空。
///
/// 现场经常从 Excel 整列复制过来，带制表符和空行，这里一并处理。
List<String> parseSnList(String raw) {
  final parts = raw
      .split(RegExp(r'[\s,;，；、]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  final seen = <String>{};
  final out = <String>[];
  for (final p in parts) {
    if (seen.add(p)) out.add(p);
  }
  return out;
}
