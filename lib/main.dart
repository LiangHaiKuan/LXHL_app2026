import 'dart:async';

import 'package:flutter/material.dart';

import 'core/env.dart';
import 'debug/debug_base.dart';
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
///   3. DebugBase.start —— 装日志捕获 → 捞上次崩溃现场 → 起日志通道
///   4. 扫码黑箱配置 load
///   5. runApp
///
/// 调试模块（`lib/debug/`）是**独立模块**，不认识本项目的 `Env`：
/// 名字、版本、分支、端口都由下面这一次 `DebugBase.start(...)` 传进去。
/// 想搬到别的项目，把 `lib/debug/` 整个文件夹拷走 + 改这一段参数即可。
/// ═══════════════════════════════════════════════════════════════════
void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      await DebugBase.start(
        appId: Env.appId,
        appName: Env.displayName,
        appVersion: Env.version,
        buildTag: Env.buildTag,
        branch: Env.branch,
        modeName: Env.modeName,
        deviceName: Env.deviceName,
        logPortBase: Env.logPortBase,
        logPortCount: Env.logPortCount,
        beaconPort: Env.beaconPort,
        beaconHosts: Env.beaconHosts,
        // 通道总开关：debug 包默认开，release 包要开得显式传 LOG_IN_RELEASE=true
        enabled: Env.channelEnabled,
        // 点击追踪：钩子装上，但 ClickTracer.enabled 默认 false（不打日志），
        // 要去「⋮ → 调试日志」把开关打开才会每点一下冒一行
        installClickTracer: true,
        // 长按定位：3 秒复制文字，5 秒输出定位
        installLocator: true,
        // 心跳每秒一条太吵，默认关；要就改成 true
        // startHeartbeat: true,
      );

      L.i(
        'BOOT',
        '启动 ${Env.displayName} v${Env.version} 构建 ${Env.buildTag} '
        '分支 ${Env.branch} 模式 ${Env.modeName}',
      );
      L.i('BOOT', '设备 ${Env.deviceName} · 包名 ${Env.appId}');
      if (DebugBase.running) {
        L.i('NET', '日志通道就绪：${DebugBase.address}（电脑跑 tools/logview.py 就能看到）');
      } else {
        L.w('BOOT', '日志通道未开启（云端编译要加 --dart-define=LOG_IN_RELEASE=true）');
      }

      // 扫码黑箱的配置与黑白名单：启动先 load，进扫码页就不用等
      ScanInput.config.load();
      ScanInput.codeLists.load();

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
