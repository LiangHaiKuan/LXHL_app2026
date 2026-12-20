import 'dav_models.dart';

/// WebDAV 客户端抽象接口（通用基础模块唯一访问坚果云盘的入口）。
///
/// `path` 全部相对总目录 `LXHL_app_data/`，例如 `app1/feedback.txt`；
/// 前导 `/` 可带可不带。实现见 `HttpDavClient`，测试或换存储后端时替换即可。
abstract class DavClient {
  /// 列目录（Depth: 1）或取单个资源元信息（Depth: 0）。
  ///
  /// 目录不存在（404）时抛出 [DavException]，由调用方决定是否忽略。
  Future<List<DavEntry>> propfind(String path, {int depth = 1});

  /// 资源是否存在（PROPFIND Depth: 0，404 返回 false）。
  Future<bool> exists(String path);

  /// 读取小文件（配置 / txt 等）全部字节。
  Future<List<int>> getBytes(String path);

  /// 流式下载到本地文件（升级包等大文件，不整包读进内存）。
  ///
  /// 落盘字节数会与 Content-Length 核对；不一致抛 [DavException]。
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

  /// 逐级 MKCOL 建目录（已存在 201/405 都当成功，父目录缺失先建父）。
  Future<void> ensureDir(String path);
}
