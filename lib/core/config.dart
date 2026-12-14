class AppConfig {
  static const defaultBaseUrl = 'http://39.108.176.89/iot/admin-api';
  static const defaultUsername = 'admin';
  static const defaultPassword = 'LXHL@20260901';
  static const defaultTenantId = '1';

  // C3 量产批次默认协议。若后续出现其它协议，可在这里扩展。
  static const defaultProtocol = 'self4g';
}

class TestConfig {
  /// 4G 信号强度阈值，单位是设备自己上报的档位（0~31，31 最强）。
  ///
  /// 4g_rssi 是模组已经换算好的等级值，不是 dBm，没有正负号：
  /// 23 就是 23，越大越好。判定规则：rssi >= 阈值 即为信号合格。
  /// 默认 23（2026-12-14 起，原 20）：现场要求"信号偏弱的机器不能放行"。
  int rssiThreshold;
  int playDurationMs;
  int waitSeconds;
  double audioThreshold;

  /// 「下发开始录音」之前的静置延时（秒）。
  ///
  /// 刚下发完「结束录音」/刚刷过心跳时立刻开始录音，设备可能还没收尾完，
  /// 留一点余量更稳。具体多少最合适还没定论，先给 1 秒，现场可调。
  int preRecordDelaySeconds;

  TestConfig({
    this.rssiThreshold = 23,
    this.playDurationMs = 2000,
    this.waitSeconds = 10,
    this.audioThreshold = 0.15,
    this.preRecordDelaySeconds = 1,
  });

  Map<String, dynamic> toJson() => {
        'rssiThreshold': rssiThreshold,
        'playDurationMs': playDurationMs,
        'waitSeconds': waitSeconds,
        'audioThreshold': audioThreshold,
        'preRecordDelaySeconds': preRecordDelaySeconds,
      };

  factory TestConfig.fromJson(Map<String, dynamic> json) => TestConfig(
        rssiThreshold: (json['rssiThreshold'] as num?)?.toInt() ?? 23,
        playDurationMs: (json['playDurationMs'] as num?)?.toInt() ?? 2000,
        waitSeconds: (json['waitSeconds'] as num?)?.toInt() ?? 10,
        audioThreshold: (json['audioThreshold'] as num?)?.toDouble() ?? 0.15,
        preRecordDelaySeconds: (json['preRecordDelaySeconds'] as num?)?.toInt() ?? 1,
      );
}

/// 老化验收配置。
///
/// 老化场景和 PCB 测试的区别：设备自己一直在循环放「2 秒静音 + 1 秒 1kHz」，
/// 录音是设备按 5 分钟一段自动切片上传的，所以不需要我们播放声音、也不需要
/// 开/关录音去造一条音频，直接去云端翻最近的整段录音来分析即可。
class AgingConfig {
  /// 4G 信号阈值（0~31），默认 23。
  int rssiThreshold;

  /// 从整段录音里裁出多少秒来做分析（减少解码量）。
  int clipSeconds;

  /// 合格录音的时长下限/上限（秒）。实测整段是 300 秒，留 ±15 秒容差。
  int recordMinSec;
  int recordMaxSec;

  /// 只接受这么多小时内"开始录制"的录音（按 startTime，不是上传时间）。
  int recentHours;

  /// 找录音 + 分析的循环次数：前一条不合格就换下一条，超过次数判失败。
  int maxAttempts;

  /// 1kHz 指标阈值。
  ///
  /// 指标 = 「1kHz 那根谱线的能量」/「整段总能量」，0~1。
  /// 老化的音源是**1 秒 1kHz + 2 秒静音**（1/3 占空比），理论上限约 0.33~1.0
  /// 取决于统计口径，实测正常设备远高于 0.6；麦克风堵住/增益塌陷/没对着喇叭
  /// 时 1kHz 能量占比会掉到 0.1 以下，中间地带很少，所以 0.6 既能挡住坏机，
  /// 又不会把好机误杀（2026-12-14 由 0.15 提到 0.6）。
  double audioThreshold;

