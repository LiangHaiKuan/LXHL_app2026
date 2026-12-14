/// 【接口层 · 第 3 层】HTTP 传输：登录、token 刷新、重试、单平台请求。
///
/// 这一层**只管"把请求发出去、把 JSON 拿回来"**，不认识任何业务字段。
/// 平台换鉴权方式（Bearer → 别的）、换登录路径、换错误码约定时改这里。
///
/// 目录约定见 `lib/api/README.md`。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/logger.dart';
import '../core/platform_config.dart';
import 'endpoints.dart';
import 'fields.dart';

/// 接口层统一异常。业务层只需要 `catch (e)` 拿字符串展示。
class ApiException implements Exception {
  final String message;
  final int? statusCode;

  const ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// 统一解包 yudao 风格响应体 `{code, msg, data}`。
///
/// 不是 JSON 对象就当服务器异常抛出——比让调用方拿到 null 再崩得莫名其妙好。
Map<String, dynamic> decodeEnvelope(http.Response response) {
  try {
    final value = jsonDecode(response.body);
    if (value is Map<String, dynamic>) return value;
    throw const FormatException('返回不是 JSON 对象');
  } catch (_) {
    throw ApiException('服务器返回异常：HTTP ${response.statusCode}');
  }
}

/// 一个平台的会话：独立保存 token / 过期时间 / 登录去重 / 连接池。
///
/// 多个平台互不影响，任何一个平台挂了不拖累其它平台。
class PlatformSession {
  PlatformSession(this.cfg);

  final PlatformConfig cfg;
  final http.Client httpClient = http.Client();

  String? token;
  DateTime? expiry;
  Future<void>? loginFuture;

  bool get usable => cfg.enabled && cfg.baseUrl.trim().isNotEmpty;

  String get root {
    final b = cfg.baseUrl.trim();
    return b.endsWith('/') ? b.substring(0, b.length - 1) : b;
  }

  /// 请求头。`visitTenantId` 用于"切到设备所在租户取数据"。
  Map<String, String> headers({int? visitTenantId}) {
    final map = <String, String>{
      ApiHeaders.tenantId: cfg.tenantId,
      ApiHeaders.authorization: '${ApiParam.bearerPrefix}${token ?? ''}',
      ApiHeaders.contentType: ApiParam.jsonContentType,
    };
    if (visitTenantId != null) {
      map[ApiHeaders.visitTenantId] = '$visitTenantId';
    }
    return map;
  }

