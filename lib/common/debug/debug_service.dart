import 'debug_base.dart';
import 'debug_config.dart';

/// 调试模块对外接口（通用基础模块 9 号子库）。
///
/// App 层通过 `CommonServices.instance.debug` 拿到这个接口，
/// 不直接依赖模块内部实现；换项目时只改 `main.dart` 的启动参数。
abstract class DebugService {
  /// 当前生效的配置（宿主 App 启动时传入）。
  DebugConfig get config;

  /// 是否已经调用过 [start]。
  bool get started;

  /// 日志 TCP 通道是否正在监听。
  bool get running;

  /// 电脑端可连接的地址（`IP:端口`，未联网时 `未联网:端口`）。
  String get address;

  /// 启动调试模块。**必须在 `runApp` 之前 await**。
  Future<void> start({
    required String appName,
    String? appId,
    String appVersion = '0.0.0',
    String buildTag = '0',
    String branch = 'local',
    String modeName = 'debug',
    String deviceName = '',
    int logPortBase = 47820,
    int logPortCount = 11,
    int beaconPort = 47821,
    List<String> beaconHosts = const <String>[],
    bool enabled = true,
    bool captureCrash = true,
    bool installClickTracer = false,
    bool installLocator = false,
    bool startHeartbeat = false,
  });

  /// 停止日志通道（心跳一起停）。
  Future<void> stop();
}

/// 默认实现：委托给模块内的 [DebugBase] 静态入口。
///
/// 模块内部仍是全局日志总线（`L` / `LogBus`），这样业务代码打日志不需要
/// 层层注入；启动/停止/查询状态走 [DebugService] 接口。
class LocalDebugService implements DebugService {
  const LocalDebugService();

  @override
  DebugConfig get config => DebugBase.config;

  @override
  bool get started => DebugBase.started;

  @override
  bool get running => DebugBase.running;

  @override
  String get address => DebugBase.address;

  @override
  Future<void> start({
    required String appName,
    String? appId,
    String appVersion = '0.0.0',
    String buildTag = '0',
    String branch = 'local',
    String modeName = 'debug',
    String deviceName = '',
    int logPortBase = 47820,
    int logPortCount = 11,
    int beaconPort = 47821,
    List<String> beaconHosts = const <String>[],
    bool enabled = true,
    bool captureCrash = true,
    bool installClickTracer = false,
    bool installLocator = false,
    bool startHeartbeat = false,
  }) {
    return DebugBase.start(
      appName: appName,
      appId: appId,
      appVersion: appVersion,
      buildTag: buildTag,
      branch: branch,
      modeName: modeName,
      deviceName: deviceName,
      logPortBase: logPortBase,
      logPortCount: logPortCount,
      beaconPort: beaconPort,
      beaconHosts: beaconHosts,
      enabled: enabled,
      captureCrash: captureCrash,
      installClickTracer: installClickTracer,
      installLocator: installLocator,
      startHeartbeat: startHeartbeat,
    );
  }

  @override
  Future<void> stop() => DebugBase.stop();
}
