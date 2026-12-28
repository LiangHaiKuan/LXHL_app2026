# 通用基础模块 · 对外接口文档（`lib/common/`）

> 定位：**冻结库**。所有项目共用同一份实现，正常接入/换项目**只改项目侧配置文件**
> `lib/core/common_binding.dart` 的 `kCommonAppCode`，不需要改 `lib/common/` 内文件。
> 9 个子库各自接口与说明见各目录 `README.md`。

## 1. 每项目唯一配置（换项目只改这里）

文件：`lib/core/common_binding.dart`

```dart
/// 本 App 在坚果云 `LXHL_app_data/` 下的目录名。
/// 换项目 / 换目录只改这一行。
const String kCommonAppCode = 'C3-4G';
```

启动接入（`lib/main.dart`，`runApp` 之前调用一次）：

```dart
WidgetsFlutterBinding.ensureInitialized();
bindCommonServices();
// 内部：CommonServices.configure(buildCommonConfig())
//      + 启动 CSV 自动上传库（默认开，写完即传/启动补传/失败30秒重试）
```

### 当前项目指向（`C3-4G`）

| 用途 | 云端路径 |
|---|---|
| 软件更新 | `LXHL_app_data/C3-4G/update/C3-4G-vX.Y.Z.zip` |
| 问题反馈 | `LXHL_app_data/C3-4G/feedback.txt` |
| 云 TXT 文本（所有 App 共用） | `LXHL_app_data/云TXT文本.TXT` |
| 工厂异常统计表 | `LXHL_app_data/LXHL_anomaly_stats/config.json`（共享只读，进入需密码 `lxhl`） |
| CSV 上传 | `LXHL_app_data/C3-4G/CSV/{YYYY-MM}/{文件名}.csv` |
| 通用配置 | `LXHL_app_data/C3-4G/config/default.json` |

## 2. 九个子库（每个都是独立接口 + README）

| # | 文件夹 | 接口 | 文档 |
|---|---|---|---|
| 1 | `update/` | `UpdateService` | [update/README.md](update/README.md) |
| 2 | `feedback/` | `FeedbackService` | [feedback/README.md](feedback/README.md) |
| 3 | `cloud_txt/` | `CloudTxtService` | [cloud_txt/README.md](cloud_txt/README.md) |
| 4 | `quota/` | `TrafficQuotaService` | [quota/README.md](quota/README.md) |
| 5 | `anomaly_stats/` | `AnomalyStatsService` | [anomaly_stats/README.md](anomaly_stats/README.md) |
| 6 | `csv_upload/` | `CsvUploadService` | [csv_upload/README.md](csv_upload/README.md) |
| 7 | `config_sync/` | `ConfigSyncService` | [config_sync/README.md](config_sync/README.md) |
| 8 | `webdav/` | `DavClient` | [webdav/README.md](webdav/README.md) |
| 9 | `debug/` | `DebugService` | [debug/README.md](debug/README.md) |

## 3. 服务入口 `CommonServices`

```dart
class CommonServices {
  static CommonServices get instance;            // 全局单例（已绑定当前 App 目录）
  static void configure(CommonConfig config);    // 启动时注入配置一次

  final CommonConfig config;
  final DavClient dav;
  final UpdateService update;
  final FeedbackService feedback;
  final CloudTxtService cloudTxt;
  final TrafficQuotaService trafficQuota;
  final AnomalyStatsService anomalyStats;
  final CsvUploadService csvUpload;
  final ConfigSyncService configSync;
  final DebugService debug;
}
```

## 4. 新库接口摘要

### 4.1 CSV 表格自动上传 `CsvUploadService`

```dart
abstract class CsvUploadService {
  Duration get interval;                 // 历史兼容字段（不再用于周期轮询）
  bool get enabled;                      // 默认 true
  bool get isStarted;
  Future<void> start();
  Future<void> setEnabled(bool value);
  Future<void> registerDirectory(String directoryPath);
  Future<void> unregisterDirectory(String directoryPath);
  Future<List<String>> registeredDirectories();
  Future<CsvUploadScanResult> scanAndUpload();
  Future<List<CsvUploadRecord>> loadLedger();
  Future<String> ledgerFilePath();
}
```

