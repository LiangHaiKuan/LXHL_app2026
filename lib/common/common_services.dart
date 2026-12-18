import 'anomaly_stats/anomaly_stats_service.dart';
import 'config/common_config.dart';
import 'feedback/feedback_service.dart';
import 'update/update_service.dart';
import 'webdav/dav_client.dart';
import 'webdav/http_dav_client.dart';

/// 通用基础模块服务容器：把 WebDAV 客户端与三个模块的接口装配在一起。
///
/// 页面/业务层只依赖这里的接口（`services.update` / `services.feedback` /
/// `services.anomalyStats`），以后换存储后端或做单元测试时替换实现即可。
class CommonServices {
  CommonServices({
    required this.config,
    required this.dav,
    required this.update,
    required this.feedback,
    required this.anomalyStats,
  });

  factory CommonServices.fromConfig(CommonConfig config) {
    final dav = HttpDavClient(config);
    return CommonServices(
      config: config,
      dav: dav,
      update: WebDavUpdateService(dav: dav, config: config),
      feedback: WebDavFeedbackService(dav: dav, config: config),
      anomalyStats: WebDavAnomalyStatsService(dav: dav, config: config),
    );
  }

  /// 全局默认实例（从 `--dart-define` 读取配置）。
  static final CommonServices instance =
      CommonServices.fromConfig(const CommonConfig());

  final CommonConfig config;
  final DavClient dav;
  final UpdateService update;
  final FeedbackService feedback;
  final AnomalyStatsService anomalyStats;
}
