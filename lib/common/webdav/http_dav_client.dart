import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../common_config.dart';
import '../quota/local_traffic_quota.dart';
import 'dav_client.dart';
import 'dav_models.dart';

/// 基于坚果云 WebDAV（HTTPS + Basic Auth）的默认实现。
///
/// 约定与坑位详见 docs/手机App与坚果云盘通信架构设计.md：
/// - 认证：`Authorization: Basic base64(邮箱:第三方应用密码)`；
/// - PROPFIND 的 href 是 UTF-8 百分号编码，解析后 `Uri.decodeComponent`；
/// - MKCOL 已存在实测返回 201，201/405 都当成功，父缺 409 先建父；
/// - 下载大文件流式写盘，并核对落盘字节数 == Content-Length；
/// - **本机流量配额**：每次请求前检查 [TrafficQuotaService.blockReason]，
///   超限（上传 100MB / 下载 300MB 每 30 天）且未解锁时抛 `DavException(403, ...)`；
///   每次请求结束后把实际上传/下载字节记入配额服务。
class HttpDavClient implements DavClient {
  HttpDavClient(
    this.config, {
    http.Client? client,
    TrafficQuotaService? quota,
  })  : _client = client ?? http.Client(),
        _quota = quota ?? LocalTrafficQuotaService(config);

  final CommonConfig config;
  final http.Client _client;
  final TrafficQuotaService _quota;

  static const Duration _timeout = Duration(seconds: 30);

  static const String _propfindBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop>'
      '<d:displayname/><d:getcontentlength/><d:getlastmodified/>'
      '<d:resourcetype/>'
      '</d:prop></d:propfind>';

  /// 本机流量超限且未解锁时拦截请求（状态码 [kDavTrafficQuotaExceededCode]）。
  Future<void> _guardQuota() async {
    final reason = await _quota.blockReason();
    if (reason != null) {
      throw DavException(kDavTrafficQuotaExceededCode, reason);
    }
  }

  Map<String, String> get _authHeaders {
    if (!config.hasDavCredentials) {
      throw const DavException(
        401,
        '未配置坚果云凭证（打包时通过 DAV_USERNAME / DAV_PASSWORD 注入）',
      );
    }
    final token = base64Encode(
      utf8.encode('${config.username}:${config.password}'),
    );
    return {'Authorization': 'Basic $token'};
  }

  String _brief(String body) {
    final oneLine = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length <= 160 ? oneLine : '${oneLine.substring(0, 160)}…';
  }

  @override
  Future<List<DavEntry>> propfind(String path, {int depth = 1}) async {
    await _guardQuota();
    final request = http.Request('PROPFIND', config.davUri(path))
      ..headers.addAll(_authHeaders)
      ..headers['Depth'] = '$depth'
      ..headers['Content-Type'] = 'application/xml; charset=utf-8'
      ..body = _propfindBody;
    final streamed = await _client.send(request).timeout(_timeout);
    final bytes = await streamed.stream.toBytes();
    final body = utf8.decode(bytes, allowMalformed: true);
    await _quota.recordUpload(utf8.encode(_propfindBody).length);
    await _quota.recordDownload(bytes.length);
    if (streamed.statusCode == 404) {
      throw DavException(404, '路径不存在：$path');
    }
    if (streamed.statusCode != 207 && streamed.statusCode != 200) {
      throw DavException(
        streamed.statusCode,
        'PROPFIND $path 失败：${_brief(body)}',
      );
    }
    return _parseMultiStatus(body);
  }

  @override
  Future<bool> exists(String path) async {
    try {
      await propfind(path, depth: 0);
      return true;
    } on DavException catch (e) {
      if (e.statusCode == 404) return false;
      rethrow;
    }
  }

  @override
  Future<List<int>> getBytes(String path) async {
    await _guardQuota();
    final response =
        await _client.get(config.davUri(path), headers: _authHeaders).timeout(
              _timeout,
            );
    await _quota.recordDownload(response.bodyBytes.length);
    if (response.statusCode != 200) {
      throw DavException(
        response.statusCode,
        'GET $path 失败：${_brief(response.body)}',
      );
    }
    return response.bodyBytes;
  }

