# 通用基础模块 · 对外接口文档（`lib/common/`）

> 定位：**冻结库**。所有项目共用同一份实现，正常接入/换项目**只改项目侧的配置文件**，
> 不需要改 `lib/common/` 目录里的任何文件。设计依据：
> `docs/手机App与坚果云盘通信架构设计.md`。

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
bindCommonServices(); // 把 lib/common/ 绑定到 kCommonAppCode 指向的云盘目录
```

`bindCommonServices()` 内部执行 `CommonServices.configure(buildCommonConfig())`，
把全局 `CommonServices.instance` 的云盘目录指向 `kCommonAppCode`。

### 当前项目指向

| 项 | 值 |
|---|---|
| 云盘总目录 | `LXHL_app_data/` |
| 本 App 目录 | `LXHL_app_data/C3-4G/` |
| 软件更新目录 | `LXHL_app_data/C3-4G/update/` |
| 升级包匹配 | `C3-4G-vX.Y.Z.zip`（也兼容 `C3-4G-vX.Y.Z.apk`） |
| 问题反馈文件 | `LXHL_app_data/C3-4G/feedback.txt` |
| 异常调查统计表（共享只读） | `LXHL_app_data/LXHL_anomaly_stats/config.json` |

## 2. 对外接口

### 2.1 服务入口 `CommonServices`

```dart
class CommonServices {
  static CommonServices get instance;            // 全局单例（已绑定当前 App 目录）
  static void configure(CommonConfig config);    // 注入配置，App 启动时调用一次

  final CommonConfig config;
  final DavClient dav;
  final UpdateService update;
  final FeedbackService feedback;
  final AnomalyStatsService anomalyStats;
}
```

### 2.2 配置 `CommonConfig`

```dart
class CommonConfig {
  final String appCode;      // 云盘目录名，例如 C3-4G
  final String appName;      // 显示名
  final String appVersion;   // 当前版本，用于与云端 zip 版本比较
  final String davBaseUrl;   // 坚果云 WebDAV 根地址
  final String rootDir;      // 总目录 LXHL_app_data
  final String username;     // 写死的坚果云账号
  final String password;     // 写死的应用密码
  final String betaPassword; // 内测解锁密码
  Uri davUri(String path);   // 相对总目录路径 → 完整 WebDAV URI（逐段 UTF-8 编码）
}
```

### 2.3 软件更新 `UpdateService`

```dart
abstract class UpdateService {
  bool get betaUnlocked;
  Future<UpdateCheckResult> checkSelfUpdate();
  Future<UpdateCheckResult?> autoCheckDaily();
  Future<BetaAccessResult> unlockBeta(String password);
  void lockBeta();
  Future<List<RemoteApp>> discoverOtherApps();
  Future<String> downloadReleaseZip(
    AppRelease release, {void Function(int received, int? total)? onProgress});
  Future<String> extractApk(String zipPath);
  Future<void> installApk(String apkPath);
}
```

- 自己更新查 `{appCode}/update/`，匹配 `{appCode}-v主.次.修.zip` 的最大版本。
- 内测解锁后可发现总目录下其他系列 App（仅列出 `{目录}/update/` 有匹配 zip 的目录）。

### 2.4 问题反馈 `FeedbackService`

```dart
abstract class FeedbackService {
  Future<String> fetchFeedback();       // GET {appCode}/feedback.txt，404 返回空串
  Future<void> pushFeedback(String text); // PUT 全量覆盖 {appCode}/feedback.txt
}
```

### 2.5 异常调查统计表 `AnomalyStatsService`

```dart
abstract class AnomalyStatsService {
  Future<AnomalyStatsConfig> fetchConfig();      // GET 共享只读 config.json
  Future<AnomalyStatsConfig?> loadCachedConfig(); // 上次成功的本地缓存兜底
}
```

### 2.6 WebDAV 底层 `DavClient`

```dart
abstract class DavClient {
  Future<List<DavEntry>> propfind(String path);
  Future<List<int>> getBytes(String path);
  Future<void> downloadToFile(String path, String savePath,
      {void Function(int received, int? total)? onProgress});
  Future<void> putText(String path, String text);
  Future<void> ensureDir(String path);
}
```

## 3. 换新项目接入步骤

1. 拷贝 `lib/common/` 整个目录（**不要改其中任何文件**）。
2. 新建/修改 `lib/core/common_binding.dart`，把 `kCommonAppCode` 改成新项目在
   `LXHL_app_data/` 下的目录名（同时把 `lib/core/app_info.dart` 的应用名/版本改成新项目）。
3. 确认 `lib/main.dart` 在 `runApp` 前调用了 `bindCommonServices()`。
4. 云端准备对应目录：`{目录名}/update/{目录名}-vX.Y.Z.zip`；
   问题反馈自动使用 `{目录名}/feedback.txt`。
