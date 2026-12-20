/// WebDAV 目录项（PROPFIND 解析后的统一模型）。
class DavEntry {
  const DavEntry({
    required this.name,
    required this.href,
    required this.isDirectory,
    this.size,
    this.lastModified,
    this.path,
  });

  /// 解码后的文件名（目录不含结尾 `/`）。
  final String name;

  /// 服务端返回的 href（已 `Uri.decodeComponent`）。
  final String href;

  final bool isDirectory;

  /// 文件大小（字节）；目录为 null。
  final int? size;

  /// 服务端返回的最后修改时间（原始字符串，按需解析）。
  final String? lastModified;

  /// 解码后的资源路径（由调用方按需填充，例如相对总目录的路径）。
  final String? path;

  DavEntry copyWith({String? path}) => DavEntry(
        name: name,
        href: href,
        isDirectory: isDirectory,
        size: size,
        lastModified: lastModified,
        path: path ?? this.path,
      );

  @override
  String toString() =>
      'DavEntry(name: $name, dir: $isDirectory, size: $size, path: $path)';
}

/// 本机流量配额超限（**不是 HTTP 状态**：请求在发出前被本机拦截，
/// 用作 [DavException.statusCode]，上层按此提示去解锁）。
const int kDavTrafficQuotaExceededCode = 499;

/// WebDAV 请求异常（带 HTTP 状态码，便于上层区分 401/403/404/429/503）。
class DavException implements Exception {
  const DavException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'DavException($statusCode): $message';
}

/// 通用基础模块异常（本地业务/参数校验错误）。
class CommonModuleException implements Exception {
  const CommonModuleException(this.message);

  final String message;

  @override
  String toString() => message;
}
