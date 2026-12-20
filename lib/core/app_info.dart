import '../config/app_meta.dart' as meta;

/// 应用标识常量（通用基础模块 `common_config.dart` 读这里的应用名/版本）。
///
/// 版本号唯一来源是 `lib/config/app_meta.dart`（与 `pubspec.yaml` 的
/// `version:` 保持同步），软件更新拿它和云端
/// `BLE-Batch-Send/update/BLE-Batch-Send-vX.Y.Z.zip` 比较。
const String kAppId = 'com.lhk.ble_batch_send';
const String kAppName = meta.kAppName;
const String kAppVersion = meta.kAppVersionName;