  /// 登录。平台网关（nginx）偶发 502，重试即可恢复，
  /// 不能让一次抖动就把"登录不上"暴露给产线。
  Future<void> login() async {
    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        final response = await httpClient
            .post(
              Uri.parse('$root${ApiPath.login}'),
              headers: {
                ApiHeaders.tenantId: cfg.tenantId,
                ApiHeaders.contentType: ApiParam.jsonContentType,
              },
              body: jsonEncode({
                PlatformField.username: cfg.username,
                PlatformField.password: cfg.password,
              }),
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode >= 500 && attempt < 3) {
          AppLogger.instance.error(
            '${cfg.displayName} 登录遇到 HTTP ${response.statusCode}，'
            '${attempt * 2} 秒后重试',
          );
          await Future<void>.delayed(Duration(seconds: attempt * 2));
          continue;
        }
        final json = decodeEnvelope(response);
        if (json[PlatformField.code] != 0 || json[PlatformField.data] is! Map) {
          throw ApiException(
            '平台登录失败：${json[PlatformField.msg] ?? '未知错误'}',
          );
        }
        final data = json[PlatformField.data] as Map;
        token = data[PlatformField.accessToken]?.toString();
        final expires = PlatformReader.asInt(data[PlatformField.expiresTime]) ?? 0;
        // 平台 token 有效期约 30 分钟；提前 1 分钟刷新，避免边界过期。
        expiry = expires > 0
            ? DateTime.fromMillisecondsSinceEpoch(expires)
            : DateTime.now().add(const Duration(minutes: 30));
        AppLogger.instance.info('平台登录成功：${cfg.displayName}');
        return;
      } on TimeoutException {
        if (attempt < 3) {
          await Future<void>.delayed(Duration(seconds: attempt * 2));
          continue;
        }
        throw ApiException('${cfg.displayName} 登录超时，请检查手机网络');
      } on SocketException {
        if (attempt < 3) {
          await Future<void>.delayed(Duration(seconds: attempt * 2));
          continue;
        }
        throw ApiException('${cfg.displayName} 登录失败：网络连接失败');
      }
    }
  }

  /// 保证 token 可用；并发请求共用同一个登录 Future，
  /// 避免同时打多次登录互相覆盖 token。
  Future<void> ensureLogin() async {
    final needLogin = token == null ||
        expiry == null ||
        DateTime.now().isAfter(expiry!.subtract(const Duration(minutes: 1)));
    if (!needLogin) return;
    final future = loginFuture ??= login();
    try {
      await future;
    } finally {
      loginFuture = null;
    }
  }

  /// 发一个请求并解包。GET 是幂等的，最多重试 3 次；
  /// 下发类 POST 不盲目重试，否则可能重复执行设备动作。
  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
    int? visitTenantId,
    bool retryAuth = true,
  }) async {
    await ensureLogin();
    // Dart 的 Uri.queryParameters 只接受 String，传 int 会抛类型错误。
    final safeQuery = query?.map((key, value) => MapEntry(key, value?.toString()));
    final uri = Uri.parse('$root$path').replace(queryParameters: safeQuery);
    final attempts = method == 'GET' ? 3 : 1;

    for (var attempt = 1; attempt <= attempts; attempt++) {
      final httpRequest = http.Request(method, uri);
      httpRequest.headers.addAll(headers(visitTenantId: visitTenantId));
      if (body != null) httpRequest.body = jsonEncode(body);
      try {
        final streamed =
            await httpClient.send(httpRequest).timeout(const Duration(seconds: 20));
        final response = await http.Response.fromStream(streamed);
        if (response.statusCode >= 500) {
          if (attempt < attempts) {
            AppLogger.instance.error(
              '${cfg.displayName} $path 遇到 HTTP ${response.statusCode}，'
              '${attempt * 2} 秒后重试',
            );
            await Future<void>.delayed(Duration(seconds: attempt * 2));
            continue;
          }
          throw ApiException(
            '平台网关异常（HTTP ${response.statusCode}），服务器暂时不可用，请稍后重试',
            statusCode: response.statusCode,
          );
        }
        final json = decodeEnvelope(response);
        if ((response.statusCode == 401 || json[PlatformField.code] == 401) &&
            retryAuth) {
          // token 过期：清掉重新登录，再重放一次（只重放一次，防止死循环）。
          token = null;
          await login();
          return await request(
            method,
            path,
            query: query,
            body: body,
            visitTenantId: visitTenantId,
            retryAuth: false,
          );
        }
        if (response.statusCode >= 400 || json[PlatformField.code] != 0) {
          throw ApiException(
            '接口失败：${json[PlatformField.msg] ?? 'HTTP ${response.statusCode}'}',
            statusCode: response.statusCode,
          );
        }
        return json;
      } on TimeoutException {
        if (attempt < attempts) {
          await Future<void>.delayed(Duration(seconds: attempt * 2));
          continue;
        }
        throw const ApiException('网络超时，请检查手机网络');
      } on SocketException {
        if (attempt < attempts) {
          await Future<void>.delayed(Duration(seconds: attempt * 2));
          continue;
        }
        throw const ApiException('网络连接失败，请检查手机网络');
      } on http.ClientException {
        if (attempt < attempts) {
          await Future<void>.delayed(Duration(seconds: attempt * 2));
          continue;
        }
        throw const ApiException('网络连接被中断，请检查手机网络');
      }
    }
    throw const ApiException('请求失败，请重试');
  }

  /// 取二进制流（音频下载用）。调用方自己判 HTTP 码和内容。
  Future<http.StreamedResponse> sendBinary(
    String path, {
    Map<String, dynamic>? query,
    required int visitTenantId,
  }) async {
    await ensureLogin();
    final safeQuery = query?.map((key, value) => MapEntry(key, value?.toString()));
    final uri = Uri.parse('$root$path').replace(queryParameters: safeQuery);
    final request = http.Request('GET', uri);
    // 这个接口的租户头跟查询类接口**不一样**：
    //   tenant-id       = 登录账号自己的租户（admin 属于 1）
    //   visit-tenant-id = 设备所在租户
    // 填反了会 HTTP 200 + 66 字节 JSON 拒绝：
    //   {"code":403,"msg":"您无权访问该租户的数据","data":null}
    request.headers.addAll(headers(visitTenantId: visitTenantId));
    return httpClient.send(request).timeout(const Duration(seconds: 30));
  }

  /// 测试这个配置能不能登录（平台管理页「测试连接」用）。
  static Future<String> probe(PlatformConfig cfg) async {
    final temp = PlatformSession(cfg);
    try {
      final response = await temp.httpClient
          .post(
            Uri.parse('${temp.root}${ApiPath.login}'),
            headers: {
              ApiHeaders.tenantId: cfg.tenantId,
              ApiHeaders.contentType: ApiParam.jsonContentType,
            },
            body: jsonEncode({
              PlatformField.username: cfg.username,
              PlatformField.password: cfg.password,
            }),
          )
          .timeout(const Duration(seconds: 15));
      final json = jsonDecode(response.body);
      if (json is Map && json[PlatformField.code] == 0) {
        return '连接正常';
      }
      return '登录失败：${json is Map ? json[PlatformField.msg] : '未知返回'}';
    } catch (e) {
      return '连接失败：$e';
    } finally {
      temp.httpClient.close();
    }
  }

  void close() => httpClient.close();
}
