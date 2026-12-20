import 'dart:async';

import '../common/common_config.dart';
import '../common/common_services.dart';

/// 通用基础模块（`lib/common/`）接入本 App 的唯一配置点。
/// `lib/common/` 当作冻结库使用：以后换项目不修改库内任何文件，
/// 只改这里的 [kCommonAppCode]（指向坚果云 `LXHL_app_data/` 下本 App 的目录名）。
///
/// 用户已在坚果云建好目录：`BLE-Debug-Assistant`（即云盘 `LXHL_app_data/BLE-Debug-Assistant/`）。
const String kCommonAppCode = 'BLE-Debug-Assistant';

CommonConfig buildCommonConfig() {
  return const CommonConfig(appCode: kCommonAppCode);
}

/// 把通用模块全局服务绑定到本 App 配置；runApp 之前调用一次。
void bindCommonServices() {
  CommonServices.configure(buildCommonConfig());
  unawaited(CommonServices.instance.csvUpload.start());
}
