import 'dart:convert';

import 'package:http/http.dart' as http;

import '../common_config.dart';

/// 坚果云账号本月剩余流量（字节）。
class CloudTrafficQuota {
  const CloudTrafficQuota({
    this.uploadRemainingBytes,
    this.downloadRemainingBytes,
  });

  /// 本月剩余上传流量（freeUpRate），未知为 null。
  final int? uploadRemainingBytes;

  /// 本月剩余下载流量（freeDownRate），未知为 null。
  final int? downloadRemainingBytes;

  bool get hasAnyValue =>
      uploadRemainingBytes != null || downloadRemainingBytes != null;
}

/// 坚果云账号流量查询接口（启动浮窗用）。
///
/// 说明：坚果云没有公开的流量查询 API；网页接口
/// `https://www.jianguoyun.com/d/ajax/userop/getUserInfo?start=1`
/// 返回 `freeUpRate`（剩余上传）/`freeDownRate`（剩余下载）/`usedUpRate` 等字段，
/// 但它**只认网页登录 Cookie，不认 WebDAV 应用密码**。
///
/// 当前占位策略：
/// - `CommonConfig.jianguoWebCookie` 为空（默认）时直接返回 null，不发请求，
///   界面显示「--（暂未接入）」；
/// - 以后在打包时通过 `--dart-define=JIANGUO_WEB_COOKIE="..."` 注入网页 Cookie，
///   就能直接启用真实流量查询，App 代码不用改。
abstract class CloudQuotaService {
  /// 查询本月剩余上传/下载流量；未配置 Cookie 或查询失败返回 null。
  Future<CloudTrafficQuota?> fetchMonthlyTraffic();
}

class HttpCloudQuotaService implements CloudQuotaService {
  HttpCloudQuotaService({
    required this.config,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final CommonConfig config;
  final http.Client _client;

  static const String _userInfoUrl =
      'https://www.jianguoyun.com/d/ajax/userop/getUserInfo?start=1';

  @override
  Future<CloudTrafficQuota?> fetchMonthlyTraffic() async {
    final cookie = config.jianguoWebCookie.trim();
    if (cookie.isEmpty) return null; // 占位：未配置网页登录 Cookie
    try {
      final resp = await _client.get(
        Uri.parse(_userInfoUrl),
        headers: {
          'Cookie': cookie,
          'User-Agent': 'Mozilla/5.0',
          'Accept': 'application/json, text/plain, */*',
          'Referer': 'https://www.jianguoyun.com/',
        },
      ).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final json = jsonDecode(utf8.decode(resp.bodyBytes));
      if (json is! Map<String, dynamic>) return null;
      final quota = CloudTrafficQuota(
        uploadRemainingBytes: _toInt(json['freeUpRate']),
        downloadRemainingBytes: _toInt(json['freeDownRate']),
      );
      return quota.hasAnyValue ? quota : null;
    } catch (_) {
      return null;
    }
  }

  static int? _toInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }
}
