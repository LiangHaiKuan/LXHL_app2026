import '../config/app_meta.dart' show kAppVersionName;

export '../config/app_meta.dart' show kAppName;

/// 应用标识常量（通用基础模块 `common_config.dart` 也读这里的应用名/版本）。
///
/// 版本号跟 `lib/config/app_meta.dart` 的 `kAppVersionName` 走，
/// 软件更新拿它和云端 `SN-Burn/update/SN-Burn-vX.Y.Z.zip` 比较。
const String kAppId = 'com.lhk.sn_burn';
const String kAppVersion = kAppVersionName;
