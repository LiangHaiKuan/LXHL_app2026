import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../ble/ota_runner.dart';
import '../services/csv_auto_export.dart';
import '../services/csv_export.dart';
import '../util/a4_log.dart';
import 'ota_record.dart';

/// ═══════════════════════════════════════════════════════════════════
/// 产线数据记录仓库（内存 + 磁盘持久化）
///
/// - 一轮升级（点一次「开始批量升级」）= 一张表 = 一个 [OtaRound]；
/// - 每台设备结束（成功/失败）都追加一行，并立即落盘，
///   App 被杀/手机重启后再次打开会自动恢复；
/// - 数据只存本机（应用私有目录），不联网。
///
/// **按系列隔离**：每个系列一份独立存储，互不可见——
///   - A4  → `<应用文档目录>/A4OTA/records.json`（兼容历史数据，目录名不变）
///   - 其它 → `<应用文档目录>/<系列id>OTA/records.json`（如 `R4_7OTA/`）
///   选择哪个系列，打开的就是哪个系列的记录；换系列自动换文件。
/// 导出的 CSV 同理：`<系列id>记录_第N轮_….csv`。
/// ═══════════════════════════════════════════════════════════════════
class RecordStore extends ChangeNotifier {
  /// [seriesId] 决定记录存哪个目录（见类注释）。A4 沿用旧目录以兼容历史数据。
  /// [schema] 决定表结构与 CSV 版本号（通用系列用 [OtaRecordSchema.generic]）。
  RecordStore({this.seriesId = 'A4', OtaRecordSchema? schema})
      : schema = schema ?? _schemaFor(seriesId);

  /// 所属产品系列标识（如 'A4'、'R4_7'、'GENERIC'）。
  final String seriesId;

  /// 本系列用的表结构（界面表格 + CSV 导出口径一致）。
  final OtaRecordSchema schema;

  static OtaRecordSchema _schemaFor(String seriesId) =>
      seriesId == 'GENERIC' ? OtaRecordSchema.generic : OtaRecordSchema.current;

  String get _dirName => seriesId == 'A4' ? 'A4OTA' : '${seriesId}OTA';

  final List<OtaRound> _rounds = <OtaRound>[];
  List<OtaRound> get rounds => List.unmodifiable(_rounds);

  bool get isEmpty => _rounds.isEmpty;

  /// 当前查看第几张表（0 起）。
  int _currentIndex = 0;
  int get currentIndex =>
      _currentIndex.clamp(0, _rounds.isEmpty ? 0 : _rounds.length - 1);

  OtaRound? get currentRound =>
      _rounds.isEmpty ? null : _rounds[currentIndex.clamp(0, _rounds.length - 1)];

  bool _loaded = false;
  bool get loaded => _loaded;

  /// 本轮开始时的固件名（用于表标题）。
  String _pendingFirmwareName = '';

  /// 是否已为「本轮」建了表（点开始后，第一台结束才真正建表）。
  bool _pendingRoundCreated = true;

  // -------------------- 加载 / 保存 --------------------

