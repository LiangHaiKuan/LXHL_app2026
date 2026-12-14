import 'dart:io';

import 'package:flutter/foundation.dart';

/// 编译期/运行期常量。
///
/// 全部都可以在云端编译时从外面塞进来（不用改代码）：
///   flutter build apk --release \
///     --dart-define=APP_ID=lhk_base \
///     --dart-define=APP_NAME=调试基座 \
///     --dart-define=APP_VERSION=1.1.0 \
///     --dart-define=BRANCH=main \
///     --dart-define=BUILD_TAG=22 \
///     --dart-define=LOG_IN_RELEASE=true
///
/// 好处：手机上点「调试」就能看到**这个包到底是哪次编译出来的**，
/// 排查「装了新包但行为没变」这类问题时非常有用。
///
/// 端口没有写死成一个：手机从 [logPortBase] 开始往上找第一个能用的，
/// 找到哪个就广播哪个，电脑端跟着走。同一台路由器下开两个 App 也不会打架。
class Env {
  const Env._();

  /// 包名，必须和 pubspec 的 name 一致。
  static const String appId =
      String.fromEnvironment('APP_ID', defaultValue: 'hello_demo');

  /// 手机桌面上显示的名字（也是标题栏）。
  static const String displayName =
      String.fromEnvironment('APP_NAME', defaultValue: '设备工具基座');

  static const String version =
      String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');

  /// 编译时注入：分支名。
  static const String branch =
      String.fromEnvironment('BRANCH', defaultValue: 'local');

  /// 编译时注入：构建号（GitHub Actions 的运行序号）。
  static const String buildTag =
      String.fromEnvironment('BUILD_TAG', defaultValue: '0');

  /// 是否在 release 包里也开日志通道。
  /// 默认关 —— 给客户/产线用的包不该往外广播日志。
  static const bool logInRelease =
      bool.fromEnvironment('LOG_IN_RELEASE', defaultValue: false);

  /// 日志 TCP 服务端口的起点（手机当服务端）。
  static const int logPortBase =
      int.fromEnvironment('LOG_PORT', defaultValue: 47820);

  /// 端口试着往上找几个（被占用就换下一个）。
  static const int logPortCount =
      int.fromEnvironment('LOG_PORT_COUNT', defaultValue: 11);

  /// UDP 广播端口（只用来告诉电脑「我在这儿」，不传日志）。
  static const int beaconPort =
      int.fromEnvironment('BEACON_PORT', defaultValue: 47821);

  /// 额外的广播目标，逗号分隔，比如 `--dart-define=BEACON_HOSTS=192.168.1.9,10.0.0.5`。
  /// 路由器禁了广播（AP 隔离/防火墙）时，把它填成电脑的固定 IP 就能直连。
  static const String beaconHostsRaw =
      String.fromEnvironment('BEACON_HOSTS', defaultValue: '');

  static List<String> get beaconHosts => beaconHostsRaw
      .split(',')
      .map((String e) => e.trim())
      .where((String e) => e.isNotEmpty)
      .toList(growable: false);

  /// 日志通道总开关。
  static bool get channelEnabled => kDebugMode || logInRelease;

  static bool get isDebug => kDebugMode;

  static String get modeName => kDebugMode ? 'debug' : 'release';

  /// 设备名（给电脑端区分是哪台手机）。
  ///
  /// Android 上 `Platform.localHostname` 基本都是 `localhost`，
  /// 所以退化成系统名；真正区分设备靠 IP（广播包里带着）。
  static String get deviceName {
    try {
      final String h = Platform.localHostname;
      if (h.isNotEmpty && h != 'localhost') return h;
    } catch (_) {
      // Android 上可能不支持，忽略
    }
    return Platform.operatingSystem;
  }
}
