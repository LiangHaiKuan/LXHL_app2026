import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../common/common_services.dart';
import '../common/csv_upload/csv_format.dart';
import '../core/device_identity.dart';
import '../util/a4_log.dart';
import 'send_record.dart';

/// ═══════════════════════════════════════════════════════════════════
/// 下发记录仓库（内存 + 磁盘持久化）
///
/// - 一轮（点一次「开始批量下发」）= 一张表 = 一个 [SendRound]；
/// - 每台结束（成功/失败）追加一行并立即落盘，App 被杀后重开自动恢复；
/// - **按系列隔离**：`<应用文档目录>/<系列id>SEND/records.json`，
///   选哪个系列就看哪个系列的表，互不可见；
/// - 数据只存本机，不联网。
/// ═══════════════════════════════════════════════════════════════════
class SendRecordStore extends ChangeNotifier {
  SendRecordStore({this.seriesId = 'A4'});

  /// 所属产品系列标识（决定目录，实现系列间隔离）。
  final String seriesId;

  /// 表结构（界面表格与 CSV 导出共用）。
  final SendRecordSchema schema = SendRecordSchema.current;

  /// 导出的 CSV 统一落盘目录名（`{文档目录}/BLEBatchSendRecords/`）。
  static const String csvDirName = 'BLEBatchSendRecords';

  /// 各系列 CSV 固定中文业务名（按系列隔离，文件名 = 业务名_时间戳.csv）。
  String get csvBusinessName => '${seriesId}下发记录';

  String get _dirName => '${seriesId}SEND';

  final List<SendRound> _rounds = <SendRound>[];
  List<SendRound> get rounds => List.unmodifiable(_rounds);

  bool get isEmpty => _rounds.isEmpty;

  int _currentIndex = 0;
  int get currentIndex =>
      _currentIndex.clamp(0, _rounds.isEmpty ? 0 : _rounds.length - 1);

  SendRound? get currentRound =>
      _rounds.isEmpty ? null : _rounds[currentIndex.clamp(0, _rounds.length - 1)];

  bool _loaded = false;
  bool get loaded => _loaded;

  /// 本轮开始的配置摘要（表标题）。
  String _pendingTitle = '';

  /// 本轮是否已建表（点开始后，第一台结束才真正建表）。
  bool _pendingRoundCreated = true;

  String _exportDirPath = '';
  String get exportDirPath => _exportDirPath;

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
        final data = jsonDecode(await f.readAsString());
        if (data is Map) {
          final list = (data['rounds'] as List?) ?? const [];
          _rounds
            ..clear()
            ..addAll(list.map(
                (e) => SendRound.fromJson((e as Map).cast<String, dynamic>())));
          _currentIndex = _rounds.isEmpty ? 0 : _rounds.length - 1;
          A4Log.stage('已加载历史记录：${_rounds.length} 张表，'
              '共 ${_rounds.fold<int>(0, (s, r) => s + r.records.length)} 条');
        }
      }
    } catch (e) {
      A4Log.stage('加载历史记录失败（忽略，从空开始）: $e');
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final f = await _recordFile();
      final data = {
        'app': 'BLE_Batch_Send',
        'schema': schema.id,
        'savedAt': _nowText(),
        'rounds': _rounds.map((r) => r.toJson()).toList(),
      };
      await f.writeAsString(
          const JsonEncoder.withIndent('  ').convert(data), flush: true);
    } catch (e) {
      A4Log.stage('保存记录失败: $e');
    }
  }

  // -------------------- 轮次管理 --------------------

  /// 开始新一轮（点「开始批量下发」时调用）。
  void beginRound(String title) {
    _pendingTitle = title;
    _pendingRoundCreated = false;
  }

  SendRound _ensureRound() {
    if (!_pendingRoundCreated || _rounds.isEmpty) {
      final now = DateTime.now();
      final round = SendRound(
        id: now.millisecondsSinceEpoch.toString(),
        createdAt: _readableTime(now),
        title: _pendingTitle,
      );
      _rounds.add(round);
      _pendingRoundCreated = true;
      _currentIndex = _rounds.length - 1;
      A4Log.stage('新建第 ${_rounds.length} 张数据表（$_pendingTitle）');
      return round;
    }
    return _rounds.last;
  }

  /// 单台设备结束：写入一行记录。
  Future<void> addRecord(SendRecord record) async {
    final round = _ensureRound();
    round.records.add(record);
    _currentIndex = _rounds.length - 1;
    await _save();
    notifyListeners();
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

  Future<void> deleteCurrentRound() async {
    if (_rounds.isEmpty) return;
    _rounds.removeAt(currentIndex);
    if (_currentIndex >= _rounds.length) {
      _currentIndex = _rounds.isEmpty ? 0 : _rounds.length - 1;
    }
    await _save();
    notifyListeners();
  }

  Future<void> deleteAll() async {
    _rounds.clear();
    _currentIndex = 0;
    _pendingRoundCreated = true;
    await _save();
    notifyListeners();
  }

  // -------------------- CSV 导出 --------------------

  /// 导出指定表为 CSV，返回文件路径。
  Future<String?> exportRound(int index) async {
    if (_rounds.isEmpty) return null;
    final i = index.clamp(0, _rounds.length - 1);
    return _writeCsv(csvBusinessName, schema.tableOf(_rounds[i].records));
  }

  /// 导出全部表（每张一个 CSV），返回路径列表。
  Future<List<String>> exportAll() async {
    final paths = <String>[];
    for (var i = 0; i < _rounds.length; i++) {
      final p = await exportRound(i);
      if (p != null) paths.add(p);
    }
    return paths;
  }

  /// 写 CSV（统一 `CsvFormat`：`#meta` schema=2 + 表头 + 数据，UTF-8 带 BOM）。
  ///
  /// 写完立刻登记到通用基础模块的 CSV 自动上传库
  /// (`{app}/CSV/{YYYY-MM}/{中文业务名}_{yyyyMMdd_HHmmss}.csv`)。
  Future<String?> _writeCsv(String businessName, List<List<dynamic>> table) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}${Platform.pathSeparator}$csvDirName');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _exportDirPath = dir.path;
      var when = DateTime.now();
      when = DateTime(when.year, when.month, when.day, when.hour, when.minute,
          when.second);
      var f = File('${dir.path}${Platform.pathSeparator}'
          '${CsvFormat.fileName(businessName, when)}');
      while (await f.exists()) {
        when = when.add(const Duration(seconds: 1));
        f = File('${dir.path}${Platform.pathSeparator}'
            '${CsvFormat.fileName(businessName, when)}');
      }
      final device = await DeviceIdentity.load();
      final config = CommonServices.instance.config;
      final meta = CsvMeta(
        app: config.appCode,
        appVersion: config.appVersion,
        device: device.deviceId,
        phoneModel: device.phoneModel,
        created: when,
      );
      final content = CsvFormat.build(table: table, meta: meta);
      await f.writeAsString('\uFEFF$content', flush: true);
      A4Log.stage('CSV 已导出: ${f.path}');
      try {
        await CommonServices.instance.csvUpload.registerDirectory(dir.path);
      } catch (e) {
        A4Log.stage('CSV 登记自动上传失败: $e');
      }
      return f.path;
    } catch (e) {
      A4Log.stage('CSV 导出失败: $e');
      return null;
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
