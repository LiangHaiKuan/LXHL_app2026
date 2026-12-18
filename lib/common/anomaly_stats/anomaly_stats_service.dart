import 'dart:convert';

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
/// - 仅手动「刷新」时 GET，不做自动刷新 / 定时轮询；
/// - 忽略 `_` 开头注释字段；未知字段忽略；只接受 `http://` / `https://` 链接。
abstract class AnomalyStatsService {
  Future<AnomalyStatsConfig> fetchConfig();
}

class WebDavAnomalyStatsService implements AnomalyStatsService {
  WebDavAnomalyStatsService({required this.dav, required this.config});

  final DavClient dav;
  final CommonConfig config;

  @override
  Future<AnomalyStatsConfig> fetchConfig() async {
    final bytes = await dav.getBytes(DavPaths.anomalyStatsConfig);
    final text = utf8.decode(bytes, allowMalformed: true);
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
