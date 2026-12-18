import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'csv_export.dart';

/// 一类 CSV 的待导出缓存：表头 + 待导出数据行 + 第一条进入时间。
class _PendingBatch {
  _PendingBatch({
    required this.header,
    required this.rows,
    required this.firstAtMs,
  });

  List<String> header;
  List<List<String>> rows;
  int firstAtMs;
}

/// CSV 自动导出队列（7 类 CSV 统一逻辑）。
///
/// 规则：
/// - 每条/每批测试记录产生时先进入「待导出容器」，不立刻写文件；
/// - 同一类型待导出达到 [maxRowsBeforeExport] 条（默认 20）立即合并导出；
/// - 或距第一条待导出满 [maxWait]（默认 1 小时）导出当前全部待导出；
/// - 导出后清空该类型待导出，因此每个 CSV 文件只包含新增记录，
///   不会每导出一次就把 1~N 条历史重复写一遍；
/// - 导出文件落到 `C3Records/`，由通用模块 CSV 自动上传库按时同步云端。
class CsvAutoExport extends ChangeNotifier {
  CsvAutoExport._();

  static final CsvAutoExport instance = CsvAutoExport._();

  /// 待导出达到多少条自动导出一个 CSV（默认 20）。
  static const int maxRowsBeforeExport = 20;

  /// 距第一条待导出满多久自动导出一个 CSV（默认 1 小时）。
  static const Duration maxWait = Duration(hours: 1);

  /// 7 类自动导出业务名（顺序固定，用于调试页展示与全部导出）。
  static const List<String> knownTypes = [
    CsvExport.businessPcbTest,
    CsvExport.businessAging,
    CsvExport.businessShip,
    CsvExport.businessStopRecording,
    CsvExport.businessBatchSignal,
    CsvExport.businessBatchCommand,
    CsvExport.businessCommand,
  ];

  final Map<String, _PendingBatch> _batches = {};
  Future<void>? _loading;
  Timer? _timer;
  Future<void> _serial = Future<void>.value();

  /// 启动时加载上次未导出的待导出数据并开始定时检查（幂等）。
  Future<void> init() async {
    await _ensureLoaded();
    _timer ??= Timer.periodic(const Duration(seconds: 20), (_) {
      unawaited(_flushExpired());
    });
    await _flushExpired();
  }

  Future<void> _ensureLoaded() => _loading ??= _doLoad();

  Future<File> _storeFile() async {
    final dir = await CsvExport.outputDirectory();
    return File('${dir.path}/.csv_pending.json');
  }

