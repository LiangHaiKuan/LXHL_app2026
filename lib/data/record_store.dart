import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../services/csv_auto_export.dart';
import '../services/csv_export.dart';
import 'models.dart';

class RecordStore extends ChangeNotifier {
  RecordStore._();

  static final RecordStore instance = RecordStore._();

  final List<TestRecord> testRecords = [];
  final List<CommandBatchRecord> commandBatches = [];
  bool _loaded = false;

  Future<Directory> _dir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/C3Records');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final dir = await _dir();
      final testFile = File('${dir.path}/test_records.json');
      if (await testFile.exists()) {
        final data = jsonDecode(await testFile.readAsString()) as List;
        testRecords.addAll(data.map((e) => TestRecord.fromJson(e)));
      }
      final batchFile = File('${dir.path}/command_batches.json');
      if (await batchFile.exists()) {
        final data = jsonDecode(await batchFile.readAsString()) as List;
        commandBatches.addAll(data.map((e) => CommandBatchRecord.fromJson(e)));
      }
    } catch (e) {
      debugPrint('读取记录失败：$e');
    }
    notifyListeners();
  }

  Future<void> _saveTest() async {
    final dir = await _dir();
    await File('${dir.path}/test_records.json').writeAsString(
      jsonEncode(testRecords.map((e) => e.toJson()).toList()),
      flush: true,
    );
  }

  Future<void> _saveBatches() async {
    final dir = await _dir();
    await File('${dir.path}/command_batches.json').writeAsString(
      jsonEncode(commandBatches.map((e) => e.toJson()).toList()),
      flush: true,
    );
  }

  Future<void> addTestRecord(TestRecord record) async {
    testRecords.insert(0, record);
    await _saveTest();
    notifyListeners();
    // 新测试记录进入「PCB测试记录」待导出容器：
    // 满 20 条或满 1 小时自动合并导出，不会每次把历史记录重复导出。
    try {
      final keys = record.heartbeat.keys.toList();
      final header = <dynamic>[
        'SM码',
        '总结果',
        '音频分析',
        '音频指标',
        '响应频率(Hz)',
        '测试时间',
        ...keys,
      ];
      final row = <dynamic>[
        record.sn,
        record.result,
        record.audioResult,
        record.audioMetric.toStringAsFixed(4),
        record.peakFrequency.toStringAsFixed(1),
        record.createdAt.toIso8601String(),
        for (final key in keys) record.heartbeat[key] ?? '',
      ];
      await CsvAutoExport.instance.addRows(
        CsvExport.businessPcbTest,
        [header, row],
      );
    } catch (e) {
      debugPrint('PCB测试CSV待导出登记失败：$e');
    }
  }

  Future<void> deleteLatestTestRecord() async {
    if (testRecords.isEmpty) return;
    testRecords.removeAt(0);
    await _saveTest();
    notifyListeners();
    // 用户删掉最新一行后，CSV 全量记录同步删掉最后写入的那一行。
    try {
      await CsvAutoExport.instance.removeLastRow(CsvExport.businessPcbTest);
    } catch (e) {
      debugPrint('PCB测试记录同步删除失败：$e');
    }
  }

  Future<void> clearTestRecords() async {
    testRecords.clear();
    await _saveTest();
    notifyListeners();
    try {
      await CsvAutoExport.instance.clearType(CsvExport.businessPcbTest);
    } catch (e) {
      debugPrint('PCB测试记录同步清空失败：$e');
    }
  }

  Future<void> addCommandBatch(CommandBatchRecord batch) async {
    commandBatches.insert(0, batch);
    await _saveBatches();
    notifyListeners();
    // 指令记录进入「C3指令记录」待导出容器（同样满 20 条/满 1 小时自动导出）。
    try {
      await CsvAutoExport.instance.addRows(
        CsvExport.businessCommand,
        commandBatchTable(batch),
      );
    } catch (e) {
      debugPrint('C3指令记录CSV待导出登记失败：$e');
    }
  }

  Future<void> deleteCommandBatch(String id) async {
    commandBatches.removeWhere((e) => e.id == id);
    await _saveBatches();
    notifyListeners();
    await _syncCommandHistory();
  }

  Future<void> clearCommandBatches() async {
    commandBatches.clear();
    await _saveBatches();
    notifyListeners();
    try {
      await CsvAutoExport.instance.clearType(CsvExport.businessCommand);
    } catch (e) {
      debugPrint('C3指令记录同步清空失败：$e');
    }
  }

  /// 删除某张指令表格后，用剩余表格重建 C3 指令记录的 CSV 全量数据。
  Future<void> _syncCommandHistory() async {
    try {
      if (commandBatches.isEmpty) {
        await CsvAutoExport.instance.clearType(CsvExport.businessCommand);
        return;
      }
      final table = <List<dynamic>>[];
      for (final batch in commandBatches.reversed) {
        final t = commandBatchTable(batch);
        if (table.isEmpty) table.add(t.first);
        table.addAll(t.skip(1));
      }
      await CsvAutoExport.instance.replaceTypeRows(
        CsvExport.businessCommand,
        table,
      );
    } catch (e) {
      debugPrint('C3指令记录同步删除失败：$e');
    }
  }

  List<String> heartbeatColumns() {
    final keys = <String>[];
    for (final record in testRecords) {
      for (final key in record.heartbeat.keys) {
        if (!keys.contains(key)) keys.add(key);
      }
    }
    return keys;
  }

  List<List<dynamic>> testRecordsTable({int page = 0}) {
    final heartbeatKeys = heartbeatColumns();
    final safePage = page < 0 ? 0 : page;
    return [
      ['SM码', '总结果', '音频分析', '音频指标', '响应频率(Hz)', '测试时间', ...heartbeatKeys],
      for (final r in testRecords.skip(safePage * 10).take(10))
        [
          r.sn,
          r.result,
          r.audioResult,
          r.audioMetric.toStringAsFixed(4),
          r.peakFrequency.toStringAsFixed(1),
          r.createdAt.toIso8601String(),
          for (final key in heartbeatKeys) r.heartbeat[key] ?? '',
        ],
    ];
  }

  List<List<dynamic>> commandBatchTable(CommandBatchRecord batch) {
    final keys = <String>[];
    for (final row in batch.rows) {
      for (final key in row.keys) {
        if (!keys.contains(key)) keys.add(key);
      }
    }
    return [
      ['SM码', '指令', '结果', '详情', '时间', ...keys.where((k) => !['SM码', '指令', '结果', '详情', '时间'].contains(k))],
      for (final row in batch.rows)
        [
          row['SM码'] ?? '',
          row['指令'] ?? '',
          row['结果'] ?? '',
          row['详情'] ?? '',
          row['时间'] ?? '',
          for (final key in keys.where((k) => !['SM码', '指令', '结果', '详情', '时间'].contains(k)))
            row[key] ?? '',
        ],
    ];
  }

  /// 手动导出「PCB测试记录」全部记录（含之前已自动导出过的）。
  Future<List<String>> exportTestCsv() {
    return CsvAutoExport.instance.exportAll(
      CsvExport.businessPcbTest,
      share: true,
    );
  }

  /// 手动导出「导出这张表格」：导出该张指令表格的全部行，并标记已导出。
  Future<List<String>> exportCommandCsv(CommandBatchRecord batch) {
    return CsvAutoExport.instance.exportRows(
      CsvExport.businessCommand,
      commandBatchTable(batch),
      share: true,
    );
  }

  /// 「导出全部指令记录」：显式全量快照（手动按钮），并标记已导出避免自动重复。
  Future<void> exportAllCommandCsv() async {
    final allRows = <List<dynamic>>[];
    for (final batch in commandBatches.reversed) {
      final table = commandBatchTable(batch);
      if (allRows.isEmpty) {
        allRows.add(table.first);
      }
      allRows.addAll(table.skip(1));
    }
    if (allRows.isEmpty) allRows.add(['没有记录']);
    await CsvExport.writeAndShare(
      businessName: CsvExport.businessAllCommand,
      table: allRows,
    );
    try {
      await CsvAutoExport.instance.markAllExported(CsvExport.businessCommand);
    } catch (e) {
      debugPrint('C3指令记录标记已导出失败：$e');
    }
  }
}
