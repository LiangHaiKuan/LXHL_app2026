import 'dart:async';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../common_config.dart';
import '../webdav/dav_client.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';
import 'csv_upload_ledger.dart';
import 'csv_upload_models.dart';

/// CSV 表格自动上传库接口（App 层唯一调用入口）。
///
/// 职责边界：
/// - App 层用 [registerDirectory] 登记「会产生 CSV 的目录」（可在多处调用）；
/// - 库每 [interval]（默认 10 分钟）自动扫描已登记目录（含子目录）里的 `.csv`；
/// - 上传到云端 `{app}/CSV/{YYYY-MM}/`，同名自动加 `_01/_02` 防覆盖；
/// - 本地维护 CSV 上传记录表（[loadLedger] / [ledgerFilePath]），已上传且未变化的不重传，
///   失败的下次自动重试；**不删除本地 CSV 文件**，也不解析 CSV 内容。
///
/// 默认开启（[enabled] 初始为 true）；调用 [start]/[registerDirectory] 时即开始计时。
abstract class CsvUploadService {
  /// 自动检查间隔，默认 10 分钟。
  Duration get interval;

  /// 自动上传开关（默认开，持久化到本地）。
  bool get enabled;

  /// 是否已启动定时器。
  bool get isStarted;

  /// 启动后台定时检查（幂等；开关为开时立刻扫一次）。
  Future<void> start();

  /// 打开/关闭自动上传；关闭后只停定时器，手动 [scanAndUpload] 仍可用。
  Future<void> setEnabled(bool value);

  /// 登记一个会产生 CSV 的本地目录；重复登记自动去重，并立即触发一次检查。
  Future<void> registerDirectory(String directoryPath);

  /// 取消登记目录。
  Future<void> unregisterDirectory(String directoryPath);

  /// 已登记目录列表。
  Future<List<String>> registeredDirectories();

  /// 立刻扫描并上传（也会被 10 分钟定时器自动调用）。
  Future<CsvUploadScanResult> scanAndUpload();

  /// 读取上传记录表（哪些传了、哪些失败/待传）。
  Future<List<CsvUploadRecord>> loadLedger();

  /// 上传记录表在本地的文件路径（CSV 表格）。
  Future<String> ledgerFilePath();
}

/// 基于坚果云 WebDAV 的默认实现。
class WebDavCsvUploadService implements CsvUploadService {
  WebDavCsvUploadService({
    required this.dav,
    required this.config,
    Duration? interval,
  }) : interval = interval ?? const Duration(minutes: 10);

  final DavClient dav;
  final CommonConfig config;

  @override
  final Duration interval;

  static const String _enabledKey = 'common_csv_upload_enabled_v1';
  static const String _dirsKey = 'common_csv_upload_dirs_v1';

  SharedPreferences? _prefs;
  CsvUploadLedger? _ledger;
  Future<void>? _readyFuture;
  Timer? _timer;
  bool _started = false;
  bool _enabled = true;
  bool _scanning = false;
  CsvUploadScanResult? _lastResult;

  @override
  bool get enabled => _enabled;

  @override
  bool get isStarted => _started;

  Future<void> _ensureReady() => _readyFuture ??= _doEnsureReady();

  Future<void> _doEnsureReady() async {
    final prefs = await SharedPreferences.getInstance();
    final ledger = await CsvUploadLedger.open();
    _prefs = prefs;
    _ledger = ledger;
    _enabled = prefs.getBool(_enabledKey) ?? true;
  }

  @override
  Future<void> start() async {
    await _ensureReady();
    if (_started) {
      _syncTimer();
      return;
    }
    _started = true;
    _syncTimer();
    if (_enabled) _triggerScan();
  }

  void _triggerScan() {
    unawaited(_safeScan());
  }

