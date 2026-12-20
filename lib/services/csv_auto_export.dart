import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'csv_export.dart';

/// 一行 CSV 记录：内容 + 是否已经导出过（自动导出/手动导出都算）。
class _RowEntry {
  _RowEntry({required this.cells, required this.exported});

  List<String> cells;
  bool exported;
}

/// 一类 CSV 的完整记录 + 待导出（未导出）计时。
class _TypeStore {
  _TypeStore({
    required this.header,
    required this.rows,
    this.pendingSinceMs,
  });

  List<String> header;
  List<_RowEntry> rows;

  /// 第一条「未导出」记录进入容器的时间（毫秒时间戳）；
  /// 没有未导出记录时为 null。满 1 小时触发自动导出。
  int? pendingSinceMs;
}

/// CSV 导出队列（批量OTA 各系列记录统一逻辑，与 C3-4G 量产工具一致）。
///
/// 各业务模块（本工程为 `RecordStore`）每产生一条记录就往这里「报到」
/// （[addRows]），不在业务层自己拼文件：
/// - 自动导出由本队列统一按「满 20 条 / 满 1 小时」分批写 CSV 并上传云端；
/// - 手动导出由界面调 [exportOfflineAll] / [exportOfflineRows] 写入离线目录。
///
/// 严格区分两种导出：
/// 1. **云端导出（自动）**：新记录进入「未导出」状态；
///    - 未导出达到 [maxRowsBeforeExport] 条（默认 20）→ 只把这批未导出记录写成一个 CSV；
///    - 或距第一条未导出满 [maxWait]（默认 1 小时，哪怕只有 1 条）→ 把这批未导出记录写成一个 CSV；
///    - 文件写到 `BatchOTARecords/`，写完立刻触发上传云端；写成功后把这批行标记为「已导出」，
///      记录本身保留（界面照常显示），后续新增再单独成文件，云端绝不重复。
/// 2. **离线导出（手动按钮）**：不管之前是否自动导出过、导完也不改已导出标记，
///    有多少条导出多少条（含全部历史）；文件写到 `BatchOTAOfflineExports/`，**不上传云端**，
///    只保存在手机本地并调系统分享。
class CsvAutoExport extends ChangeNotifier {
  CsvAutoExport._();

  static final CsvAutoExport instance = CsvAutoExport._();

  /// 未导出达到多少条自动导出一个 CSV（默认 20）。
  static const int maxRowsBeforeExport = 20;

  /// 距第一条未导出满多久自动导出一个 CSV（默认 1 小时）。
  static const Duration maxWait = Duration(hours: 1);

  /// 各系列自动导出业务名（按系列隔离表结构，顺序固定）。
  static List<String> get knownTypes =>
      [for (final id in CsvExport.seriesIds) CsvExport.businessName(id)];

  static const int _storeVersion = 3;

  final Map<String, _TypeStore> _stores = {};
  Future<void>? _loading;
  Timer? _timer;
  Future<void> _serial = Future<void>.value();

