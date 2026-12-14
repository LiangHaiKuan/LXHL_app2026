import 'dart:io';

import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/models.dart';
import 'test_runner.dart' show TestStepState;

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
  }) : steps = List.generate(stepNames.length, (i) => TestStepState(stepNames[i]));

  final List<String> stepNames;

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
      notifyListeners();
    }

    current = -1;
    running = false;
    notifyListeners();
  }

  List<List<dynamic>> tableRows() => [
        ['序号', 'SM码', '结果', '摘要', '音频指标', '峰值(Hz)', '完成时间'],
        for (var i = 0; i < items.length; i++)
          [
            '${i + 1}',
            items[i].sn,
            items[i].status.label,
            items[i].result?.summary ?? '',
            items[i].result == null
                ? ''
                : items[i].result!.audioMetric.toStringAsFixed(4),
            items[i].result == null
                ? ''
                : items[i].result!.peakFrequency.toStringAsFixed(0),
            items[i].result?.finishedAt.toIso8601String() ?? '',
          ],
      ];

  Future<void> exportCsv(String tag) async {
    final csv = const ListToCsvConverter().convert(tableRows());
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/C3Records');
    if (!await dir.exists()) await dir.create(recursive: true);
    final ts = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-')
        .substring(0, 19);
    final file = File('${dir.path}/${tag}_$ts.csv');
    await file.writeAsString('\uFEFF$csv', flush: true);
    await Share.shareXFiles([XFile(file.path)], subject: '$tag $ts');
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
