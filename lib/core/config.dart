class AppConfig {
  static const defaultBaseUrl = 'http://39.108.176.89/iot/admin-api';

  /// 平台登录账号（2026-12-28 起：旧 admin / LXHL@20260901 通道已关闭，改用新账号）。
  static const defaultUsername = 'lianghaikuan';
  static const defaultPassword = 'Liang@2026';

  /// 旧默认账号密码，仅用于把老安装本地持久化的旧凭据自动迁移成新账号。
  static const legacyUsername = 'admin';
  static const legacyPassword = 'LXHL@20260901';

  static const defaultTenantId = '1';

  // C3 量产批次默认协议。若后续出现其它协议，可在这里扩展。
  static const defaultProtocol = 'self4g';
}

/// 底噪检测参数。
///
/// 现场反馈：有的机器麦克风能录到声、1kHz 指标也够，但**安静时有明显底噪**
/// （样品 `ZEEKR20260101800895…end.ogg` 实测静音段 RMS ≈ −35.6 dBFS）。
/// 这种机器不是"哑"，是"脏"，原来只看 1kHz 能量占比会放过去，所以加这一层。
///
/// 单位统一 dBFS（16bit 满量程 = 0 dBFS，负得越多越安静）。
/// 任何一个门限填 **0** 即表示「不判这一项」。
class NoiseCheckConfig {
  const NoiseCheckConfig({
    this.enabled = true,
    this.floorDbfs = -48,
    this.minSnrDb = 20,
    this.peakMarginDb = 12,
    this.skipMs = 1000,
  });

  /// 总开关，默认 **开**（配置页可关）。
  final bool enabled;

  /// 静音段底噪电平门限：实测 ≥ 这个值判「底噪过大」。
  ///
  /// 参考样本（安静房间里这台机器）：−35.6 dBFS，非常明显。
  /// 默认 −48，留了 12 dB 余量，好机（一般 ≤ −55）不会被误杀。
  final double floorDbfs;

  /// 底噪相对测试音的**最低信噪比**（dB）。
  ///
  /// 电平门限会受麦克风增益影响（增益高，底噪和测试音一起变大）。
  /// 信噪比只跟「设备自己有多吵」有关，两种门限互相补位。
  final double minSnrDb;

  /// 静音段里最强窄带分量比底噪高多少 dB 就判「有频率点/窄带干扰」。
  ///
  /// 参考样本没有单一频点（最强 4.4 kHz 也只有 −51.5 dBFS，低于底噪），
  /// 所以它是靠电平抓出来的；这一项专门兜「啸叫/自激/工频」这类单频问题。
  final double peakMarginDb;

  /// 开头忽略多少毫秒：刚开录常有碰触/AGC 建立的低频「咚」一声，
  /// 不排除会把底噪算高。
  final int skipMs;
}

class TestConfig {
  /// 4G 信号强度阈值，单位是设备自己上报的档位（0~31，31 最强）。
  ///
  /// 4g_rssi 是模组已经换算好的等级值，不是 dBm，没有正负号：
  /// 23 就是 23，越大越好。判定规则：rssi >= 阈值 即为信号合格。
  /// 默认 23（2026-12-14 起，原 20）：现场要求"信号偏弱的机器不能放行"。
  int rssiThreshold;

  /// 最近一天历史 4G 信号最高阈值（0~31），默认 29。
  ///
  /// 查最近 24 小时 002 心跳历史，只要出现过严格大于该值的档位就通过，
  /// 查到即停止继续查询。
  int rssiDayThreshold;
  int playDurationMs;
  int waitSeconds;
  double audioThreshold;

  /// 「下发开始录音」之前的静置延时（秒）。
  ///
  /// 刚下发完「结束录音」/刚刷过心跳时立刻开始录音，设备可能还没收尾完，
  /// 留一点余量更稳。具体多少最合适还没定论，先给 1 秒，现场可调。
  int preRecordDelaySeconds;

  /// 底噪检测开关，默认 **开**。
  ///
  /// 关掉就退回老逻辑：只看 1kHz 能量占比，不管静音段有多吵。
  bool noiseCheck;

  /// 静音段底噪门限（dBFS）。实测 ≥ 这个值判「底噪过大」。
  /// 参考坏样本约 −35.6 dBFS，好机一般 ≤ −55；默认 −48。
  double noiseFloorDbfs;

  /// 底噪相对 1kHz 测试音的最低信噪比（dB）。默认 30。
  double noiseMinSnrDb;

  TestConfig({
    this.rssiThreshold = 23,
    this.rssiDayThreshold = 29,
    this.playDurationMs = 2000,
    this.waitSeconds = 10,
    this.audioThreshold = 0.15,
    this.preRecordDelaySeconds = 1,
    this.noiseCheck = true,
    this.noiseFloorDbfs = -48,
    this.noiseMinSnrDb = 20,
  });

  /// 交给 `AudioService.analyzeFile(noise: ...)` 的参数。
  NoiseCheckConfig get noise => NoiseCheckConfig(
        enabled: noiseCheck,
        floorDbfs: noiseFloorDbfs,
        minSnrDb: noiseMinSnrDb,
      );

  Map<String, dynamic> toJson() => {
        'rssiThreshold': rssiThreshold,
        'rssiDayThreshold': rssiDayThreshold,
        'playDurationMs': playDurationMs,
        'waitSeconds': waitSeconds,
        'audioThreshold': audioThreshold,
        'preRecordDelaySeconds': preRecordDelaySeconds,
        'noiseCheck': noiseCheck,
        'noiseFloorDbfs': noiseFloorDbfs,
        'noiseMinSnrDb': noiseMinSnrDb,
      };

