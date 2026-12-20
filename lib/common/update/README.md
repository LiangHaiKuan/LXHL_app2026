# 软件更新库（`lib/common/update/`）

职责：检查本 App 云端新版本、下载升级包 zip、解压 APK、调系统安装器 / 导出 APK；内测解锁后可发现其他系列 App。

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
  Future<String> exportApk(String apkPath, {String? fileName}); // 导出到手机「下载」目录，返回保存位置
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
- **下载解压后三选一**（本 App 更新与「其他系列 App」下载共用）：下载 zip 并解压出 APK 后不再直接安装，而是弹窗让用户选
  **「安装 APK」**（调系统安装器）/ **「导出 APK」**（保存到手机「下载」目录，返回保存位置）/ **「取消」**（不安装也不导出；点弹窗外或返回键也算取消）。
  导出文件名由升级包名把 `.zip` 换成 `.apk`（如 `C3-4G-v2.4.0.apk`）。
- App 启动时 `main.dart` 调 `autoCheckDaily()`，发现更新弹窗引导进入本页；有新版本时弹窗内一并原样展示更新记录（404/空/失败显示「暂无更新说明」，不挡更新）。其他系列 App 不展示更新记录。
- 原生解压/安装/导出桥：`native_apk_installer.dart` → MethodChannel `common/native_updater`
  （Android 实现见 `ci/MainActivity.kt`：`extractApk` / `installApk` / `exportApk`；Android 10+ 导出走 MediaStore Downloads 免存储权限，
  旧系统写公共 Downloads，无权限时退回应用外部下载目录；清单见 `ci/AndroidManifest.xml`）。
