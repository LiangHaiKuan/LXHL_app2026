import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'common/common_services.dart';
import 'common/debug/log_bus.dart';
import 'core/app_info.dart';
import 'core/common_binding.dart';
import 'pages/scan_page.dart';

void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      // 通用基础模块先绑定本 App 云盘目录（BLE-Debug-Assistant）。
      bindCommonServices();

      final debug = CommonServices.instance.debug;
      await debug.start(
        appId: kAppId,
        appName: kAppName,
        appVersion: kAppVersion,
        branch: const String.fromEnvironment('BRANCH', defaultValue: 'Ble调试助手'),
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

      runApp(const BleToolApp());
    },
    (Object error, StackTrace stack) {
      L.e('zone', '未捕获异常：$error\n$stack');
    },
  );
}

class BleToolApp extends StatelessWidget {
  const BleToolApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BLE调试助手',
      debugShowCheckedModeBanner: false,
      // 中文本地化：长按文本的选择菜单（复制/粘贴/全选）显示中文
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFF57C00),
          primary: const Color(0xFFF57C00),
        ),
        scaffoldBackgroundColor: const Color(0xFFF2F2F2),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFF57C00),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        checkboxTheme: CheckboxThemeData(
          fillColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected)
                ? const Color(0xFFF57C00)
                : Colors.transparent,
          ),
          side: const BorderSide(color: Colors.grey, width: 2),
        ),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected)
                ? const Color(0xFFF57C00)
                : Colors.grey,
          ),
          trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected)
                ? const Color(0xFFF57C00).withAlpha(80)
                : Colors.grey.withAlpha(60),
          ),
        ),
      ),
      home: const ScanPage(),
    );
  }
}
