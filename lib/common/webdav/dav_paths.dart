/// 坚果云（WebDAV）路径约定，全部相对总目录 `LXHL_app_data/`。
///
/// 目录名全 ASCII；中文只允许出现在 CSV 文件名后缀，拼接 URL 时由
/// `CommonConfig.davUri` 逐段做 UTF-8 百分号编码（架构文档 §3.2 / §5）。
class DavPaths {
  const DavPaths._();

  /// 本 App 根目录，例如 `C3-4G`。
  static String appDir(String appCode) => appCode;

  /// 升级包目录：`{app}/update/`。
  static String updateDir(String appCode) => '$appCode/update';

  /// 更新记录（纯文本累计更新说明，与升级包并列在 `update/` 根下）：
  /// `{app}/update/更新记录.txt`（架构文档 §6.1 ③）。
  static String updateChangelog(String appCode) =>
      '$appCode/update/更新记录.txt';

  /// 通用配置目录：`{app}/config/`。
  static String configDir(String appCode) => '$appCode/config';

  /// 通用配置：`{app}/config/default.json`。
  static String defaultConfig(String appCode) => '$appCode/config/default.json';

  /// 本 App 的问题反馈文本：`{app}/feedback.txt`（每个 App 各自一份）。
  static String feedbackFile(String appCode) => '$appCode/feedback.txt';

  /// 可选 App 元信息：`{app}/meta.json`。
  static String metaFile(String appCode) => '$appCode/meta.json';

  /// 设备目录：`{app}/{device_id}/`。
  static String deviceDir(String appCode, String deviceId) =>
      '$appCode/$deviceId';

  /// 设备自定义配置：`{app}/{device_id}/config.json`。
  static String deviceConfig(String appCode, String deviceId) =>
      '$appCode/$deviceId/config.json';

  /// CSV 月份目录（v4.8 扁平化）：`{app}/CSV/{YYYY-MM}/`。
  static String csvMonthDir(String appCode, String month) =>
      '$appCode/CSV/$month';

  /// 共享只读目录：异常统计模块（所有 App 共用，App 只读不写）。
  static const String anomalyStatsDir = 'LXHL_anomaly_stats';

  /// 共享只读配置：异常统计问卷表（代号 -> 飞书问卷链接）。
  static const String anomalyStatsConfig = '$anomalyStatsDir/config.json';

  /// 所有 App 共用的云 TXT 文本（放在总目录下，不在任何 `appN/` 里）。
  ///
  /// 文件名按需求为中文（`云TXT文本.TXT`），拼接 URL 时走 `CommonConfig.davUri`
  /// 的逐段百分号编码；读取/写入与问题反馈同样仅手动按钮触发。
  static const String cloudTxtFile = '云TXT文本.TXT';
}
