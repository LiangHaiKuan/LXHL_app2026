import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'common/common_services.dart';
import 'common/debug/log_bus.dart';
import 'core/app_info.dart';
import 'core/common_binding.dart';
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
      // 通用基础模块先绑定本 App 云盘目录（BLE-Batch-Send），再启动其它逻辑。
      bindCommonServices();

      final debug = CommonServices.instance.debug;
      await debug.start(
        appId: kAppId,
        appName: kAppName,
        appVersion: kAppVersion,
        branch: const String.fromEnvironment('BRANCH',
            defaultValue: '蓝牙批量下发指令'),
        buildTag: const String.fromEnvironment('BUILD_TAG', defaultValue: '0'),
        modeName: kReleaseMode ? 'release' : 'debug',
        // 日志通道：默认开（现场就靠电脑端 logview.py 收日志）；
        // 要给客户出「安静包」时加 --dart-define=LOG_IN_RELEASE=false
        enabled: kDebugMode ||
            const bool.fromEnvironment('LOG_IN_RELEASE', defaultValue: true),
        // 点击追踪只装钩子，默认不打日志，需要时到调试页打开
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

      runApp(const BatchSendApp());
    },
    (Object error, StackTrace stack) {
      L.e('zone', '未捕获异常：$error\n$stack');
    },
  );
}

/// 蓝牙批量下发指令工具。
///
/// 入口固定为「系列选择页」：每次打开 App 先选系列（不同系列 = 不同的
/// 设备连接策略 + 各自独立的蓝牙参数），选错需彻底关闭 App 重开。
class BatchSendApp extends StatelessWidget {
  const BatchSendApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kAppName,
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