  Future<void> _doLoad() async {
    try {
      final file = await _storeFile();
      if (!await file.exists()) return;
      final data = jsonDecode(await file.readAsString());
      if (data is! Map) return;
      final types = data['types'];
      if (types is! Map) return;
      types.forEach((key, value) {
        if (key is! String || value is! Map) return;
        final rawHeader = value['header'];
        final header = rawHeader is List
            ? rawHeader.map((e) => '$e').toList()
            : <String>[];
        final rawRows = value['rows'];
        final rows = <List<String>>[];
        if (rawRows is List) {
          for (final r in rawRows) {
            if (r is List) {
              rows.add(r.map((e) => e == null ? '' : '$e').toList());
            }
          }
        }
        if (rows.isEmpty) return;
        final firstAt = (value['firstAt'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch;
        _batches[key] = _PendingBatch(
          header: header,
          rows: rows,
          firstAtMs: firstAt,
        );
      });
    } catch (e) {
      debugPrint('读取 CSV 待导出队列失败：$e');
    }
  }

  Future<void> _save() async {
    final map = <String, dynamic>{};
    _batches.forEach((type, batch) {
      if (batch.rows.isEmpty) return;
      map[type] = {
        'header': batch.header,
        'rows': batch.rows,
        'firstAt': batch.firstAtMs,
      };
    });
    final file = await _storeFile();
    await file.writeAsString(jsonEncode({'types': map}), flush: true);
  }

  Future<T> _locked<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serial = _serial.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  /// 当前各类型待导出条数（UI 展示用）。
  Map<String, int> pendingCounts() {
    final out = <String, int>{};
    for (final t in knownTypes) {
      out[t] = _batches[t]?.rows.length ?? 0;
    }
    return out;
  }

  /// 把整张表（第 1 行表头，其后数据行）追加到某类型的待导出容器。
  ///
  /// 同一类型表头以后续新出现的列为准自动扩展，旧行缺列补空串。
  Future<void> addRows(String businessName, List<List<dynamic>> table) async {
    if (table.isEmpty) return;
    final header = table.first.map((e) => '$e').toList();
    final incoming = table
        .skip(1)
        .map((r) => r.map((e) => e == null ? '' : '$e').toList())
        .toList();
    if (incoming.isEmpty) return;

    await _locked(() async {
      await _ensureLoaded();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final batch = _batches.putIfAbsent(
        businessName,
        () => _PendingBatch(
          header: List<String>.from(header),
          rows: <List<String>>[],
          firstAtMs: nowMs,
        ),
      );
      final master = List<String>.from(batch.header);
      for (final h in header) {
        if (!master.contains(h)) master.add(h);
      }
      if (master.length != batch.header.length) {
        batch.rows = batch.rows
            .map((r) => _align(batch.header, r, master))
            .toList();
        batch.header = master;
      }
      final wasEmpty = batch.rows.isEmpty;
      for (final r in incoming) {
        batch.rows.add(_align(header, r, master));
      }
      if (wasEmpty) batch.firstAtMs = nowMs;
      // 先进待导出并落盘：即使随后自动导出失败也不会丢记录。
      await _save();
      notifyListeners();
      if (batch.rows.length >= maxRowsBeforeExport) {
        // 满 20 条：不等待 1 小时，立刻导出当前全部待导出。
        try {
          await _flushUnlocked(businessName);
        } catch (e) {
          debugPrint('CSV 自动导出失败（$businessName）：$e');
        }
      }
    });
  }

  /// 立刻导出某类型的全部待导出数据（手动导出/调试用）。
  ///
  /// 返回生成的文件路径列表；没有待导出数据时返回空列表。
  Future<List<String>> flush(String businessName, {bool share = false}) {
    return _locked(() async {
      await _ensureLoaded();
      return _flushUnlocked(businessName, share: share);
    });
  }

  /// 立刻导出全部 7 类 CSV 的待导出数据（更多页调试按钮用）。
  Future<List<String>> flushAll({bool share = false}) {
    return _locked(() async {
      await _ensureLoaded();
      final types = <String>{...knownTypes, ..._batches.keys}.toList();
      final files = <String>[];
      for (final type in types) {
        final batch = _batches[type];
        if (batch == null || batch.rows.isEmpty) continue;
        try {
          files.addAll(await _flushUnlocked(type, share: share));
        } catch (e) {
          debugPrint('CSV 全部导出失败（$type）：$e');
        }
      }
      return files;
    });
  }

  Future<List<String>> _flushUnlocked(
    String businessName, {
    bool share = false,
  }) async {
    final batch = _batches[businessName];
    if (batch == null || batch.rows.isEmpty) return const [];
    final table = <List<dynamic>>[
      List<dynamic>.from(batch.header),
      for (final row in batch.rows) List<dynamic>.from(row),
    ];
    final path = await CsvExport.writeOnly(
      businessName: businessName,
      table: table,
    );
    // 文件写成功后才清空待导出，写失败保留待下一轮重试（不丢、不重）。
    _batches.remove(businessName);
    await _save();
    notifyListeners();
    if (share) {
      await CsvExport.shareFile(path, subject: businessName);
    }
    return [path];
  }

  Future<void> _flushExpired() async {
    await _locked(() async {
      await _ensureLoaded();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final expired = <String>[];
      _batches.forEach((type, batch) {
        if (batch.rows.isEmpty) return;
        if (nowMs - batch.firstAtMs >= maxWait.inMilliseconds) {
          expired.add(type);
        }
      });
      for (final type in expired) {
        try {
          await _flushUnlocked(type);
        } catch (e) {
          debugPrint('CSV 定时导出失败（$type）：$e');
        }
      }
    });
  }

  static List<String> _align(
    List<String> fromHeader,
    List<String> row,
    List<String> toHeader,
  ) {
    final map = <String, String>{};
    for (var i = 0; i < fromHeader.length && i < row.length; i++) {
      map[fromHeader[i]] = row[i];
    }
    return [for (final h in toHeader) map[h] ?? ''];
  }
}