  AgingConfig({
    this.rssiThreshold = 23,
    this.clipSeconds = 20,
    this.recordMinSec = 285,
    this.recordMaxSec = 315,
    this.recentHours = 48,
    this.maxAttempts = 3,
    this.audioThreshold = 0.6,
  });

  Map<String, dynamic> toJson() => {
        'rssiThreshold': rssiThreshold,
        'clipSeconds': clipSeconds,
        'recordMinSec': recordMinSec,
        'recordMaxSec': recordMaxSec,
        'recentHours': recentHours,
        'maxAttempts': maxAttempts,
        'audioThreshold': audioThreshold,
      };

  factory AgingConfig.fromJson(Map<String, dynamic> json) => AgingConfig(
        rssiThreshold: (json['rssiThreshold'] as num?)?.toInt() ?? 23,
        clipSeconds: (json['clipSeconds'] as num?)?.toInt() ?? 20,
        recordMinSec: (json['recordMinSec'] as num?)?.toInt() ?? 285,
        recordMaxSec: (json['recordMaxSec'] as num?)?.toInt() ?? 315,
        recentHours: (json['recentHours'] as num?)?.toInt() ?? 48,
        maxAttempts: (json['maxAttempts'] as num?)?.toInt() ?? 3,
        audioThreshold: (json['audioThreshold'] as num?)?.toDouble() ?? 0.6,
      );
}

/// 发货配置。
class ShipConfig {
  /// 4G 信号阈值（0~31），默认 23。
  int rssiThreshold;

  /// 下发重启后等多少秒再去查录音状态。
  int rebootWaitSeconds;

  /// 查「是否在录音」最多等多少秒（重启后设备要重新联网 + 上报 002 心跳，
  /// 固定 10 秒往往还没心跳，需要边等边查）。
  int recordCheckTimeoutSeconds;

  /// 等「格式化完成」回包的秒数。
  ///
  /// 设备收到 FF55AA0014 后要真正擦一遍再重启，实测约 60 秒才回
  /// FF55AA001401，所以默认 65 秒；现场觉得紧可以往上调。
  int bleTimeoutSeconds;

  /// 扫描蓝牙设备的超时秒数。
  ///
  /// 目标设备按 **SM 码** 找（每台的蓝牙名就是它的 SM 码），
  /// 所以不存在连错隔壁那台的问题。
  int bleScanTimeoutSeconds;

  /// 是否等「格式化完成」回包（FF55AA001401）。
  ///
  /// - `true`（默认）：一直等到回包或超时，等到了才算这台过。
  /// - `false`：发出 FF55AA0014 就断开、直接跑下一台，单台省 60s+，
  ///   20 台批量时差别巨大；代价是这一步只证明「指令已发出」。
  bool bleWaitReply;

  ShipConfig({
    this.rssiThreshold = 23,
    this.rebootWaitSeconds = 10,
    this.recordCheckTimeoutSeconds = 90,
    this.bleTimeoutSeconds = 65,
    this.bleScanTimeoutSeconds = 20,
    this.bleWaitReply = true,
  });

  Map<String, dynamic> toJson() => {
        'rssiThreshold': rssiThreshold,
        'rebootWaitSeconds': rebootWaitSeconds,
        'recordCheckTimeoutSeconds': recordCheckTimeoutSeconds,
        'bleTimeoutSeconds': bleTimeoutSeconds,
        'bleScanTimeoutSeconds': bleScanTimeoutSeconds,
        'bleWaitReply': bleWaitReply,
      };

  factory ShipConfig.fromJson(Map<String, dynamic> json) => ShipConfig(
        rssiThreshold: (json['rssiThreshold'] as num?)?.toInt() ?? 23,
        rebootWaitSeconds: (json['rebootWaitSeconds'] as num?)?.toInt() ?? 10,
        recordCheckTimeoutSeconds:
            (json['recordCheckTimeoutSeconds'] as num?)?.toInt() ?? 90,
        bleTimeoutSeconds:
            (json['bleTimeoutSeconds'] as num?)?.toInt() ?? 65,
        bleScanTimeoutSeconds:
            (json['bleScanTimeoutSeconds'] as num?)?.toInt() ?? 20,
        bleWaitReply: json['bleWaitReply'] as bool? ?? true,
      );
}
