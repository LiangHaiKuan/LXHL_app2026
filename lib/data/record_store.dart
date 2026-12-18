import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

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
  }

  Future<void> deleteLatestTestRecord() async {
    if (testRecords.isEmpty) return;
    testRecords.removeAt(0);
    await _saveTest();
    notifyListeners();
  }

  Future<void> clearTestRecords() async {
    testRecords.clear();
    await _saveTest();
    notifyListeners();
  }

  Future<void> addCommandBatch(CommandBatchRecord batch) async {
    commandBatches.insert(0, batch);
    await _saveBatches();
    notifyListeners();
  }

  Future<void> deleteCommandBatch(String id) async {
    commandBatches.removeWhere((e) => e.id == id);
    await _saveBatches();
    notifyListeners();
  }

  Future<void> clearCommandBatches() async {
    commandBatches.clear();
    await _saveBatches();
    notifyListeners();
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

  Future<void> exportTestCsv() async {
    // 界面一次只取 10 行；导出要拿全部记录（表头只保留一行）。
    final rows = <List<dynamic>>[];
    for (var page = 0;; page++) {
      final table = testRecordsTable(page: page);
      if (rows.isEmpty) {
        rows.add(table.first);
      }
      rows.addAll(table.skip(1));
      if (table.length < 11) break;
    }
    await CsvExport.writeAndShare(
      businessName: CsvExport.businessPcbTest,
      table: rows,
    );
  }

  Future<void> exportCommandCsv(CommandBatchRecord batch) async {
    await CsvExport.writeAndShare(
      businessName: CsvExport.businessCommand,
      table: commandBatchTable(batch),
    );
  }

  Future<void> exportAllCommandCsv() async {
    final allRows = <List<dynamic>>[];
    for (final batch in commandBatches) {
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
  }
}
