import 'package:csv/csv.dart';

/// CSV 文件内容与命名规范（架构文档 §6.5，v4.8 / schema=2）。
///
/// 硬规则：第 1 行 `#meta` 系统元数据 → 第 2 行表头 → 第 3 行起数据行；
/// 文件编码 UTF-8 带 BOM（由写文件方在内容前加 `\uFEFF`）；
/// 文件名 `{中文业务名}_{yyyyMMdd_HHmmss}.csv`，时间戳与 `created` 一致。
class CsvMeta {
  const CsvMeta({
    required this.app,
    required this.appVersion,
    required this.device,
    required this.phoneModel,
    required this.created,
    this.timezone = '',
  });

  /// 产生该 CSV 的 App 云盘目录名（如 `C3-4G`）。
  final String app;

  /// App 版本号，与 APK versionName 一致。
  final String appVersion;

  /// device_id：手机型号 ASCII 清洗值（与设备目录一致）。
  final String device;

  /// 手机原始型号（`android.os.Build.MODEL`，不清洗）。
  final String phoneModel;

  /// 生成时间（手机本地时间，到秒）；文件名时间戳与它一致。
  final DateTime created;

  /// 时区偏移，留空时按 [created] 自动计算（如 `+08:00`）。
  final String timezone;

  /// 生成第 1 行 `#meta` 元数据行（字段顺序固定，新字段只能追加在末尾）。
  String toLine() {
    final tz = timezone.trim().isEmpty
        ? CsvFormat.timezoneOffset(created)
        : timezone.trim();
    return [
      '#meta',
      'schema=${CsvFormat.schema}',
      'app=${CsvFormat.cleanMetaValue(app)}',
      'app_version=${CsvFormat.cleanMetaValue(appVersion)}',
      'device=${CsvFormat.cleanMetaValue(device)}',
      'phone_model=${CsvFormat.cleanMetaValue(phoneModel)}',
      'created=${CsvFormat.timestamp(created)}',
      'timezone=${CsvFormat.cleanMetaValue(tz)}',
    ].join(',');
  }
}

/// CSV 内容/文件名模板函数（所有 CSV 导出统一走这里，不要各写各的）。
class CsvFormat {
  const CsvFormat._();

  /// 元数据行格式版本（v4.8 起为 2）。
  static const int schema = 2;

  /// 生成 `{table}` 的完整 CSV 文本：`#meta` 行 + 表头行 + 数据行。
  ///
  /// [table] 第 1 行必须是表头，其余为数据行；表头/数据按 RFC 4180 转义。
  /// 返回值不带 BOM，写文件时由调用方加 `\uFEFF`。
  static String build({
    required List<List<dynamic>> table,
    required CsvMeta meta,
  }) {
    final buffer = StringBuffer(meta.toLine());
    if (table.isNotEmpty) {
      buffer.write('\r\n');
      buffer.write(const ListToCsvConverter().convert(table));
    }
    return buffer.toString();
  }

  /// 文件名：`{中文业务名}_{yyyyMMdd_HHmmss}.csv`。
  static String fileName(String businessName, DateTime createdAt) {
    return '${cleanBusinessName(businessName)}_${timestamp(createdAt)}.csv';
  }

  /// 中文业务名清洗：去掉路径非法字符与首尾空格，限制 30 字。
  static String cleanBusinessName(String raw) {
    var name = raw.replaceAll(RegExp(r'[/\\:*?"<>|\r\n]'), '').trim();
    if (name.isEmpty) name = '记录';
    if (name.length > 30) name = name.substring(0, 30).trim();
    return name;
  }

  /// `#meta` 各值禁止半角逗号、双引号、换行，统一替换成空格。
  static String cleanMetaValue(String raw) {
    return raw.replaceAll(RegExp(r'[,"\r\n]'), ' ').trim();
  }

  /// 秒级时间戳：`yyyyMMdd_HHmmss`（手机本地时间）。
  static String timestamp(DateTime t) {
    String p(int v, [int n = 2]) => v.toString().padLeft(n, '0');
    return '${p(t.year, 4)}${p(t.month)}${p(t.day)}_'
        '${p(t.hour)}${p(t.minute)}${p(t.second)}';
  }

  /// 时区偏移：`+08:00`。
  static String timezoneOffset(DateTime t) {
    final offset = t.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final minutes = offset.inMinutes.abs();
    final hh = (minutes ~/ 60).toString().padLeft(2, '0');
    final mm = (minutes % 60).toString().padLeft(2, '0');
    return '$sign$hh:$mm';
  }
}
