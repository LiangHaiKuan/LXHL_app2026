/// 【兼容入口】旧的 `data/api_client.dart` 只剩一行转发。
///
/// 真正的实现已经搬到 `lib/api/`（说明见 `lib/api/README.md`）。
/// 保留这个文件是为了让历史 import 不用改：
///
/// ```dart
/// import '../data/api_client.dart';   // 仍然可用（包含全部常量）
/// import '../api/api.dart';          // 新代码请用这个
/// ```
///
/// 平台换接口时**不要改这个文件**。
library;

export '../api/api.dart';