  Future<void> _safeScan() async {
    try {
      await scanAndUpload();
    } catch (_) {
      // 后台定时扫描失败不抛到 Zone，下一轮继续。
    }
  }

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    if (!_started || !_enabled) return;
    _timer = Timer.periodic(interval, (_) => _triggerScan());
  }

  @override
  Future<void> setEnabled(bool value) async {
    await _ensureReady();
    _enabled = value;
    await _prefs!.setBool(_enabledKey, value);
    if (!_started && value) {
      await start();
      return;
    }
    _syncTimer();
    if (value) _triggerScan();
  }

  @override
  Future<void> registerDirectory(String directoryPath) async {
    final normalized = _normalizeDirectory(directoryPath);
    if (normalized.isEmpty) {
      throw const CommonModuleException('CSV 登记目录不能为空');
    }
    await _ensureReady();
    final dirs = List<String>.from(_prefs!.getStringList(_dirsKey) ?? const []);
    if (!dirs.contains(normalized)) {
      dirs.add(normalized);
      await _prefs!.setStringList(_dirsKey, dirs);
    }
    final wasStarted = _started;
    await start();
    if (wasStarted) _triggerScan();
  }

  @override
  Future<void> unregisterDirectory(String directoryPath) async {
    final normalized = _normalizeDirectory(directoryPath);
    await _ensureReady();
    final dirs = List<String>.from(_prefs!.getStringList(_dirsKey) ?? const []);
    if (dirs.remove(normalized)) {
      await _prefs!.setStringList(_dirsKey, dirs);
    }
  }

  @override
  Future<List<String>> registeredDirectories() async {
    await _ensureReady();
    return List<String>.from(_prefs!.getStringList(_dirsKey) ?? const []);
  }

  @override
  Future<CsvUploadScanResult> scanAndUpload() async {
    await _ensureReady();
    if (_scanning) {
      return _lastResult ?? CsvUploadScanResult.empty(DateTime.now());
    }
    _scanning = true;
    final startedAt = DateTime.now();
    var scanned = 0;
    var uploaded = 0;
    var failed = 0;
    var skipped = 0;
    final errors = <String>[];
    try {
      final ledger = _ledger!;
      final records = await ledger.load();
      final dirs = await registeredDirectories();

      final files = <File>[];
      for (final d in dirs) {
        final dir = Directory(d);
        if (!await dir.exists()) continue;
        try {
          await for (final entity
              in dir.list(recursive: true, followLinks: false)) {
            if (entity is File && entity.path.toLowerCase().endsWith('.csv')) {
              files.add(entity);
            }
          }
        } catch (e) {
          errors.add('扫描目录失败 $d：${_describe(e)}');
        }
      }
      files.sort((a, b) => a.path.compareTo(b.path));

      final existingByDir = <String, Set<String>>{};
      for (final file in files) {
        scanned++;
        final localPath = file.path;
        FileStat? stat;
        try {
          stat = await file.stat();
          if (stat.type != FileSystemEntityType.file) {
            skipped++;
            continue;
          }
          final size = stat.size;
          final modified = stat.modified.millisecondsSinceEpoch;
          final old = records[localPath];
          if (old != null &&
              old.status == CsvUploadStatus.uploaded &&
              old.sizeBytes == size &&
              old.modifiedMillis == modified) {
            // 已上传且本地文件未变化：不重复上传。
            skipped++;
            continue;
          }

          records[localPath] = CsvUploadRecord(
            localPath: localPath,
            sizeBytes: size,
            modifiedMillis: modified,
            status: CsvUploadStatus.pending,
            remotePath: old?.remotePath ?? '',
            error: '',
            updatedAt: DateTime.now().toIso8601String(),
          );

          final bytes = await file.readAsBytes();
          final after = await file.stat();
          if (after.size != size ||
              after.modified.millisecondsSinceEpoch != modified) {
            // 文件还在写入，留到下一轮再传。
            skipped++;
            await ledger.save(records);
            continue;
          }

          final month = _monthOf(DateTime.fromMillisecondsSinceEpoch(modified));
          final remoteDir = DavPaths.csvMonthDir(config.appCode, month);
          await dav.ensureDir(remoteDir);

          Set<String> existing;
          final cached = existingByDir[remoteDir];
          if (cached != null) {
            existing = cached;
          } else {
            Set<String> loaded;
            try {
              final entries = await dav.propfind(remoteDir);
              loaded = entries
                  .where((e) => !e.isDirectory)
                  .map((e) => e.name)
                  .toSet();
            } on DavException catch (e) {
              if (e.statusCode == 404) {
                loaded = <String>{};
              } else {
                rethrow;
              }
            }
            existing = loaded;
            existingByDir[remoteDir] = loaded;
          }

          final remoteName = _uniqueRemoteName(_fileName(localPath), existing);
          final remotePath = '$remoteDir/$remoteName';
          await dav.putBytes(
            remotePath,
            bytes,
            contentType: 'text/csv; charset=utf-8',
          );
          existing.add(remoteName);
          records[localPath] = records[localPath]!.copyWith(
            status: CsvUploadStatus.uploaded,
            remotePath: remotePath,
            error: '',
            updatedAt: DateTime.now().toIso8601String(),
          );
          await ledger.save(records);
          uploaded++;
        } catch (e) {
          failed++;
          final reason = _describe(e);
          errors.add('$localPath：$reason');
          final currentStat = stat;
          if (currentStat != null) {
            final old = records[localPath];
            records[localPath] = CsvUploadRecord(
              localPath: localPath,
              sizeBytes: currentStat.size,
              modifiedMillis: currentStat.modified.millisecondsSinceEpoch,
              status: CsvUploadStatus.failed,
              remotePath: old?.remotePath ?? '',
              error: reason,
              updatedAt: DateTime.now().toIso8601String(),
            );
            try {
              await ledger.save(records);
            } catch (_) {
              // 记录表写入失败不影响本轮其它文件上传。
            }
          }
        }
      }
      final result = CsvUploadScanResult(
        startedAt: startedAt,
        scanned: scanned,
        uploaded: uploaded,
        failed: failed,
        skipped: skipped,
        errors: errors,
      );
      _lastResult = result;
      return result;
    } finally {
      _scanning = false;
    }
  }

  @override
  Future<List<CsvUploadRecord>> loadLedger() async {
    await _ensureReady();
    final records = (await _ledger!.load()).values.toList();
    records.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return records;
  }

  @override
  Future<String> ledgerFilePath() async {
    await _ensureReady();
    return _ledger!.file.path;
  }

  static String _normalizeDirectory(String directoryPath) {
    final trimmed = directoryPath.trim();
    if (trimmed.isEmpty) return '';
    return Directory(trimmed).absolute.path.replaceAll(RegExp(r'[/\\]+$'), '');
  }

  static String _fileName(String path) {
    return path.replaceAll('\\', '/').split('/').last;
  }

  static String _monthOf(DateTime time) {
    return '${time.year.toString().padLeft(4, '0')}-'
        '${time.month.toString().padLeft(2, '0')}';
  }

  static String _uniqueRemoteName(String fileName, Set<String> existing) {
    if (!existing.contains(fileName)) return fileName;
    final dot = fileName.lastIndexOf('.');
    final stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    final ext = dot > 0 ? fileName.substring(dot) : '';
    for (var i = 1; i < 1000; i++) {
      final candidate = '${stem}_${i.toString().padLeft(2, '0')}$ext';
      if (!existing.contains(candidate)) return candidate;
    }
    throw const CommonModuleException('同月目录下重名文件过多，无法生成新文件名');
  }

  static String _describe(Object e) {
    if (e is CommonModuleException) return e.message;
    if (e is DavException) return 'WebDAV ${e.statusCode}：${e.message}';
    return '$e';
  }
}
