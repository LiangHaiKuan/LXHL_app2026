import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../common/common_services.dart';
import '../common/csv_upload/csv_format.dart';
import '../core/device_identity.dart';
import '../series/product_series.dart';

/// App 层 CSV 导出统一入口（严格区分「云端导出」与「离线导出」）。
///
/// 逻辑与 C3-4G 量产工具一致：
/// 所有 CSV 都按架构文档 §6.5 写 `#meta`（schema=2）+ 表头 + 数据，UTF-8 带 BOM，
/// 文件名 `{中文业务名}_{yyyyMMdd_HHmmss}.csv`（同秒重名顺延 1 秒）。
/// - **云端导出**（自动导出/上传云端）：写到 `{文档目录}/BatchOTARecords/`，
///   写完立刻登记 CSV 自动上传库并触发同步上传 `{app}/CSV/{YYYY-MM}/`；
/// - **离线导出**（手动按钮）：写到 `{文档目录}/BatchOTAOfflineExports/`，
///   不登记、不上传云端，只保存在手机本地并调系统分享。
class CsvExport {
  const CsvExport._();

  /// 云端导出 CSV 的统一本地目录名（已登记自动上传）。
  static const String recordsDirName = 'BatchOTARecords';

  /// 离线（手动按钮）导出 CSV 的本地目录名（不登记自动上传）。
  static const String offlineDirName = 'BatchOTAOfflineExports';

  /// 本工程全部产品系列 id（直接取产品系列定义，新增系列自动包含）。
  static List<String> get seriesIds =>
      [for (final s in kProductSeriesList) s.id];

  /// 各系列 CSV 业务名（按系列隔离，避免不同表结构混在同一队列/文件里）。
  static String businessName(String seriesId) => '${seriesId}升级记录';

  /// 统一的 CSV 落盘目录（`{文档目录}/BatchOTARecords`）。
  static Future<Directory> outputDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    return _ensureDir('${docs.path}/$recordsDirName');
  }

  /// 离线导出目录（`{文档目录}/BatchOTAOfflineExports`，不登记自动上传）。
  static Future<Directory> offlineDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    return _ensureDir('${docs.path}/$offlineDirName');
  }

  static Future<Directory> _ensureDir(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 启动时把输出目录登记到 CSV 自动上传库（幂等）。
  static Future<void> registerOutputDirectory() async {
    final dir = await outputDirectory();
    await CommonServices.instance.csvUpload.registerDirectory(dir.path);
  }

  /// 云端导出：只写 CSV 文件（自动导出用，不弹系统分享），写完立刻触发上传。
  static Future<String> writeOnly({
    required String businessName,
    required List<List<dynamic>> table,
    DateTime? createdAt,
  }) {
    return writeCsv(
      businessName: businessName,
      table: table,
      createdAt: createdAt,
      share: false,
      upload: true,
    );
  }

  /// 写文件并调系统分享（[upload] 为 false 即离线导出，不登记不上传）。
  static Future<String> writeAndShare({
    required String businessName,
    required List<List<dynamic>> table,
    DateTime? createdAt,
    bool upload = true,
  }) {
    return writeCsv(
      businessName: businessName,
      table: table,
      createdAt: createdAt,
      share: true,
      upload: upload,
    );
  }

  /// 写文件（文件名带秒级时间戳，同秒重名自动顺延一秒保证不覆盖）。
  ///
  /// [upload] 为 true：云端导出，写 `BatchOTARecords/` 并立刻登记/触发上传；
  /// [upload] 为 false：离线导出，写 `BatchOTAOfflineExports/`，不登记不上传。
  /// [share] 为 true 时额外调系统分享。
  static Future<String> writeCsv({
    required String businessName,
    required List<List<dynamic>> table,
    DateTime? createdAt,
    bool share = false,
    bool upload = true,
  }) async {
    final now = createdAt ?? DateTime.now();
    final dir = upload ? await outputDirectory() : await offlineDirectory();
    var when = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
      now.second,
    );
    var file = File('${dir.path}/${CsvFormat.fileName(businessName, when)}');
    while (await file.exists()) {
      when = when.add(const Duration(seconds: 1));
      file = File('${dir.path}/${CsvFormat.fileName(businessName, when)}');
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
    await file.writeAsString('\uFEFF$content', flush: true);

    // 云端导出：登记目录并立刻触发上传；离线导出不登记、不上传。
    if (upload) {
      try {
        await CommonServices.instance.csvUpload.registerDirectory(dir.path);
      } catch (e) {
        debugPrint('CSV 目录登记失败：$e');
      }
    }

    if (share) {
      await shareFile(
        file.path,
        subject:
            '${CsvFormat.cleanBusinessName(businessName)} ${CsvFormat.timestamp(when)}',
      );
    }
    return file.path;
  }

  /// 调系统分享一个已写好的 CSV 文件；失败只记日志不抛出。
  static Future<void> shareFile(String path, {String? subject}) async {
    try {
      await Share.shareXFiles([XFile(path)], subject: subject);
    } catch (e) {
      debugPrint('CSV 分享失败：$e');
    }
  }
}
