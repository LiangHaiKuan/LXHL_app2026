import 'dart:io';

/// 调试模块的运行配置 —— **模块自己带的一份，跟宿主项目解耦**。
///
/// 以前这些字段直接读项目的 `core/env.dart`，导致整个 `debug/` 文件夹
/// 没法拷到别的项目去用（一拷就报找不到 Env）。现在改成：
///
///   · 模块只认 [DebugConfig]
///   · 宿主项目启动时把值填进来（见 `debug_base.dart` 的 `DebugBase.start`，
///     或通过 `CommonServices.instance.debug.start(...)` 走 `DebugService` 接口）
///   · 不填也能跑，全部有默认值
///
/// 也就是说：拷走 `lib/common/debug/` 这一个文件夹 + 调一次 `DebugBase.start(...)`，
/// 别的项目就有同样的日志能力，不用改这个文件夹里的任何一行代码。
class DebugConfig {
  const DebugConfig({
    this.appId = 'com.example.app',
    this.appName = 'App',
    this.appVersion = '0.0.0',
    this.buildTag = '0',
    this.branch = 'local',
    this.modeName = 'debug',
    this.deviceName = '',
    this.logPortBase = 47820,
    this.logPortCount = 11,
    this.beaconPort = 47821,
    this.beaconHosts = const <String>[],
  });

  /// 包名 / 应用标识（电脑端用来区分是哪个 App）。
  final String appId;

  /// 显示名（电脑端日志里能看到）。
  final String appName;

  /// 版本号，比如 `1.2.2`。
  final String appVersion;

  /// 构建号（云端 CI 的运行序号），排查「装了新包但行为没变」时靠它。
  final String buildTag;

  /// 分支名，`local` 表示本地直编。
  final String branch;

  /// `debug` / `release`。
  final String modeName;

  /// 设备名。空着就用系统名兜底（见 [deviceLabel]）。
  final String deviceName;

  /// 日志 TCP 服务端口的起点（手机当服务端）。
  final int logPortBase;

  /// 端口被占用时往上试几个。
  final int logPortCount;

  /// UDP 广播端口（只用来告诉电脑「我在这儿」）。
  final int beaconPort;

  /// 额外广播目标，路由器禁广播时填电脑固定 IP。
  final List<String> beaconHosts;

  /// 当前生效的配置。宿主项目通过 `DebugBase.start(...)` 填一次。
  static DebugConfig current = const DebugConfig();

  /// 设备名兜底：Android 上 `Platform.localHostname` 基本都是 localhost，
  /// 所以退化成系统名；真正区分设备靠 IP（广播包里带着）。
  String get deviceLabel {
    if (deviceName.isNotEmpty) return deviceName;
    try {
      final String h = Platform.localHostname;
      if (h.isNotEmpty && h != 'localhost') return h;
    } catch (_) {
      // Android 上可能不支持，忽略
    }
    return Platform.operatingSystem;
  }
}