  @override
  Future<void> downloadToFile(
    String path,
    String localPath, {
    void Function(int received, int? total)? onProgress,
  }) async {
    await _guardQuota();
    final request = http.Request('GET', config.davUri(path))
      ..headers.addAll(_authHeaders);
    // 升级包 20~100MB：连接/首包 20 秒，之后读流每 120 秒无数据才算超时
    // （架构文档 §6.1：连接 15s、读写 ≥120s，别用默认短超时）。
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      final errorBytes = await response.stream.toBytes();
      await _quota.recordDownload(errorBytes.length);
      throw DavException(
        response.statusCode,
        '下载 $path 失败：${_brief(utf8.decode(errorBytes, allowMalformed: true))}',
      );
    }
    final total = response.contentLength;
    final file = File(localPath);
    await file.parent.create(recursive: true);
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk
          in response.stream.timeout(const Duration(seconds: 120))) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
    } finally {
      await sink.close();
      if (received > 0) {
        try {
          await _quota.recordDownload(received);
        } catch (_) {
          // 流量记账失败不覆盖下载本身的异常。
        }
      }
    }
    if (total != null && total >= 0 && received != total) {
      throw DavException(
        -1,
        '下载不完整：$path 期望 $total 字节，实际落盘 $received 字节',
      );
    }
  }

  @override
  Future<void> putBytes(
    String path,
    List<int> bytes, {
    String? contentType,
  }) async {
    await _guardQuota();
    final request = http.Request('PUT', config.davUri(path))
      ..headers.addAll(_authHeaders)
      ..headers['Content-Type'] = contentType ?? 'application/octet-stream'
      ..bodyBytes = bytes;
    final streamed = await _client.send(request).timeout(_timeout);
    final respBytes = await streamed.stream.toBytes();
    final body = utf8.decode(respBytes, allowMalformed: true);
    await _quota.recordUpload(bytes.length);
    await _quota.recordDownload(respBytes.length);
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw DavException(
        streamed.statusCode,
        'PUT $path 失败：${_brief(body)}',
      );
    }
  }

  @override
  Future<void> putText(
    String path,
    String text, {
    String contentType = 'text/plain; charset=utf-8',
  }) {
    return putBytes(path, utf8.encode(text), contentType: contentType);
  }

  @override
  Future<void> ensureDir(String path) async {
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    var current = '';
    for (final segment in segments) {
      current = current.isEmpty ? segment : '$current/$segment';
      await _guardQuota();
      final request = http.Request('MKCOL', config.davUri(current))
        ..headers.addAll(_authHeaders);
      final streamed = await _client.send(request).timeout(_timeout);
      final respBytes = await streamed.stream.toBytes();
      final body = utf8.decode(respBytes, allowMalformed: true);
      await _quota.recordDownload(respBytes.length);
      final code = streamed.statusCode;
      // 已存在实测返回 201；兼容 200/204/405。
      if (code == 200 || code == 201 || code == 204 || code == 405) {
        continue;
      }
      throw DavException(code, 'MKCOL $current 失败：${_brief(body)}');
    }
  }

  static List<DavEntry> _parseMultiStatus(String xml) {
    final responseRe = RegExp(
      r'<(?:[A-Za-z0-9]+:)?response\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9]+:)?response>',
    );
    final entries = <DavEntry>[];
    for (final match in responseRe.allMatches(xml)) {
      final block = match.group(1) ?? '';
      final hrefRaw = _tag(block, 'href');
      if (hrefRaw == null || hrefRaw.isEmpty) continue;
      String href;
      try {
        href = Uri.decodeComponent(hrefRaw);
      } catch (_) {
        href = hrefRaw;
      }
      final isDirectory = href.endsWith('/') ||
          (_tag(block, 'resourcetype')?.contains('collection') ?? false);
      final trimmed = href.replaceAll(RegExp(r'/+$'), '');
      final name = trimmed.split('/').last;
      if (name.isEmpty) continue;
      final sizeText = _tag(block, 'getcontentlength');
      entries.add(
        DavEntry(
          name: name,
          href: href,
          isDirectory: isDirectory,
          size: sizeText == null ? null : int.tryParse(sizeText),
          lastModified: _tag(block, 'getlastmodified'),
        ),
      );
    }
    return entries;
  }

  static String? _tag(String xml, String tag) {
    final re = RegExp(
      '<(?:[A-Za-z0-9]+:)?$tag\\b[^>]*>([\\s\\S]*?)</(?:[A-Za-z0-9]+:)?$tag>',
    );
    final value = re.firstMatch(xml)?.group(1)?.trim();
    if (value == null) return null;
    return value.replaceAll(RegExp(r'^<!\[CDATA\[|\]\]>$'), '').trim();
  }
}
