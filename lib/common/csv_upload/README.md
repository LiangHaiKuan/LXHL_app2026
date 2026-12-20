# CSV 表格自动上传库（`lib/common/csv_upload/`）

职责：登记会产生 CSV 的本地目录 → 云端导出文件写完立刻触发上传（App 启动补传、失败 30 秒重试；不再 10 分钟周期轮询）→ 自动上传新 CSV 到坚果云；
本地维护 CSV 上传记录表，保证**不重复传、不遗漏**；**不删除本地文件、不解析 CSV 内容**。
> 注意：离线导出（手动按钮）写 `C3OfflineExports/`，该目录不登记，不会上传云端。

## 接口（`CsvUploadService`）

```dart
abstract class CsvUploadService {
  Duration get interval;                 // 历史兼容字段（不再用于周期轮询）
  bool get enabled;                      // 自动上传开关，默认 true
  bool get isStarted;

  Future<void> start();                  // 启动服务（幂等；补传未传文件）

  Future<void> setEnabled(bool value);   // 开/关自动上传（持久化）

  /// App 层登记会产生 CSV 的目录（可多处/多次调用，重复登记自动去重）
  Future<void> registerDirectory(String directoryPath);
  Future<void> unregisterDirectory(String directoryPath);
  Future<List<String>> registeredDirectories();

  /// 立即扫描并上传（导出写完即调用；启动补传/失败重试也走这里）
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

// 2）登记后自动启用（默认开），每次导出完调用 registerDirectory 就立刻上传；
//    也可以直接调用 scanAndUpload() 立刻检查一次。
```

- 启动时 `bindCommonServices()` 已自动 `start()`，开关默认打开；
- 登记目录持久化在 SharedPreferences，重启 App 后继续生效；
- 页面：`CsvUploadPage(services: services)`，入口「更多 → 通用基础模块 → CSV表格自动上传」，
  页面展示自动上传开关（默认开）、**「立刻同步」按钮**（立即执行 `scanAndUpload()` 并显示结果）、说明/登记目录/记录汇总；
- App 层导出侧（`lib/services/csv_auto_export.dart`）负责把 7 类 CSV 按「满 20 条/满 1 小时」云端导出到 `C3Records/`（写完立刻上传，手动离线导出写 `C3OfflineExports/` 不上传），
  再由本库自动上传；App 层仅负责调用导出接口。

## 上传规则（与架构文档 v4.8 一致）

- 扫描范围为已登记目录及其子目录下的 `.csv`（大小写不敏感）；文件正在写入（读前后大小/时间变化）跳过，下一轮再传；
- 云端路径：`{app}/CSV/{YYYY-MM}/文件名`
  - 月份取本地文件 `lastModified` 的 `YYYY-MM`；
  - 文件名保持原样（`{中文业务名}_{yyyyMMdd_HHmmss}.csv`）；
  - PUT 前 `PROPFIND` 同月目录查重，重名在扩展名前加 `_01`/`_02`（不覆盖）；
- 上传成功后**不删除本地 CSV**。

## CSV 内容/命名模板（`csv_format.dart`，架构文档 §6.5 schema=2）

所有 App 导出 CSV 统一走 `CsvFormat`，不要各写各的：

```dart
class CsvMeta {
  const CsvMeta({
    required String app,          // 云盘目录名，如 C3-4G
    required String appVersion,   // APK 版本号
    required String device,       // 型号 ASCII 清洗值（device_id）
    required String phoneModel,   // 原始型号 Build.MODEL
    required DateTime created,    // 生成时间（本地时间到秒）
    String timezone = '',         // 留空按 created 自动算，如 +08:00
  });
  String toLine();                // #meta,schema=2,app=...,app_version=...,device=...,phone_model=...,created=...,timezone=...
}

class CsvFormat {
  static const int schema = 2;
  static String build({required List<List<dynamic>> table, required CsvMeta meta});
  static String fileName(String businessName, DateTime createdAt); // {中文业务名}_{yyyyMMdd_HHmmss}.csv
  static String cleanBusinessName(String raw);
  static String cleanMetaValue(String raw);
  static String timestamp(DateTime t);        // yyyyMMdd_HHmmss
  static String timezoneOffset(DateTime t);   // +08:00
}
```

内容硬规则：**第 1 行 `#meta` 元数据 → 第 2 行表头 → 第 3 行起数据行**；
UTF-8 带 BOM（写文件时加 `\uFEFF`）；`#meta` 各值禁止半角逗号/双引号/换行（自动替换为空格）；
文件名时间戳必须与 `created` 一致。

App 层调用示例（本 App 封装在 `lib/services/csv_export.dart`）：

```dart
await CsvExport.writeAndShare(
  businessName: CsvExport.businessPcbTest, // 中文业务名
  table: rows,                             // 第 1 行表头，其余数据
); // 写 C3Records/{中文业务名}_{时间}.csv + 登记目录（写完立刻上传）+ 调分享
```


## 本地上传记录表（“配置表格”）

- 位置：`{App 文档目录}/common/csv_upload/ledger.csv`（UTF-8 带 BOM，可直接用 Excel 打开）
- 列：`local_path,size_bytes,modified_ms,status,remote_path,error,updated_at`
  - `status`：`pending`（待传）/ `uploaded`（已传）/ `failed`（失败待重试）
- 去重/补传逻辑：
  - 同一 `local_path` 记录为 `uploaded` 且 `size_bytes`、`modified_ms` 与当前文件一致 → 跳过，不重复上传；
  - 本地文件内容变化（大小/修改时间变化）→ 当作新版本重新上传（云端自动加 `_01` 不覆盖）；
  - `pending` / `failed` → 下一轮自动重试；持久化保证重启 App 不丢状态、不遗漏；
  - 每成功/失败一个文件都会落盘记录表，避免中途被杀丢记录。