  Future<Directory> _baseDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}$_dirName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  File? _cacheFile;

  Future<File> _recordFile() async {
    if (_cacheFile != null) return _cacheFile!;
    final dir = await _baseDir();
    _cacheFile = File('${dir.path}${Platform.pathSeparator}records.json');
    return _cacheFile!;
  }

  /// App 启动时调用：恢复上次全部记录。
  Future<void> load() async {
    if (_loaded) return;
    try {
      final f = await _recordFile();
      if (await f.exists()) {
        final text = await f.readAsString();
        final data = jsonDecode(text);
        if (data is Map) {
          final list = (data['rounds'] as List?) ?? const [];
          _rounds
            ..clear()
            ..addAll(list.map(
                (e) => OtaRound.fromJson((e as Map).cast<String, dynamic>())));
          // 默认展示最新一张表
          _currentIndex = _rounds.isEmpty ? 0 : _rounds.length - 1;
          A4LoadLog.info('已加载历史记录：${_rounds.length} 张表，'
              '共 ${_rounds.fold<int>(0, (s, r) => s + r.records.length)} 条');
        }
      } else {
        A4LoadLog.info('首次运行，暂无历史记录');
      }
    } catch (e) {
      A4LoadLog.info('加载历史记录失败（忽略，从空开始）: $e');
    }
    _loaded = true;
    notifyListeners();
    // 以本地 records.json 为准同步 CSV 导出队列：
    // 已导出过的行保留标记（不重传），旧历史里缺的行补进队列（不漏传）。
    await _syncCsvQueue();
  }

  Future<void> _save() async {
    try {
      final f = await _recordFile();
      final data = {
        'app': 'A4_Batch_OTA',
        'schema': schema.id,
        'savedAt': _nowText(),
        'rounds': _rounds.map((r) => r.toJson()).toList(),
      };
      await f.writeAsString(
          const JsonEncoder.withIndent('  ').convert(data), flush: true);
    } catch (e) {
      A4LoadLog.info('保存记录失败: $e');
    }
  }

  // -------------------- CSV 导出队列（解耦给 services/csv_auto_export） --------------------

  /// 本系列在 CSV 自动导出队列里的业务类型名（按系列隔离表结构）。
  String get csvBusinessName => CsvExport.businessName(seriesId);

  /// CSV 表头：系列 / 轮次时间 / 固件文件名 + 本系列表结构各列。
  ///
  /// 自动上传与手动导出（此表 / 全部）共用同一列结构。
  List<dynamic> _csvHeader() => [
        '系列',
        '轮次时间',
        '固件文件名',
        ...schema.columns.map((c) => c.label),
      ];

  /// 一条 OTA 记录 → CSV 行（与 [_csvHeader] 对齐）。
  List<dynamic> _csvRow(OtaRound round, OtaRecord r) => [
        seriesId,
        round.createdAt,
        round.firmwareName,
        ...schema.columns.map((c) => c.value(r)),
      ];

  /// 某一轮记录构成的表（第 1 行表头，其后数据行）。
  List<List<dynamic>> _roundTable(OtaRound round) => [
        _csvHeader(),
        for (final r in round.records) _csvRow(round, r),
      ];

  /// 本系列全部轮次记录构成的表（无记录时返回空表）。
  List<List<dynamic>> _allTable() {
    final rows = <List<dynamic>>[];
    for (final round in _rounds) {
      for (final r in round.records) {
        rows.add(_csvRow(round, r));
      }
    }
    if (rows.isEmpty) return const [];
    return [
      _csvHeader(),
      ...rows,
    ];
  }

  /// 用 `records.json` 的全部记录重建 CSV 队列中本系列的行。
  ///
  /// `CsvAutoExport.replaceTypeRows` 会按整行内容匹配保留「已导出」标记：
  /// 已上传过的行不会重传，新补进来的历史/新行保持「未导出」等待导出。
  Future<void> _syncCsvQueue() async {
    try {
      final table = _allTable();
      if (table.isEmpty) {
        await CsvAutoExport.instance.clearType(csvBusinessName);
      } else {
        await CsvAutoExport.instance.replaceTypeRows(csvBusinessName, table);
      }
    } catch (e) {
      A4LoadLog.info('同步 CSV 导出队列失败: $e');
    }
  }

  // -------------------- 轮次管理 --------------------

  /// 开始新一轮（点「开始批量升级」时调用）。
  /// 本轮第一台设备结束后才会真正建表（没记录就不显示表格）。
  void beginRound(String firmwareName) {
    _pendingFirmwareName = firmwareName;
    _pendingRoundCreated = false;
  }

  OtaRound _ensureRound() {
    if (!_pendingRoundCreated || _rounds.isEmpty) {
      final now = DateTime.now();
      final round = OtaRound(
        id: now.millisecondsSinceEpoch.toString(),
        createdAt: _readableTime(now),
        firmwareName: _pendingFirmwareName,
      );
      _rounds.add(round);
      _pendingRoundCreated = true;
      _currentIndex = _rounds.length - 1;
      A4LoadLog.info('新建第 ${_rounds.length} 张数据表（固件: $_pendingFirmwareName）');
      return round;
    }
    // 已有本轮表：继续往最后一张追加
    return _rounds.last;
  }

  /// 单台设备结束：写入一行记录（成功/失败都记），并向 CSV 导出队列报到。
  Future<void> addFromResult(String sm, OtaResult result) async {
    final round = _ensureRound();
    final info = result.infoAfter ?? result.infoBefore;
    final record = OtaRecord(
      sm: sm,
      success: result.success,
      reason: result.errorMessage ?? '',
      versionBefore: result.versionBefore ?? '',
      versionAfter: result.versionAfter ?? '',
      timeText: _nowText(),
      durationMs: result.durationMs,
      rawReplyHex: info?.rawReplyHex ?? '',
      infoBefore: result.infoBefore,
      infoAfter: result.infoAfter,
    );
    round.records.add(record);
    _currentIndex = _rounds.length - 1;
    await _save();
    notifyListeners();
    // 每条记录到 CSV 导出队列「报到」：满 20 条或满 1 小时自动写 CSV 并上传云端。
    try {
      await CsvAutoExport.instance.addRows(
        csvBusinessName,
        [_csvHeader(), _csvRow(round, record)],
      );
    } catch (e) {
      A4LoadLog.info('OTA记录登记CSV导出队列失败: $e');
    }
  }

  void selectRound(int index) {
    if (_rounds.isEmpty) return;
    final i = index.clamp(0, _rounds.length - 1);
    if (i == _currentIndex) return;
    _currentIndex = i;
    notifyListeners();
  }

  void prevRound() => selectRound(currentIndex - 1);

  void nextRound() => selectRound(currentIndex + 1);

  /// 删除当前这张表（同步重建 CSV 导出队列，保留其余行的已导出标记）。
  Future<void> deleteCurrentRound() async {
    if (_rounds.isEmpty) return;
    final i = currentIndex;
    _rounds.removeAt(i);
    if (_currentIndex >= _rounds.length) {
      _currentIndex = _rounds.isEmpty ? 0 : _rounds.length - 1;
    }
    await _save();
    await _syncCsvQueue();
    notifyListeners();
  }

  /// 删除全部表（同步清空 CSV 导出队列中本系列的记录）。
  Future<void> deleteAll() async {
    _rounds.clear();
    _currentIndex = 0;
    _pendingRoundCreated = true;
    await _save();
    await _syncCsvQueue();
    notifyListeners();
  }

  // -------------------- CSV 导出（手动 = 离线导出） --------------------

  /// 手动导出指定轮次为 CSV（写离线目录，返回文件路径；不上传云端）。
  ///
  /// 自动上传不走这里：由 `CsvAutoExport` 按「满 20 条 / 满 1 小时」分批导出。
  Future<String?> exportRound(int index) async {
    if (_rounds.isEmpty) return null;
    final i = index.clamp(0, _rounds.length - 1);
    final round = _rounds[i];
    try {
      final paths = await CsvAutoExport.instance.exportOfflineRows(
        csvBusinessName,
        _roundTable(round),
      );
      if (paths.isEmpty) return null;
      A4LoadLog.info('CSV 手动导出此表: ${paths.first}');
      return paths.first;
    } catch (e) {
      A4LoadLog.info('CSV 导出失败: $e');
      return null;
    }
  }

  /// 手动导出本系列全部历史记录为一个 CSV（离线目录；不上传云端、不改已导出标记）。
  Future<List<String>> exportAll() async {
    try {
      await _syncCsvQueue();
      final paths =
          await CsvAutoExport.instance.exportOfflineAll(csvBusinessName);
      if (paths.isNotEmpty) {
        A4LoadLog.info('CSV 手动导出全部历史记录: ${paths.first}');
      }
      return paths;
    } catch (e) {
      A4LoadLog.info('CSV 导出全部失败: $e');
      return const [];
    }
  }

  // -------------------- 小工具 --------------------

  static String _p2(int v) => v.toString().padLeft(2, '0');

  static String _nowText() {
    final t = DateTime.now();
    return '${t.year}-${_p2(t.month)}-${_p2(t.day)} '
        '${_p2(t.hour)}:${_p2(t.minute)}:${_p2(t.second)}';
  }

  static String _readableTime(DateTime t) => '${t.year}-${_p2(t.month)}-'
      '${_p2(t.day)} ${_p2(t.hour)}:${_p2(t.minute)}';
}

/// 记录存取日志（低频，走阶段日志，产线可见）。
class A4LoadLog {
  static void info(String msg) => A4Log.stage(msg);
}
