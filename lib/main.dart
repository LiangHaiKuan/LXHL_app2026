import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'debug/debug_base.dart';
import 'ui/series_select_page.dart';

/// 调试基座参数（跟 pubspec 保持一致）。
///
/// `lib/debug/` 是独立模块，不认识本项目的任何东西 —— 名字、版本、分支
/// 全靠这里传进去。换项目时把 `lib/debug/` 整个文件夹拷走，只改下面几个常量。
const String kAppId = 'com.xyris.a4_ota_demo';
const String kAppName = '批量OTA升级工具';
const String kAppVersion = '1.0.0';

void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      await DebugBase.start(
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
      if (DebugBase.running) {
        L.i('NET', '日志通道就绪：${DebugBase.address}（电脑跑 tools/logview.py 就能看到）');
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
