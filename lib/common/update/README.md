# 软件更新库（`lib/common/update/`）

职责：检查本 App 云端新版本、下载升级包 zip、解压 APK、调用系统安装器；内测解锁后可发现其他系列 App。

## 接口（`UpdateService`）

```dart
abstract class UpdateService {
  bool get betaUnlocked;
  Future<UpdateCheckResult> checkSelfUpdate();
  Future<String> fetchChangelog(); // GET {app}/update/更新记录.txt（原样返回；404/空返回空串）
  Future<UpdateCheckResult?> autoCheckDaily();
  Future<BetaAccessResult> unlockBeta(String password);
  void lockBeta();
  Future<List<RemoteApp>> discoverOtherApps();
  Future<String> downloadReleaseZip(
    AppRelease release, {
    void Function(int received, int? total)? onProgress,
  });
  Future<String> extractApk(String zipPath);
  Future<void> installApk(String apkPath);
}
```

调用入口：`CommonServices.instance.update`（接口文档见 [`../INTERFACE.md`](../INTERFACE.md)）。

## 云端约定

- 本 App 升级包目录：`{app}/update/`
- 升级包命名：`{app}-vX.Y.Z.zip`（内层含 `.apk`，兼容直接放 `{app}-vX.Y.Z.apk`）
- 更新记录：`{app}/update/更新记录.txt`（纯文本累计，App `fetchChangelog()` 原样整段返回；404/空返回空串，界面显示「暂无更新说明」且不挡更新）；旧包归档 `{app}/update/history/`，App 不读不列
- 版本比较用语义化版本 `X.Y.Z`，当前版本取 `CommonConfig.appVersion`（每次发新包版本号 +0.1，zip 名版本号必须等于包内 APK `versionName`）
- 同版本已下载缓存且大小一致会复用，不重复下载
- 每日自动检查 1 次：`autoCheckDaily()` 用 SharedPreferences 记录日期，当日最多请求一次

## 内测能力

- 默认只更新本 App；输入内测密码（`CommonConfig.betaPassword`，默认 `lxhl`）解锁
- `discoverOtherApps()` 列总目录下各 App 目录，仅列出 `{目录}/update/` 下存在
  `{目录名}-v*.zip` 的目录（`meta.json` 可选提供 `name`/`desc`/`packageName`）

## 页面

- `UpdatePage(services: services)`：显示当前版本、升级包目录、检查更新、**查看更新记录 / 查看更新内容**（云端 `更新记录.txt` 原样整段弹窗展示）、下载进度、内测解锁、其他 App 列表。
- App 启动时 `main.dart` 调 `autoCheckDaily()`，发现更新弹窗引导进入本页；有新版本时弹窗内一并原样展示更新记录（404/空/失败显示「暂无更新说明」，不挡更新）。其他系列 App 不展示更新记录。
- 原生解压/安装桥：`native_apk_installer.dart` → MethodChannel `common/native_updater`（Android 实现见 `ci/MainActivity.kt`）。
