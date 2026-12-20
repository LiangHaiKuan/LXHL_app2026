import 'click_tracer.dart';
import 'crash_store.dart';
import 'debug_config.dart';
import 'heartbeat.dart';
import 'locator.dart';
import 'log_bus.dart';
import 'log_server.dart';

// 只要 import 这一个文件，就等于拿到了整个调试模块的东西。
export 'debug_config.dart' show DebugConfig;
export 'log_bus.dart' show L, LogBus, LogEntry, LogLevel;
export 'log_page.dart' show LogPage;

/// 调试模块的**唯一启动实现入口** —— App 层通过 `DebugService` 接口调用，
/// 也可以直接调本类；内部文件间互相引用只在本文件夹内。
///
/// 用法（模块位于 `lib/common/debug/`，随 `lib/common/` 整目录拷走后，
/// 在 `main()` 里加这几行）：
///
/// ```dart
/// void main() {
///   runZonedGuarded(() async {
///     WidgetsFlutterBinding.ensureInitialized();
///
///     await DebugBase.start(
///       appId: 'com.acme.tool',
///       appName: '某个项目',
///       appVersion: '1.0.0',
///       buildTag: '7',
///       branch: 'main',
///     );
///
///     L.i('BOOT', '启动完成');   // 之后随便打日志
///     runApp(const MyApp());
///   }, (e, s) => L.e('zone', '未捕获异常', e, s));
/// }
/// ```
///
/// 想接手机看日志，只需在电脑上跑 `tools/logview.py`——
/// 手机和电脑在同一个 WiFi 下就能自己发现对方，不用配 IP。
///
/// 模块内部按需启动，默认**安静**：
///   · 心跳默认不开（每秒一条太吵）
///   · 点击追踪默认只装钩子、不打日志（`ClickTracer.enabled` 默认 false）
///   · 长按定位默认不开
class DebugBase {
  DebugBase._();

  static bool _started = false;

  /// 本模块当前使用的配置（宿主项目填进去的那份）。
  static DebugConfig get config => DebugConfig.current;

  /// 日志通道是否在跑。
  static bool get running => LogServer.instance.running;

  /// `192.168.1.23:47820` 这样的地址，没联网就是 `未联网:47820`。
  static String get address => LogServer.instance.address;

  /// 启动调试模块。**必须在 `runApp` 之前 await**。
  ///
  /// 顺序是刻意的，别调换：
  ///   1. 落配置
  ///   2. 接管所有输出（print / FlutterError / 异步异常）
  ///   3. 把上次崩溃前留下的现场捞出来（这样第一条日志就是"上次崩在哪"）
  ///   4. 起日志通道（电脑才连得上）
  ///   5. 按开关装可选件（点击追踪 / 长按定位 / 心跳）
  static Future<void> start({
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
  }) async {
    DebugConfig.current = DebugConfig(
      appId: appId ?? appName,
      appName: appName,
      appVersion: appVersion,
      buildTag: buildTag,
      branch: branch,
      modeName: modeName,
      deviceName: deviceName,
      logPortBase: logPortBase,
      logPortCount: logPortCount,
      beaconPort: beaconPort,
      beaconHosts: beaconHosts,
    );

    // 2) 接管所有输出（重复调用是安全的，log_bus 里有幂等保护）
    installGlobalCapture();

    // 3) 崩溃落盘：先捞上次现场
    if (captureCrash) {
      await CrashStore.instance.install();
    }

    // 通道关着（比如给客户的包）：到此为止，日志只留在内存里
    if (!enabled) {
      L.i('BOOT', '日志通道未开启（release 包里默认关闭）');
      _started = true;
      return;
    }

    // 4) 起日志通道
    await LogServer.instance.start();

    // 5) 可选件
    if (installClickTracer) {
      ClickTracer.instance.install();
    }
    if (installLocator) {
      await WidgetLocator.instance.loadPrefs();
      WidgetLocator.instance.install();
    }
    if (startHeartbeat) {
      Heartbeat.instance.start();
    }

    _started = true;
  }

  /// 停掉日志通道（心跳一起停）。页面退出 / 手动关调试时调。
  static Future<void> stop() async {
    Heartbeat.instance.stop();
    await LogServer.instance.stop();
    _started = false;
  }

  /// 是否已经启动过（避免重复 start）。
  static bool get started => _started;
}