- App 层登记目录：`CommonServices.instance.csvUpload.registerDirectory(path)`；可登记多个；
- 云端导出文件写完即调用 `registerDirectory` 触发上传（不再 10 分钟周期轮询；启动补传、失败 30 秒重试）；
- 扫描（含子目录）`.csv` → 上传 `{app}/CSV/{YYYY-MM}/`；重名自动 `_01/_02`；
- 本地记录表 `common/csv_upload/ledger.csv`：`local_path,size_bytes,modified_ms,status,remote_path,error,updated_at`；
- 已上传且未变化跳过，失败/待传下一轮重试；**不删本地文件、不解析 CSV**；
- 页面 `CsvUploadPage`（更多 → 通用基础模块 → CSV表格自动上传）。

CSV 内容/命名模板（`CsvFormat` / `CsvMeta`，架构文档 §6.5 schema=2）：

```dart
String buildCsv({required List<List<dynamic>> table, required CsvMeta meta}); // #meta + 表头 + 数据
String csvFileName(String businessName, DateTime createdAt); // {中文业务名}_{yyyyMMdd_HHmmss}.csv
```

- 第 1 行 `#meta,schema=2,app=...,app_version=...,device=...,phone_model=...,created=...,timezone=...`；
- 第 2 行表头，第 3 行起数据；UTF-8 带 BOM；
- 云端导出（自动）走 `CsvExport.writeCsv/writeOnly`，写入 `{文档目录}/C3Records/` 并自动登记目录（写完全立刻上传）；
- 离线导出（手动按钮）走 `CsvExport.writeCsv(upload:false)` 或 `CsvAutoExport.exportOfflineAll/exportOfflineRows`，
  写入 `{文档目录}/C3OfflineExports/`，不登记、不上传云端、不改变已导出标记。

### 4.2 通用配置上传/下载 `ConfigSyncService`

```dart
abstract class ConfigSyncService {
  String get cloudConfigPath;            // {app}/config/default.json
  Future<String> fetchCloudConfigText(); // GET 原文（不解析 JSON）
  Future<void> pushLocalConfigText(String text, {required String password});
  Future<String?> loadLocalConfigText();
  Future<void> saveLocalConfigText(String text);
  Future<String> localConfigPath();
}
```

- 上传密码默认 `lhk`（`CommonConfig.configSyncPassword`，`CONFIG_SYNC_PASSWORD` 可覆盖）；
- 本地文件 `common/config_sync/default.json`；只做原文传输与保存，**不解析 JSON**；
- 页面 `ConfigSyncPage`（更多 → 通用基础模块 → 通用配置上传/下载）：下载云端配置保存本地、输入密码上传本地配置。

### 4.3 云 TXT 文本 `CloudTxtService`（所有 App 共用一份）

```dart
abstract class CloudTxtService {
  Future<String> fetchText();          // GET LXHL_app_data/云TXT文本.TXT；404 当空文本
  Future<void> pushText(String text);  // PUT 全量覆盖；UTF-8 无 BOM
}
```

- 路径：总目录下 `云TXT文本.TXT`（不在任何 `appN/` 里，所有 App 共用一个文件）；
- 与问题反馈同款用法：进入页面自动拉取一次 → 编辑 → 「推送（覆盖云端）」；仅手动按钮触发，不自动刷新/轮询；
- 页面 `CloudTxtPage`（更多 → 通用基础模块 → 云TXT文本）。

### 4.4 本机流量配额 `TrafficQuotaService`

```dart
abstract class TrafficQuotaService {
  int get uploadLimitBytes;              // 默认 100 MB
  int get downloadLimitBytes;            // 默认 300 MB
  int get periodDays;                    // 默认 30 天
  Duration get unlockDuration;           // 默认 24 小时（输一次密码 24 小时内免输）
  Future<TrafficQuotaSnapshot> snapshot();
  Future<void> recordUpload(int bytes);
  Future<void> recordDownload(int bytes);
  Future<bool> unlock(String password);  // 密码默认 lhk（trafficUnlockPassword）
  Future<String?> blockReason();         // 被拦提示；可继续返回 null
}
```

