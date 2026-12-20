# 调试模块库（`lib/common/debug/`）

通用基础模块 9 号子库。定位：**自包含**调试模块 —— 手机当服务端，电脑连进来就能看日志、看崩溃现场、看点击轨迹；App 内也有完整调试页。

> 已从 `lib/debug/` 整体迁入 `lib/common/debug/`，调试相关页面（调试页 / 自检 / 使用说明 / 更新记录）一起收口到这里。
> 换新项目时随 `lib/common/` 整目录拷走即可，**内部代码一行都不用改**。

---

## 一、接入新项目（三步）

**① 拷文件夹**：已在 `lib/common/` 内，整目录复制到新工程的 `lib/common/` 后自动包含。

**② 两个依赖**（`pubspec.yaml`）：

```yaml
dependencies:
  path_provider: ^2.1.4        # crash_store 用它找可写目录
  shared_preferences: ^2.3.2   # locator 用它记住长按开关
```

不想要长按定位就删 `locator.dart`、不要崩溃落盘就删 `crash_store.dart`，互不牵连。

**③ 启动模块**（`main()` 里，`runApp` 之前 `await`）：

```dart
import 'common/common_services.dart';
import 'common/debug/log_bus.dart';   // L / LogBus

void main() {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    bindCommonServices();             // 先绑定通用模块配置

    final debug = CommonServices.instance.debug;
    await debug.start(
      appId: 'com.acme.tool',         // 包名，电脑端用来区分是哪个 App
      appName: '某个项目',             // 显示名
      appVersion: '1.0.0',
      buildTag: '7',
      branch: 'main',
      modeName: kReleaseMode ? 'release' : 'debug',
      // enabled: false,             // 给客户的包：日志只留内存，不往外广播
      // installClickTracer: true,   // 想追踪点击再开
      // installLocator: true,       // 想要长按定位再开
      // startHeartbeat: true,       // 心跳每秒一条，一般不要
    );

    L.i('BOOT', '启动完成');
    runApp(const MyApp());
  }, (e, s) => L.e('zone', '未捕获异常', e, s));
}
```

业务代码打日志用 `L.i / L.d / L.w / L.e / L.f`，tag 用 3~6 个大写字母（`NET` `UI` `CALC` `AUDIO`…）。

页面入口（都在本目录，按需从 App 菜单跳转）：

```dart
// 调试页：日志页 / 自检 / 更新记录 / 使用说明 / 心跳 / 点击日志 / 长按定位
Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DebugPage()));
// 单独打开日志页 / 更新记录页
const LogPage();       // 也可从 debug_base.dart 导出
const ChangelogPage(); // 默认读 assets/changelog.md，可传 assetPath 覆盖
```

---

## 二、对外接口（`DebugService`）

`lib/common/debug/debug_service.dart`：

```dart
abstract class DebugService {
  DebugConfig get config;      // 当前配置（appId/appName/appVersion/buildTag/branch/modeName/端口）
  bool get started;            // 是否已 start
  bool get running;            // 日志 TCP 通道是否在监听
  String get address;          // 电脑端连接地址（如 192.168.1.23:47820）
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
  Future<void> stop();
}
```

- 默认实现 `LocalDebugService`，内部委托 `DebugBase`（静态日志总线仍是全局 `L` / `LogBus`，业务代码不用层层注入）。
- 装配点：`CommonServices.instance.debug`（见 `lib/common/common_services.dart`）。
- `DebugBase` / `LogBus` / `LogServer` / `Heartbeat` / `ClickTracer` / `WidgetLocator` / `CrashStore` 仍是模块内具体实现，App 层正常只用 `DebugService` + `L`。

---

## 三、电脑端看日志

```
tools/logview.py            # 手机和电脑同一个 WiFi，双击就跑，自动发现手机
tools/logview.py --scan     # 广播被路由器拦了，扫网段
tools/logview.py 192.168.1.23   # 直接给手机 IP
```

日志落盘在 `tools/logs/latest.log`，`docs/AI-读日志.md` 里写了怎么读。

---

## 四、目录里都有什么

| 文件 | 干什么 | 要不要动 |
|---|---|---|
| `debug_base.dart` | 模块启动实现入口，`DebugBase.start/stop`，re-export `L`/`LogBus`/`DebugConfig`/`LogPage` | 一般不动 |
| `debug_service.dart` | **对外接口** `DebugService` + 默认实现 `LocalDebugService` | 一般不动 |
| `debug_config.dart` | 模块自己的配置（名字/版本/端口/广播目标），**不依赖宿主项目** | 一般不动 |
| `log_bus.dart` | 日志总线（环形缓冲 3000 行）+ `L` 快捷方式 + 接管 print/异常 | 一般不动 |
| `log_server.dart` | TCP 47820 传日志，UDP 47821 广播「我在哪」 | 一般不动 |
| `log_page.dart` | App 内日志页（可搜索、可复制） | 一般不动 |
| `crash_store.dart` | 崩溃落盘，下次启动第一条日志就是「上次崩在哪」 | 依赖 path_provider |
| `click_tracer.dart` | 点击轨迹，默认**只装钩子不打日志**（`enabled=false`） | 想用再开 |
| `locator.dart` | 长按定位：3 秒复制文字、5 秒输出控件坐标 | 依赖 shared_preferences |
| `heartbeat.dart` | 心跳，每秒一条，证明链路活着 | 默认关 |
| `debug_page.dart` | 调试页（通道状态 + 日志页/自检/更新记录/使用说明入口 + 开关） | 按需接入 |
| `selftest_page.dart` | 自检页（网络/端口/广播/存储/时钟/编译信息） | 随调试页使用 |
| `help_page.dart` | 使用说明页 | 随调试页使用 |
| `changelog_page.dart` | 更新记录页（读 `assets/changelog.md`，可用 `assetPath` 换） | 随调试页使用 |

---

## 五、为什么这样就算「解耦」

- 模块内**不出现**任何宿主项目的 `core/env.dart`、`core/app_info.dart`、业务 service 等 import；
- 需要项目信息时只从 `DebugConfig.current` 读，由 `DebugService.start(...)` 填一次，全有默认值；
- 调试页/自检/使用说明/更新记录的页脚也读 `DebugConfig.current`，不再依赖 `Env`；
- 模块只依赖 Flutter SDK + `dart:*` + 两个通用 pub 包（`path_provider`、`shared_preferences`）；
- `ChangelogPage` 资源路径可配置，不写死某个项目信息。

判断标准：在 `lib/common/debug/` 里搜 `import '../`，搜不到**向上跳出本文件夹**的 import，就是干净的。
