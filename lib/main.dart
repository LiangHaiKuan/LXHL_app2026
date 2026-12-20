import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'burn/burn_history.dart';
import 'common/common_services.dart';
import 'common/debug/log_bus.dart';
import 'core/app_info.dart';
import 'core/common_binding.dart';
import 'scan_input/scan_input.dart';
import 'ui/series_select_page.dart';

/// ═══════════════════════════════════════════════════════════════════
/// SN 烧录（蓝牙 SM 码烧录）。
///
/// 调试模块与通用基础模块在 `lib/common/`（9 个子库，冻结库，不在业务里改）：
/// 启动时先 [bindCommonServices] 绑定本 App 云盘目录 `SN-Burn`，
/// 再通过 `CommonServices.instance.debug` 启动日志通道。
///
/// 楼体结构：
///   一楼 选系列（自营 / T11 可用，其余占坑）
///   → 二楼 烧录方法 + 列配置 + 表格 + 记录 + 服务与指令（⑤⑥合一）
///   → 三楼 蓝牙搜索
///   → 四楼 烧录（两系列各用各的协议）
///
/// 两个可用系列**完全独立**：配置、表格、记录、协议各存各的。
/// ═══════════════════════════════════════════════════════════════════
void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      // 通用基础模块先绑定本 App 云盘目录（SN-Burn），再启动其它逻辑。
      bindCommonServices();

      final debug = CommonServices.instance.debug;
      await debug.start(
        appId: kAppId,
        appName: kAppName,
        appVersion: kAppVersion,
        branch: const String.fromEnvironment('BRANCH',
            defaultValue: '蓝牙sm码烧录'),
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

      // Release 包某个控件崩了，默认是一片灰屏 —— 现场完全没法查。
      // 换成「浅红底 + 出错原因」，截图发过来就能定位是哪一行出的问题。
      ErrorWidget.builder = (FlutterErrorDetails details) {
        return Container(
          color: const Color(0xFFFFEBEE),
          padding: const EdgeInsets.all(14),
          alignment: Alignment.topLeft,
          child: SingleChildScrollView(
            child: Text(
              '界面出错了（把这段截图发给开发）：\n\n${details.exceptionAsString()}',
              style: const TextStyle(
                color: Color(0xFFB71C1C),
                fontSize: 12,
                height: 1.45,
              ),
            ),
          ),
        );
      };

      // 先把落盘的配置读起来，进页面不用等
      ScanInput.config.load();
      ScanInput.codeLists.load();
      BurnHistory.instance.loadIfNeeded();

      runApp(const SnBurnApp());
    },
    (Object error, StackTrace stack) {
      L.e('zone', '未捕获异常：$error\n$stack');
    },
  );
}

class SnBurnApp extends StatelessWidget {
  const SnBurnApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SN烧录',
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
