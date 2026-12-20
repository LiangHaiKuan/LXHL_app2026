import 'anomaly_stats/anomaly_stats_service.dart';
import 'cloud_txt/cloud_txt_service.dart';
import 'common_config.dart';
import 'config_sync/config_sync_service.dart';
import 'csv_upload/csv_upload_service.dart';
import 'debug/debug_service.dart';
import 'feedback/feedback_service.dart';
import 'quota/local_traffic_quota.dart';
import 'update/update_service.dart';
import 'webdav/dav_client.dart';
import 'webdav/http_dav_client.dart';

/// 通用基础模块服务容器：把 WebDAV 客户端与各模块的接口装配在一起。
///
/// 页面/业务层只依赖这里的接口（`services.update` / `services.feedback` /
/// `services.cloudTxt` / `services.anomalyStats` / `services.csvUpload` /
/// `services.configSync` / `services.debug`），以后换存储后端或做单元测试时替换实现即可。
class CommonServices {
  CommonServices({
    required this.config,
    required this.dav,
    required this.update,
    required this.feedback,
    required this.cloudTxt,
    required this.trafficQuota,
    required this.anomalyStats,
    required this.csvUpload,
    required this.configSync,
    required this.debug,
  });

  factory CommonServices.fromConfig(CommonConfig config) {
    final quota = LocalTrafficQuotaService(config);
    final dav = HttpDavClient(config, quota: quota);
    return CommonServices(
      config: config,
      dav: dav,
      update: WebDavUpdateService(dav: dav, config: config),
      feedback: WebDavFeedbackService(dav: dav, config: config),
      cloudTxt: WebDavCloudTxtService(dav: dav),
      trafficQuota: quota,
      anomalyStats: WebDavAnomalyStatsService(dav: dav, config: config),
      csvUpload: WebDavCsvUploadService(dav: dav, config: config),
      configSync: WebDavConfigSyncService(dav: dav, config: config),
      debug: const LocalDebugService(),
    );
  }

  /// 全局默认实例（库内兜底用；App 启动时通过 [configure] 绑定本 App 目录）。
  static CommonServices _instance =
      CommonServices.fromConfig(const CommonConfig());

  static CommonServices get instance => _instance;

  /// 由 App 层注入配置（主要是云盘目录名 `appCode`），重新装配全局实例。
  ///
  /// 约定：App 启动、`runApp` 之前调用一次；库内不写死具体 App 的目录。
  static void configure(CommonConfig config) {
    _instance = CommonServices.fromConfig(config);
  }

  final CommonConfig config;
  final DavClient dav;
  final UpdateService update;
  final FeedbackService feedback;
  final CloudTxtService cloudTxt;
  final TrafficQuotaService trafficQuota;
  final AnomalyStatsService anomalyStats;
  final CsvUploadService csvUpload;
  final ConfigSyncService configSync;
  final DebugService debug;
}
