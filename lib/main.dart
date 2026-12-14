import 'dart:async';

import 'package:flutter/material.dart';

import 'core/env.dart';
import 'debug/click_tracer.dart';
import 'debug/crash_store.dart';
import 'debug/locator.dart';
import 'debug/log_bus.dart';
import 'debug/log_server.dart';
import 'scan_input/scan_input.dart';
import 'ui/series_select_page.dart';

/// ═══════════════════════════════════════════════════════════════════
/// 设备工具基座（底座）。
///
/// 楼体结构固定：
///   一楼 选系列  →  房间 ①扫码输入 ②蓝牙连接 ③业务区（装修）
///
/// 底座只做「选系列 / 输入码 / 连蓝牙」三件确定的事，
/// 各系列具体干什么活，全部集中在 `lib/ui/series_panel_registry.dart`。
///
/// 启动顺序（别调换，调换会丢启动期的日志和上次的崩溃现场）：
///   1. zone（兜住所有异步异常）
///   2. binding
///   3. 装日志捕获（之后所有输出都进总线）
///   4. 捞上次崩溃现场（必须早于第一条 BOOT 日志）
///   5. 起日志通道（电脑才连得上）
///   6. 扫码黑箱配置 load
///   7. runApp
/// ═══════════════════════════════════════════════════════════════════
void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      // 拦下 print / debugPrint / 框架异常 / 异步未捕获异常，全部进日志总线
      installGlobalCapture();

      // 崩溃落盘 + 上次现场回放
      await CrashStore.instance.install();

      L.i(
        'BOOT',
        '启动 ${Env.displayName} v${Env.version} 构建 ${Env.buildTag} '
        '分支 ${Env.branch} 模式 ${Env.modeName}',
      );
      L.i('BOOT', '设备 ${Env.deviceName} · 包名 ${Env.appId}');

      // 扫码黑箱的配置与黑白名单：启动先 load，进扫码页就不用等
      ScanInput.config.load();
      ScanInput.codeLists.load();

      if (Env.channelEnabled) {
        // 手机当服务端：TCP 传日志，UDP 广播让电脑找到手机
        await LogServer.instance.start();

        // 心跳默认 **关**：一秒一条会把真正的信息冲到屏幕外去。
        // 现场需要证明链路活着时，到「⋮ → 调试」里手动打开即可。
        // Heartbeat.instance.start();

        ClickTracer.instance.install();
        await WidgetLocator.instance.loadPrefs();
        WidgetLocator.instance.install();
      } else {
        L.w('BOOT', '日志通道未开启（云端编译要加 --dart-define=LOG_IN_RELEASE=true）');
      }

      runApp(const DeviceToolkitApp());
    },
    (Object error, StackTrace stack) {
      L.e('zone', '未捕获异常：$error\n$stack');
    },
  );
}

class DeviceToolkitApp extends StatelessWidget {
  const DeviceToolkitApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: Env.displayName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1976D2),
        useMaterial3: true,
      ),
      home: const SeriesSelectPage(),
    );
  }
}
