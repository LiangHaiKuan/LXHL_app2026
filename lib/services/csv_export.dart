import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../common/common_services.dart';
import '../common/csv_upload/csv_format.dart';
import '../core/device_identity.dart';

/// App 层 CSV 导出统一入口。
///
/// 所有测试模块产生的 CSV 都走这里：
/// - 按架构文档 §6.5 写 `#meta`（schema=2）+ 表头 + 数据，UTF-8 带 BOM；
/// - 文件名 `{中文业务名}_{yyyyMMdd_HHmmss}.csv`，时间戳与 `created` 一致；
/// - 统一保存到 `{App 文档目录}/C3Records/`，并登记到通用模块 CSV 自动上传库，
///   由它每 10 分钟自动上传到云端 `{app}/CSV/{YYYY-MM}/`。
class CsvExport {
  const CsvExport._();

  /// 本 App 所有导出 CSV 的统一本地目录名。
  static const String recordsDirName = 'C3Records';

  // 各测试模块固定中文业务名（架构文档：App 代码里写死的固定中文名）。
  static const String businessPcbTest = 'PCB测试记录';
  static const String businessAging = '老化验收记录';
  static const String businessShip = '发货整备记录';
  static const String businessStopRecording = '停止录音操作记录';
  static const String businessBatchSignal = '整批信号分析';
  static const String businessBatchCommand = '整批指令下发记录';
  static const String businessCommand = 'C3指令记录';
  static const String businessAllCommand = 'C3全部指令记录';

  /// 统一的 CSV 落盘目录（`{文档目录}/C3Records`）。
  static Future<Directory> outputDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/$recordsDirName');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 启动时把输出目录登记到 CSV 自动上传库（幂等）。
  static Future<void> registerOutputDirectory() async {
    final dir = await outputDirectory();
    await CommonServices.instance.csvUpload.registerDirectory(dir.path);
  }

  /// 只写 CSV 文件（自动定时导出用，不弹系统分享）。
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
    );
  }

  /// 写文件并调系统分享（手动导出按钮用）。
  static Future<String> writeAndShare({
    required String businessName,
    required List<List<dynamic>> table,
    DateTime? createdAt,
  }) {
    return writeCsv(
      businessName: businessName,
      table: table,
      createdAt: createdAt,
      share: true,
    );
  }

  /// 写文件（文件名带秒级时间戳，同秒重名自动顺延一秒保证不覆盖），
  /// 并登记目录交给定时任务自动上传；[share] 为 true 时额外调系统分享。
  static Future<String> writeCsv({
    required String businessName,
    required List<List<dynamic>> table,
    DateTime? createdAt,
    bool share = false,
  }) async {
    final now = createdAt ?? DateTime.now();
    final dir = await outputDirectory();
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

    // 登记目录（重复登记会自动去重）；失败不影响导出/分享。
    try {
      await CommonServices.instance.csvUpload.registerDirectory(dir.path);
    } catch (e) {
      debugPrint('CSV 目录登记失败：$e');
    }

    if (share) {
      await shareFile(file.path, subject: '${CsvFormat.cleanBusinessName(businessName)} ${CsvFormat.timestamp(when)}');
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