  factory TestConfig.fromJson(Map<String, dynamic> json) => TestConfig(
        rssiThreshold: (json['rssiThreshold'] as num?)?.toInt() ?? 23,
        rssiDayThreshold: (json['rssiDayThreshold'] as num?)?.toInt() ?? 29,
        playDurationMs: (json['playDurationMs'] as num?)?.toInt() ?? 2000,
        waitSeconds: (json['waitSeconds'] as num?)?.toInt() ?? 10,
        audioThreshold: (json['audioThreshold'] as num?)?.toDouble() ?? 0.15,
        preRecordDelaySeconds: (json['preRecordDelaySeconds'] as num?)?.toInt() ?? 1,
        noiseCheck: json['noiseCheck'] as bool? ?? true,
        noiseFloorDbfs: (json['noiseFloorDbfs'] as num?)?.toDouble() ?? -48,
        noiseMinSnrDb: (json['noiseMinSnrDb'] as num?)?.toDouble() ?? 20,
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

  /// 最近一天历史 4G 信号最高阈值（0~31），默认 29。
  /// 最近 24h 出现过严格大于该值的信号即通过，查到即停止查询。
  int rssiDayThreshold;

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

  /// 底噪检测开关，默认 **开**。
  bool noiseCheck;

  /// 静音段底噪门限（dBFS），默认 −48。
  double noiseFloorDbfs;

  /// 底噪相对 1kHz 的信噪比门限（dB），默认 30。
  double noiseMinSnrDb;

  AgingConfig({
    this.rssiThreshold = 23,
    this.rssiDayThreshold = 29,
    this.clipSeconds = 20,
    this.recordMinSec = 285,
    this.recordMaxSec = 315,
    this.recentHours = 48,
    this.maxAttempts = 3,
    this.audioThreshold = 0.6,
    this.noiseCheck = true,
    this.noiseFloorDbfs = -48,
    this.noiseMinSnrDb = 20,
  });

  /// 交给 `AudioService.analyzeFile(noise: ...)` 的参数。
  NoiseCheckConfig get noise => NoiseCheckConfig(
        enabled: noiseCheck,
        floorDbfs: noiseFloorDbfs,
        minSnrDb: noiseMinSnrDb,
      );

  Map<String, dynamic> toJson() => {
        'rssiThreshold': rssiThreshold,
        'rssiDayThreshold': rssiDayThreshold,
        'clipSeconds': clipSeconds,
        'recordMinSec': recordMinSec,
        'recordMaxSec': recordMaxSec,
        'recentHours': recentHours,
        'maxAttempts': maxAttempts,
        'audioThreshold': audioThreshold,
        'noiseCheck': noiseCheck,
        'noiseFloorDbfs': noiseFloorDbfs,
        'noiseMinSnrDb': noiseMinSnrDb,
      };

  factory AgingConfig.fromJson(Map<String, dynamic> json) => AgingConfig(
        rssiThreshold: (json['rssiThreshold'] as num?)?.toInt() ?? 23,
        rssiDayThreshold: (json['rssiDayThreshold'] as num?)?.toInt() ?? 29,
        clipSeconds: (json['clipSeconds'] as num?)?.toInt() ?? 20,
        recordMinSec: (json['recordMinSec'] as num?)?.toInt() ?? 285,
        recordMaxSec: (json['recordMaxSec'] as num?)?.toInt() ?? 315,
        recentHours: (json['recentHours'] as num?)?.toInt() ?? 48,
        maxAttempts: (json['maxAttempts'] as num?)?.toInt() ?? 3,
        audioThreshold: (json['audioThreshold'] as num?)?.toDouble() ?? 0.6,
        noiseCheck: json['noiseCheck'] as bool? ?? true,
        noiseFloorDbfs: (json['noiseFloorDbfs'] as num?)?.toDouble() ?? -48,
        noiseMinSnrDb: (json['noiseMinSnrDb'] as num?)?.toDouble() ?? 20,
      );
}

/// 发货配置。
class ShipConfig {
  /// 4G 信号阈值（0~31），默认 23。
  int rssiThreshold;

  /// 最近一天历史 4G 信号最高阈值（0~31），默认 29。
  /// 最近 24h 出现过严格大于该值的信号即通过，查到即停止查询。
  int rssiDayThreshold;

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
    this.rssiDayThreshold = 29,
    this.rebootWaitSeconds = 10,
    this.recordCheckTimeoutSeconds = 90,
    this.bleTimeoutSeconds = 65,
    this.bleScanTimeoutSeconds = 20,
    this.bleWaitReply = true,
  });

  Map<String, dynamic> toJson() => {
        'rssiThreshold': rssiThreshold,
        'rssiDayThreshold': rssiDayThreshold,
        'rebootWaitSeconds': rebootWaitSeconds,
        'recordCheckTimeoutSeconds': recordCheckTimeoutSeconds,
        'bleTimeoutSeconds': bleTimeoutSeconds,
        'bleScanTimeoutSeconds': bleScanTimeoutSeconds,
        'bleWaitReply': bleWaitReply,
      };

  factory ShipConfig.fromJson(Map<String, dynamic> json) => ShipConfig(
        rssiThreshold: (json['rssiThreshold'] as num?)?.toInt() ?? 23,
        rssiDayThreshold: (json['rssiDayThreshold'] as num?)?.toInt() ?? 29,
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
