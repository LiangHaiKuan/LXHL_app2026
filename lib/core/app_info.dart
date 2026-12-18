/// 应用标识常量。
///
/// 单独放一个文件，避免 `main.dart` 和 `widgets/version_dialog.dart`
/// 互相 import 形成循环依赖。
const String kAppId = String.fromEnvironment(
  'APP_ID',
  defaultValue: 'c3_4g_production_tool',
);
const String kAppName = 'C3-4G量产工具';
// 版本号跟着云端编译的 --dart-define=APP_VERSION 走（未传时默认 1.0.0）；
// 软件更新拿它和云端 {app}/update/{app}-vX.Y.Z.zip 比较。
const String kAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '1.0.0',
);
