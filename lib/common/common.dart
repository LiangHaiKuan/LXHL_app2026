/// 通用基础模块统一导出入口。
///
/// 包含三个所有 App 通用的功能（每个功能都有独立页面，入口统一在「更多」页）：
/// 1. 软件更新（含内测版本密码解锁 -> 发现并下载其他系列 App）
/// 2. 问题反馈（每个 App 自己的 `{app}/feedback.txt`）
/// 3. 异常调查统计表（共享只读 `LXHL_anomaly_stats/config.json` 问卷表）
library;

export 'anomaly_stats/anomaly_stats_models.dart';
export 'anomaly_stats/anomaly_stats_service.dart';
export 'common_services.dart';
export 'config/common_config.dart';
export 'feedback/feedback_service.dart';
export 'update/native_apk_installer.dart';
export 'update/update_models.dart';
export 'update/update_service.dart';
export 'webdav/dav_client.dart';
export 'webdav/dav_models.dart';
export 'webdav/dav_paths.dart';
export 'webdav/http_dav_client.dart';
