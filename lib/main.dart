import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'common/common_services.dart';
import 'common/debug/log_bus.dart';
import 'core/app_info.dart';
import 'core/common_binding.dart';
import 'services/csv_auto_export.dart';
import 'services/csv_export.dart';
import 'ui/series_select_page.dart';

/// 启动入口。
///
/// 调试模块已收口到 `lib/common/debug/`（通用基础模块 9 号子库）：
/// 通过 `CommonServices.instance.debug` 启动，App 只传名字/版本/分支等
/// 启动参数，模块内部不认识本项目的任何业务代码。
void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      // 通用基础模块先绑定本 App 云盘目录（Batch-OTA），再启动其它逻辑。
      bindCommonServices();
      // 统一 CSV 输出目录登记到自动上传库（云端导出写完立刻上传，启动时补传）。
      await CsvExport.registerOutputDirectory();
      // CSV 自动导出队列：恢复上次未导出的数据，满 20 条 / 满 1 小时自动导出。
      await CsvAutoExport.instance.init();

      final debug = CommonServices.instance.debug;
      await debug.start(
        appId: kAppId,
        appName: kAppName,
        appVersion: kAppVersion,
        branch: const String.fromEnvironment('BRANCH', defaultValue: '批量OTA'),
        buildTag: const String.fromEnvironment('BUILD_TAG', defaultValue: '0'),
        modeName: kReleaseMode ? 'release' : 'debug',
        // 日志通道默认开；要给客户出「安静包」时加 --dart-define=LOG_IN_RELEASE=false
        enabled: kDebugMode ||
            const bool.fromEnvironment('LOG_IN_RELEASE', defaultValue: true),
        installClickTracer: true,
        installLocator: true,
        // 心跳每秒一条太吵，默认关
        // startHeartbeat: true,
      );

      L.i('BOOT', '启动 $kAppName v$kAppVersion');
      L.i('COMMON', '通用模块云盘目录：${CommonServices.instance.config.appCode}');
      if (debug.running) {
        L.i('NET', '日志通道就绪：${debug.address}（电脑跑 tools/logview.py 就能看到）');
      } else {
        L.w('BOOT', '日志通道未开启');
      }

      runApp(const OtaApp());
    },
    (Object error, StackTrace stack) {
      L.e('zone', '未捕获异常：$error\n$stack');
    },
  );
}

/// 多系列批量 OTA 工具。
/// 入口固定为「系列选择页」：每次打开 App 先选系列，选错需彻底关闭 App 重开。
class OtaApp extends StatelessWidget {
  const OtaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '批量OTA升级工具',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1976D2),
        useMaterial3: true,
        brightness: Brightness.light,
      ),
      home: const SeriesSelectPage(),
    );
  }
}
