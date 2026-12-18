/// 异常调查统计表配置模型（共享只读 `LXHL_anomaly_stats/config.json`）。
class AnomalySurvey {
  const AnomalySurvey({required this.code, required this.url});

  /// 问卷代号，例如 `C3` / `R4-6` / `T11`。
  final String code;

  /// 飞书问卷链接（仅接受 http/https）。
  final String url;
}

class AnomalyStatsConfig {
  const AnomalyStatsConfig({
    this.schema = 1,
    this.surveys = const [],
  });

  /// 配置结构版本（当前 1）。
  final int schema;

  /// 问卷列表（按配置顺序）。
  final List<AnomalySurvey> surveys;

  /// 按代号取问卷链接；不存在返回 null。
  AnomalySurvey? findByCode(String code) {
    for (final s in surveys) {
      if (s.code == code) return s;
    }
    return null;
  }
}
