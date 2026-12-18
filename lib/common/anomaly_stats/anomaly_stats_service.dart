import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../config/common_config.dart';
import '../webdav/dav_client.dart';
import '../webdav/dav_models.dart';
import '../webdav/dav_paths.dart';
import 'anomaly_stats_models.dart';

/// 异常调查统计表接口：读取共享只读 `LXHL_anomaly_stats/config.json`
/// 的 `surveys`（代号 -> 飞书问卷链接）。
///
/// 约定（架构文档 §6.6）：
/// - App 只读不写；
/// - 仅进入页面 / 手动「刷新」时 GET，不做自动刷新 / 定时轮询；
/// - 忽略 `_` 开头注释字段；未知字段忽略；只接受 `http://` / `https://` 链接；
/// - 失败兜底：用本地缓存的上次成功内容；没有缓存提示「异常统计配置暂不可用」。
abstract class AnomalyStatsService {
  /// 强制从云端拉取；成功后把原始配置写入本地缓存。
  Future<AnomalyStatsConfig> fetchConfig();

  /// 读取上次成功拉取的本地缓存；没有或损坏返回 null。
  Future<AnomalyStatsConfig?> loadCachedConfig();
}

class WebDavAnomalyStatsService implements AnomalyStatsService {
  WebDavAnomalyStatsService({required this.dav, required this.config});

  final DavClient dav;
  final CommonConfig config;

  static const String _cacheKey = 'common_anomaly_stats_config_v1';

  @override
  Future<AnomalyStatsConfig> fetchConfig() async {
    final bytes = await dav.getBytes(DavPaths.anomalyStatsConfig);
    final text = utf8.decode(bytes, allowMalformed: true);
    final parsed = _parseConfig(text);
    await _saveCache(text);
    return parsed;
  }

  @override
  Future<AnomalyStatsConfig?> loadCachedConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final text = prefs.getString(_cacheKey);
      if (text == null || text.trim().isEmpty) return null;
      return _parseConfig(text);
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveCache(String text) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, text);
    } catch (_) {
      // 缓存写失败不影响云端结果展示。
      return;
    }
  }

  static AnomalyStatsConfig _parseConfig(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (e) {
      throw CommonModuleException('异常统计配置不是合法 JSON：$e');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const CommonModuleException('异常统计配置格式错误：根节点不是对象');
    }
    final schemaRaw = decoded['schema'];
    final schema = schemaRaw is int ? schemaRaw : 1;
    final surveys = <AnomalySurvey>[];
    final rawSurveys = decoded['surveys'];
    if (rawSurveys is Map) {
      for (final entry in rawSurveys.entries) {
        final code = entry.key.toString();
        // 跳过 `_comment` 之类的注释字段。
        if (code.startsWith('_')) continue;
        final url = entry.value;
        if (url is! String) continue;
        final trimmed = url.trim();
        if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
          continue;
        }
        surveys.add(AnomalySurvey(code: code, url: trimmed));
      }
    }
    return AnomalyStatsConfig(schema: schema, surveys: surveys);
  }
}