  /// 启动时加载本地记录（含未导出状态）并开始定时检查（幂等）。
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
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      types.forEach((key, value) {
        if (key is! String || value is! Map) return;
        final rawHeader = value['header'];
        final header = rawHeader is List
            ? rawHeader.map((e) => '$e').toList()
            : <String>[];
        final rows = <_RowEntry>[];
        final rawRows = value['rows'];
        if (rawRows is List) {
          for (final r in rawRows) {
            if (r is Map) {
              // 新格式（version 3）：{cells:[...], exported:bool}
              final rawCells = r['cells'];
              if (rawCells is List) {
                rows.add(_RowEntry(
                  cells: rawCells.map((e) => e == null ? '' : '$e').toList(),
                  exported: r['exported'] == true,
                ));
              }
            } else if (r is List) {
              // 旧格式：行数组，全部视为未导出。
              rows.add(_RowEntry(
                cells: r.map((e) => e == null ? '' : '$e').toList(),
                exported: false,
              ));
            }
          }
        }
        if (rows.isEmpty) return;
        int? pendingSince =
            (value['pendingSince'] as num?)?.toInt() ??
                (value['firstAt'] as num?)?.toInt();
        if (rows.any((e) => !e.exported)) {
          pendingSince ??= nowMs;
        } else {
          pendingSince = null;
        }
        _stores[key] = _TypeStore(
          header: header,
          rows: rows,
          pendingSinceMs: pendingSince,
        );
      });
    } catch (e) {
      debugPrint('读取 CSV 本地记录失败：$e');
    }
  }

  Future<void> _save() async {
    final map = <String, dynamic>{};
    _stores.forEach((type, store) {
      if (store.rows.isEmpty) return;
      map[type] = {
        'header': store.header,
        'rows': [
          for (final r in store.rows)
            {'cells': r.cells, 'exported': r.exported},
        ],
        'pendingSince': store.pendingSinceMs,
      };
    });
    final file = await _storeFile();
    await file.writeAsString(
      jsonEncode({'version': _storeVersion, 'types': map}),
      flush: true,
    );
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

  /// 当前各类型「未导出」条数（UI 展示用）。
  Map<String, int> pendingCounts() {
    final out = <String, int>{};
    for (final t in knownTypes) {
      final store = _stores[t];
      out[t] = store == null
          ? 0
          : store.rows.where((e) => !e.exported).length;
    }
    return out;
  }

  /// 当前各类型「全部」记录条数（含已导出）。
  Map<String, int> totalCounts() {
    final out = <String, int>{};
    for (final t in knownTypes) {
      out[t] = _stores[t]?.rows.length ?? 0;
    }
    return out;
  }

  /// 把整张表（第 1 行表头，其后数据行）追加为「未导出」记录。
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
      final store = _stores.putIfAbsent(
        businessName,
        () => _TypeStore(header: List<String>.from(header), rows: []),
      );
      final master = List<String>.from(store.header);
      for (final h in header) {
        if (!master.contains(h)) master.add(h);
      }
      if (master.length != store.header.length) {
        for (final r in store.rows) {
          r.cells = _align(store.header, r.cells, master);
        }
        store.header = master;
      }
      final hadPending = store.rows.any((e) => !e.exported);
      for (final r in incoming) {
        store.rows.add(_RowEntry(
          cells: _align(header, r, master),
          exported: false,
        ));
      }
      if (!hadPending) store.pendingSinceMs = nowMs;
      // 先落盘：即使随后自动导出失败也不会丢记录。
      await _save();
      notifyListeners();
      final pendingCount = store.rows.where((e) => !e.exported).length;
      if (pendingCount >= maxRowsBeforeExport) {
        // 满 20 条：不等待 1 小时，立刻导出这批未导出记录。
        try {
          await _flushPendingUnlocked(businessName);
        } catch (e) {
          debugPrint('CSV 自动导出失败（$businessName）：$e');
        }
      }
    });
  }

  /// 自动导出该类型的「未导出」记录（满 20 条/满 1 小时/调试触发用）。
  ///
  /// 导出成功后只把这几行标记为已导出，记录保留；返回生成的文件路径列表。
  Future<List<String>> flush(String businessName, {bool share = false}) {
    return _locked(() async {
      await _ensureLoaded();
      return _flushPendingUnlocked(businessName, share: share);
    });
  }

  /// 手动（离线）导出该类型「全部记录」（含之前已自动导出过的），写成一个 CSV。
  ///
  /// 离线导出不上传云端、不改变任何「已导出」标记；有多少条导多少条。
  Future<List<String>> exportOfflineAll(String businessName, {bool share = false}) {
    return _locked(() async {
      await _ensureLoaded();
      return _exportOfflineAllUnlocked(businessName, share: share);
    });
  }

  /// 手动（离线）把全部类型的所有记录各导出一个 CSV（更多页调试按钮用）。
  Future<List<String>> exportOfflineAllTypes({bool share = false}) {
    return _locked(() async {
      await _ensureLoaded();
      final types = <String>{...knownTypes, ..._stores.keys}.toList();
      final files = <String>[];
      for (final type in types) {
        try {
          files.addAll(await _exportOfflineAllUnlocked(type, share: share));
        } catch (e) {
          debugPrint('CSV 离线全部导出失败（$type）：$e');
        }
      }
      return files;
    });
  }

  /// 手动（离线）导出任意表格（如「导出这张表格」），不改变已导出标记、不上传。
  Future<List<String>> exportOfflineRows(
    String businessName,
    List<List<dynamic>> table, {
    bool share = false,
  }) {
    return _locked(() async {
      await _ensureLoaded();
      if (table.isEmpty) return const [];
      final header = table.first.map((e) => '$e').toList();
      final rows = table
          .skip(1)
          .map((r) => r.map((e) => e == null ? '' : '$e').toList())
          .toList();
      if (rows.isEmpty) return const [];
      final path = await CsvExport.writeCsv(
        businessName: businessName,
        table: [
          List<dynamic>.from(header),
          for (final r in rows) List<dynamic>.from(r),
        ],
        share: share,
        upload: false,
      );
      return [path];
    });
  }

  /// 用剩余的全部记录重置某类型（删除某张表格后同步），尽量保留每行的已导出状态。
  Future<void> replaceTypeRows(
    String businessName,
    List<List<dynamic>> table,
  ) {
    return _locked(() async {
      await _ensureLoaded();
      if (table.isEmpty) {
        _stores.remove(businessName);
        await _save();
        notifyListeners();
        return;
      }
      final header = table.first.map((e) => '$e').toList();
      final incoming = table
          .skip(1)
          .map((r) => r.map((e) => e == null ? '' : '$e').toList())
          .toList();
      final old = _stores[businessName];
      final exportedFlags = <String, List<bool>>{};
      if (old != null) {
        for (final r in old.rows) {
          final aligned = _align(old.header, r.cells, header);
          (exportedFlags[_rowKey(aligned)] ??= <bool>[]).add(r.exported);
        }
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final newRows = <_RowEntry>[];
      for (final cells in incoming) {
        final list = exportedFlags[_rowKey(cells)];
        final exported = list != null && list.isNotEmpty
            ? list.removeAt(0)
            : false;
        newRows.add(_RowEntry(cells: cells, exported: exported));
      }
      final hasPending = newRows.any((e) => !e.exported);
      _stores[businessName] = _TypeStore(
        header: header,
        rows: newRows,
        pendingSinceMs: hasPending ? (old?.pendingSinceMs ?? nowMs) : null,
      );
      await _save();
      notifyListeners();
      // 迁移/重建一次性带入大量未导出行时，立即先导出一批（20 条）；
      // 剩余的由定时检查每 20 秒继续下一批，直到全部导出。
      if (newRows.where((e) => !e.exported).length >= maxRowsBeforeExport) {
        try {
          await _flushPendingUnlocked(businessName);
        } catch (e) {
          debugPrint('CSV 重建后导出失败（$businessName）：$e');
        }
      }
    });
  }

  /// 删除该类型最后写入的一行（「删除最新一行」同步用）。
  Future<void> removeLastRow(String businessName) {
    return _locked(() async {
      await _ensureLoaded();
      final store = _stores[businessName];
      if (store == null || store.rows.isEmpty) return;
      store.rows.removeLast();
      if (!store.rows.any((e) => !e.exported)) store.pendingSinceMs = null;
      if (store.rows.isEmpty) _stores.remove(businessName);
      await _save();
      notifyListeners();
    });
  }

  /// 从该类型记录里删除与给定表格匹配的行（用户「清空结果」同步用）。
  Future<void> removeRows(
    String businessName,
    List<List<dynamic>> table,
  ) {
    return _locked(() async {
      await _ensureLoaded();
      if (table.length <= 1) return;
      final store = _stores[businessName];
      if (store == null || store.rows.isEmpty) return;
      final remaining = <String, int>{};
      for (final r in table.skip(1)) {
        final k = _rowKey(r.map((e) => e == null ? '' : '$e').toList());
        remaining[k] = (remaining[k] ?? 0) + 1;
      }
      store.rows.removeWhere((entry) {
        final left = remaining[_rowKey(entry.cells)];
        if (left == null || left <= 0) return false;
        remaining[_rowKey(entry.cells)] = left - 1;
        return true;
      });
      if (!store.rows.any((e) => !e.exported)) store.pendingSinceMs = null;
      if (store.rows.isEmpty) _stores.remove(businessName);
      await _save();
      notifyListeners();
    });
  }

  /// 清空该类型全部记录（用户点「清空/删除全部」同步用）。
  Future<void> clearType(String businessName) {
    return _locked(() async {
      await _ensureLoaded();
      if (_stores.remove(businessName) == null) return;
      await _save();
      notifyListeners();
    });
  }

  Future<List<String>> _flushPendingUnlocked(
    String businessName, {
    bool share = false,
  }) async {
    final store = _stores[businessName];
    if (store == null) return const [];
    final allPending = store.rows.where((e) => !e.exported).toList();
    if (allPending.isEmpty) return const [];
    // 每次最多导出一批（默认 20 条）成一个 CSV：
    // 正常流程 pending 不会超过 20；若历史迁移等导致积压，
    // 剩余行保持“未导出”，由下一轮定时检查继续按每批 20 条导出。
    final pending = allPending.length > maxRowsBeforeExport
        ? allPending.sublist(0, maxRowsBeforeExport)
        : allPending;
    final table = <List<dynamic>>[
      List<dynamic>.from(store.header),
      for (final row in pending) List<dynamic>.from(row.cells),
    ];
    final path = await CsvExport.writeOnly(
      businessName: businessName,
      table: table,
    );
    // 文件写成功后才标记已导出，写失败保持未导出待下一轮重试（不丢、不重）。
    for (final row in pending) {
      row.exported = true;
    }
    if (pending.length < allPending.length) {
      // 还有积压未导出：计时回拨到已超时，下一轮定时检查立刻继续下一批。
      store.pendingSinceMs =
          DateTime.now().millisecondsSinceEpoch - maxWait.inMilliseconds;
    } else {
      store.pendingSinceMs = null;
    }
    await _save();
    notifyListeners();
    if (share) {
      await CsvExport.shareFile(path, subject: businessName);
    }
    return [path];
  }

  /// 离线全量导出：写 `BatchOTAOfflineExports/`，不改已导出标记、不上传云端。
  Future<List<String>> _exportOfflineAllUnlocked(
    String businessName, {
    bool share = false,
  }) async {
    final store = _stores[businessName];
    if (store == null || store.rows.isEmpty) return const [];
    final table = <List<dynamic>>[
      List<dynamic>.from(store.header),
      for (final row in store.rows) List<dynamic>.from(row.cells),
    ];
    final path = await CsvExport.writeCsv(
      businessName: businessName,
      table: table,
      share: share,
      upload: false,
    );
    return [path];
  }

  Future<void> _flushExpired() async {
    await _locked(() async {
      await _ensureLoaded();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final expired = <String>[];
      _stores.forEach((type, store) {
        final hasPending = store.rows.any((e) => !e.exported);
        final since = store.pendingSinceMs;
        if (!hasPending || since == null) return;
        if (nowMs - since >= maxWait.inMilliseconds) expired.add(type);
      });
      for (final type in expired) {
        try {
          await _flushPendingUnlocked(type);
        } catch (e) {
          debugPrint('CSV 定时导出失败（$type）：$e');
        }
      }
    });
  }

  static String _rowKey(List<String> cells) => cells.join('\u001f');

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
