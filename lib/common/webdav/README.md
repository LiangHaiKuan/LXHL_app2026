# 坚果云 WebDAV 接口库（`lib/common/webdav/`）

职责：所有通用模块访问坚果云的唯一底层接口（Basic Auth、PROPFIND、GET、PUT、MKCOL、路径与编码约定）。

## 接口（`DavClient`）

```dart
abstract class DavClient {
  /// 列目录（Depth:1）或取单文件元信息（Depth:0）；404 抛 DavException。
  Future<List<DavEntry>> propfind(String path, {int depth = 1});

  /// 资源是否存在（404 返回 false）。
  Future<bool> exists(String path);

  /// 读取小文件全部字节（配置 / txt / CSV 等）。
  Future<List<int>> getBytes(String path);

  /// 流式下载到本地文件，核对落盘字节数 == Content-Length。
  Future<void> downloadToFile(
    String path,
    String localPath, {
    void Function(int received, int? total)? onProgress,
  });

  /// 上传/覆盖文件（PUT）。
  Future<void> putBytes(String path, List<int> bytes, {String? contentType});

  /// PUT 纯文本（UTF-8）。
  Future<void> putText(
    String path,
    String text, {
    String contentType = 'text/plain; charset=utf-8',
  });

  /// 逐级 MKCOL 建目录（已存在 200/201/204/405 都视为成功）。
  Future<void> ensureDir(String path);
}
```

默认实现：`HttpDavClient(CommonConfig config)`（`http_dav_client.dart`）。
调用入口：`CommonServices.instance.dav`（业务层通过各功能库间接调用）。

## 约定

- 鉴权：`Authorization: Basic base64(邮箱:第三方应用密码)`，凭证来自 `CommonConfig`（`common_config.dart` 写死默认值，可 `--dart-define=DAV_USERNAME/DAV_PASSWORD` 覆盖）
- 路径：全部相对总目录 `LXHL_app_data/`，逐段 UTF-8 百分号编码（`CommonConfig.davUri`）；目录名全 ASCII，中文只允许出现在 CSV 文件名
- PROPFIND href 先 URL 解码再取文件名；`MKCOL` 已存在返回 201/405 都当成功
- 超时：普通请求 30 秒；大文件下载建连 20 秒、读流 120 秒无数据才算超时
- 路径工具见 `dav_paths.dart`（`updateDir` / `defaultConfig` / `feedbackFile` / `csvMonthDir` / 共享 `LXHL_anomaly_stats/config.json` 等）
