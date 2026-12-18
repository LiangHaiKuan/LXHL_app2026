# CSV 表格自动上传库（`lib/common/csv_upload/`）

职责：登记会产生 CSV 的本地目录 → 默认每 10 分钟检查一次 → 自动上传新 CSV 到坚果云；
本地维护 CSV 上传记录表，保证**不重复传、不遗漏**；**不删除本地文件、不解析 CSV 内容**。

## 接口（`CsvUploadService`）

```dart
abstract class CsvUploadService {
  Duration get interval;                 // 默认 10 分钟
  bool get enabled;                      // 自动上传开关，默认 true
  bool get isStarted;

  Future<void> start();                  // 启动后台定时检查（幂等）
  Future<void> setEnabled(bool value);   // 开/关自动上传（持久化）

  /// App 层登记会产生 CSV 的目录（可多处/多次调用，重复登记自动去重）
  Future<void> registerDirectory(String directoryPath);
  Future<void> unregisterDirectory(String directoryPath);
  Future<List<String>> registeredDirectories();

  /// 立即扫描并上传（定时器每 10 分钟也会自动调用）
  Future<CsvUploadScanResult> scanAndUpload();

  /// 读取上传记录表（哪些传了、哪些失败/待传）
  Future<List<CsvUploadRecord>> loadLedger();

  /// 本地上传记录表的 CSV 文件路径
  Future<String> ledgerFilePath();
}
```

调用入口：`CommonServices.instance.csvUpload`。

## App 层怎么用

```dart
// 1）登记一个会产生 CSV 的目录（路径由 App 层传入）
await CommonServices.instance.csvUpload.registerDirectory('/storage/.../exports');

// 2）登记后自动启用（默认开），每 10 分钟自动扫描并上传；
//    也可以直接调用 scanAndUpload() 立刻检查一次。
```

- 启动时 `bindCommonServices()` 已自动 `start()`，开关默认打开；
- 登记目录持久化在 SharedPreferences，重启 App 后继续生效；
- 页面：`CsvUploadPage(services: services)`，入口「更多 → 通用基础模块 → CSV表格自动上传」，
  页面展示定时开关（默认开）与说明/登记目录/记录汇总。

## 上传规则（与架构文档 v4.8 一致）

- 扫描范围为已登记目录及其子目录下的 `.csv`（大小写不敏感）；文件正在写入（读前后大小/时间变化）跳过，下一轮再传；
- 云端路径：`{app}/CSV/{YYYY-MM}/文件名`
  - 月份取本地文件 `lastModified` 的 `YYYY-MM`；
  - 文件名保持原样（`{中文业务名}_{yyyyMMdd_HHmmss}.csv`）；
  - PUT 前 `PROPFIND` 同月目录查重，重名在扩展名前加 `_01`/`_02`（不覆盖）；
- 上传成功后**不删除本地 CSV**。

## 本地上传记录表（“配置表格”）

- 位置：`{App 文档目录}/common/csv_upload/ledger.csv`（UTF-8 带 BOM，可直接用 Excel 打开）
- 列：`local_path,size_bytes,modified_ms,status,remote_path,error,updated_at`
  - `status`：`pending`（待传）/ `uploaded`（已传）/ `failed`（失败待重试）
- 去重/补传逻辑：
  - 同一 `local_path` 记录为 `uploaded` 且 `size_bytes`、`modified_ms` 与当前文件一致 → 跳过，不重复上传；
  - 本地文件内容变化（大小/修改时间变化）→ 当作新版本重新上传（云端自动加 `_01` 不覆盖）；
  - `pending` / `failed` → 下一轮自动重试；持久化保证重启 App 不丢状态、不遗漏；
  - 每成功/失败一个文件都会落盘记录表，避免中途被杀丢记录。
