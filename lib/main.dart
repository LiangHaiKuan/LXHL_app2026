import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'debug/debug_base.dart';
import 'ui/series_select_page.dart';

/// 调试基座参数（跟 pubspec 保持一致）。
///
/// `lib/debug/` 是独立模块，不认识本项目的任何东西 —— 名字、版本、分支
/// 全靠这里传进去。换项目时把 `lib/debug/` 整个文件夹拷走，只改下面几个常量。
const String kAppId = 'ble_batch_send';
const String kAppName = '蓝牙批量下发指令';
const String kAppVersion = '1.3.0';

void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      await DebugBase.start(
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
      if (DebugBase.running) {
        L.i('NET', '日志通道就绪：${DebugBase.address}（电脑跑 tools/logview.py 就能看到）');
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
      title: '蓝牙批量下发指令',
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
