import 'dart:async';

import '../common/common_config.dart';
import '../common/common_services.dart';

/// 通用基础模块（`lib/common/`）接入本 App 的唯一配置点。
///
/// `lib/common/` 当作冻结库使用：以后换项目不修改库内任何文件，
/// 只改这里的 [kCommonAppCode]（指向坚果云 `LXHL_app_data/` 下本 App 的
/// 目录名），并在 `main.dart` 启动时调用 [bindCommonServices]。
///
/// 升级包按 `{目录名}-vX.Y.Z.zip` 匹配，因此本常量必须与云盘目录名完全一致：
/// 本 App 目录为 `BLE-Batch-Send`（即云盘 `LXHL_app_data/BLE-Batch-Send/`）。
const String kCommonAppCode = 'BLE-Batch-Send';

/// 本 App 的通用模块配置（目录名指向 [kCommonAppCode]）。
CommonConfig buildCommonConfig() {
  return const CommonConfig(appCode: kCommonAppCode);
}

/// 把通用模块全局服务绑定到本 App 配置；在 `runApp` 之前调用一次。
///
/// 同时启动「CSV 表格自动上传」库（默认开关打开，云端导出写完立刻上传）。
void bindCommonServices() {
  CommonServices.configure(buildCommonConfig());
  unawaited(CommonServices.instance.csvUpload.start());
}