- 本机统计本 App 每次 WebDAV 请求实际收发字节（`HttpDavClient` 自动记账），每 30 天自动重置；
- 上传超 100 MB 或下载超 300 MB → 请求被拦（`DavException(499, ...)`），
  在「更多 → 本机流量」输密码解锁后**放行 24 小时**（24 小时内免输密码），到期仍超限需再解锁；
- 坚果云没有真实剩余流量接口（网页 `getUserInfo` 只认网页 Cookie，401），故不做真实查询，
  启动也不再弹流量浮窗。

### 4.5 既有三库接口（详见各自 README）

- `UpdateService`：`checkSelfUpdate` / `fetchChangelog` / `autoCheckDaily` / `unlockBeta` / `lockBeta` / `discoverOtherApps` / `downloadReleaseZip` / `extractApk` / `installApk` / `exportApk`（解压后可选安装/导出/取消）
- `FeedbackService`：`fetchFeedback` / `pushFeedback`
- `AnomalyStatsService`：`fetchConfig` / `loadCachedConfig`
- `DavClient`：`propfind` / `exists` / `getBytes` / `downloadToFile` / `putBytes` / `putText` / `ensureDir`

### 4.6 调试模块 `DebugService`（`debug/`，原 `lib/debug/` 整体迁入）

```dart
abstract class DebugService {
  DebugConfig get config;       // appId/appName/appVersion/buildTag/branch/modeName/端口
  bool get started;
  bool get running;
  String get address;           // 电脑端日志工具可连的 IP:端口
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

- App 层用 `CommonServices.instance.debug`（`CommonConfig` 之外的启动参数由 `start(...)` 传入）；
  日志统一用 `L.i / L.w / L.e / L.d`（`common/debug/log_bus.dart`）；
- 页面/工具：`DebugPage` / `LogPage` / `SelfTestPage` / `HelpPage` / `ChangelogPage` 都在 `debug/` 内，
  页脚和版本信息读 `DebugConfig.current`，不再依赖宿主 `core/env.dart`；
- 只依赖 Flutter SDK + `dart:*` + `path_provider` + `shared_preferences`；模块内无向上跳出本目录的 import；
- `UpdatePage` 下载解压 APK 后弹三选一：**安装 APK / 导出 APK / 取消**（导出调原生 `common/native_updater`
  的 `exportApk`，Android 10+ 写 MediaStore Downloads，旧系统写公共 Downloads，无权限退回应用外部下载目录）。

## 5. 配置 `CommonConfig`（`common_config.dart`）

主要字段：
`appCode`（云盘目录名）、`appName`、`appVersion`、`davBaseUrl`、`rootDir`、`username`、`password`、
`betaPassword`（内测解锁默认 `lxhl`）、`configSyncPassword`（配置上传默认 `lhk`）、`trafficUnlockPassword`（流量超限解锁默认 `lhk`）、`deviceId`、`davUri(path)`。

## 6. 换新项目接入步骤

1. 拷贝 `lib/common/` 整个目录（**不改其中任何文件**）。
2. 新建/修改 `lib/core/common_binding.dart`：把 `kCommonAppCode` 改成新项目在
   `LXHL_app_data/` 下的目录名；`lib/core/app_info.dart` 改应用名/版本。
3. `lib/main.dart` 在 `runApp` 前调用 `bindCommonServices()`。
4. 云端准备：`{app}/update/{app}-vX.Y.Z.zip`、`{app}/config/default.json`；
   反馈/CSV 路径由库自动拼；App 层按需调用 `csvUpload.registerDirectory(...)` 登记 CSV 目录。
5. 调试模块随 `lib/common/debug/` 自带；`main()` 里 `runApp` 前调用
   `await CommonServices.instance.debug.start(appName: ..., appId: ..., appVersion: ...)`，
   菜单按需跳 `DebugPage`；业务日志用 `import 'common/debug/log_bus.dart'` 的 `L`。
