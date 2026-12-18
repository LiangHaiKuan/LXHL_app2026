import 'dart:convert';

import '../api/fields.dart';

class DeviceInfo {
  final String sn;
  final int deviceId;
  final String deviceNo;
  final int tenantId;
  final Map<String, dynamic> heartbeat;
  final Map<String, dynamic> rawPayload;

  /// 完整心跳报文（dataType=002）的服务器时间，0 表示最近一段心跳里没有 002。
  ///
  /// 设备有两种心跳：`dataType=001` 只有 SN/电量/存储等 7 个字段；
  /// `dataType=002` 才是全量报文（4g_rssi、IMEI、ICCID、固件、录音状态…）。
  /// 002 的间隔实测 39~211 秒，所以"最近 20 条心跳"里几乎必然包含几条。
  final int fullHeartbeatAtMs;

  /// 设备台账（`/iot/my-device/page`）里的一条记录。
  ///
  /// 2026-12 平台升级后新增的接口，比心跳表更完整也更稳定：
  /// 固件版本、电量、充电状态、存储、`lastStatusJson`（含 4g_rssi/recordStatus）
  /// 都在这里，不用再翻心跳 rawPayload 找 dataType=002 那一行。
  final Map<String, dynamic> ledger;

  const DeviceInfo({
    required this.sn,
    required this.deviceId,
    required this.deviceNo,
    required this.tenantId,
    required this.heartbeat,
    required this.rawPayload,
    this.fullHeartbeatAtMs = 0,
    this.ledger = const {},
  });

  /// 是否拿到了完整报文（含 4G 信号）。
  bool get hasFullHeartbeat => fullHeartbeatAtMs > 0;

  /// 完整报文距今多少分钟，-1 表示没有拿到完整报文。
  int get fullHeartbeatAgeMinutes {
    final ts = fullHeartbeatAtMs;
    if (ts <= 0) return -1;
    final diff = DateTime.now().millisecondsSinceEpoch - ts;
    return diff <= 0 ? 0 : (diff ~/ 60000);
  }

  /// 完整报文距今多少秒，判断 5 分钟线更精确。
  int get fullHeartbeatAgeSeconds {
    final ts = fullHeartbeatAtMs;
    if (ts <= 0) return -1;
    final diff = DateTime.now().millisecondsSinceEpoch - ts;
    return diff <= 0 ? 0 : diff ~/ 1000;
  }

  /// 4G 信号档位（0~31，31 最强）。4g_rssi 已是模组换算好的等级值，
  /// 没有正负号，直接用，不要再取负。
  String get signalLabel => hasSignal ? '$rssi/31' : '无';

  String get imei => rawPayload[PlatformField.imei]?.toString() ?? '';
  String get iccid => rawPayload[PlatformField.iccid]?.toString() ?? '';
  String get modemVersion => rawPayload[PlatformField.modemVersion]?.toString() ?? '';

  /// 心跳类型（`001` 精简 / `002` 全量）。
  String get dataType => rawPayload[PlatformField.dataType]?.toString() ?? '';

  int get remainPower =>
      PlatformReader.asIntOr(rawPayload[PlatformField.remainPower], -1);
  int get recordStatus =>
      PlatformReader.asIntOr(rawPayload[PlatformField.recordStatus], RecordStatus.unknown);

  bool get online {
    final fromHeartbeat = heartbeat[PlatformField.onlineStatus];
    if (fromHeartbeat != null) return fromHeartbeat == OnlineStatus.online;
    // 心跳表还没记录（新机刚注册）时退回台账；台账的 onlineStatus 会滞后，
    // 真正的在线判定靠下面的心跳新鲜度。
    return ledger[PlatformField.onlineStatus] == OnlineStatus.online;
  }

  /// 最新一条心跳的毫秒时间戳（服务器时间）。心跳表为空时退回台账的 lastHeartbeatTime。
  int get heartbeatAtMs {
    final ts = PlatformReader.asInt(heartbeat[PlatformField.createTime]) ?? 0;
    if (ts > 0) return ts;
    final text = ledger[PlatformField.lastHeartbeatTime]?.toString() ?? '';
    final parsed = DateTime.tryParse(text);
    return parsed?.millisecondsSinceEpoch ?? 0;
  }

  /// 心跳距今多少分钟。设备每隔一段时间上报一次，
  /// 超时未上报说明设备已经掉线（比 onlineStatus 字段可靠得多——
  /// 实测过 67 分钟前的心跳 onlineStatus 依然是 1，台账里的 onlineStatus
  /// 同一台机器一天前的心跳也还是 1）。
  int get heartbeatAgeMinutes {
    final ts = heartbeatAtMs;
    if (ts <= 0) return -1;
    final diff = DateTime.now().millisecondsSinceEpoch - ts;
    // 服务器与手机可能有秒级偏差，这里容忍负数。
    return diff <= 0 ? 0 : (diff ~/ 60000);
  }

  /// 4G 信号档位（0~31，31 最强）。
  ///
  /// `4g_rssi` 是模组已经换算好的等级值，**不是 dBm、没有正负号**，
  /// 20 就是 20，越大越好。优先取心跳 rawPayload，取不到用台账
  /// lastStatusJson 兜底；两处都没有返回 null（区别于真实的 0 档）。
  int? get rssiValue {
    final fromHeartbeat = PlatformReader.asInt(rawPayload[PlatformField.rssi]);
    if (fromHeartbeat != null) return fromHeartbeat;
    final status = ledger[PlatformField.lastStatusJson]?.toString() ?? '';
    if (status.isNotEmpty) {
      try {
        final json = jsonDecode(status);
        if (json is Map) {
          final v = PlatformReader.asInt(json[PlatformField.rssi]);
          if (v != null) return v;
        }
      } catch (_) {}
    }
    return null;
  }

  bool get hasSignal => rssiValue != null;

  /// 取不到时为 0，调用方先用 [hasSignal] 判断，别拿 0 当合格。
  int get rssi => rssiValue ?? 0;

  String get firmware {
    final fromHeartbeat = rawPayload[PlatformField.firmware]?.toString() ?? '';
    if (fromHeartbeat.isNotEmpty) return fromHeartbeat;
    return ledger[PlatformField.firmwareVersion]?.toString() ?? '';
  }

  /// 电量百分比，未知返回 -1。
  int get batteryPercent =>
      PlatformReader.asIntOr(ledger[PlatformField.batteryPercent], -1);

  String get chargeStatus =>
      ledger[PlatformField.chargeStatus]?.toString() ?? '';
}

class RecordingInfo {
  final int id;
  final String sn;
  final String fileName;
  final int sampleRate;
  final int createTime;
  final int uploadTime;

  /// 音频时长（秒）。平台直接给 `durationSec`，老记录没有就从 `durationMs` 折。
  final int durationSec;

  /// **实际开始录制**的服务器时间（毫秒）。
  ///
  /// 注意不能拿 createTime/uploadTime 判断"这两天录的"：实测 00895 存在
  /// 4 月录制、12 月才补传的记录，入库时间很新但内容是旧的。
  final int startTime;
  final int endTime;

  const RecordingInfo({
    required this.id,
    required this.sn,
    required this.fileName,
    required this.sampleRate,
    required this.createTime,
    required this.uploadTime,
    this.durationSec = 0,
    this.startTime = 0,
    this.endTime = 0,
  });

  /// 录制开始距今多少小时（-1 表示没有 startTime）。
  double get ageHours {
    if (startTime <= 0) return -1;
    final diff = DateTime.now().millisecondsSinceEpoch - startTime;
    return diff <= 0 ? 0 : diff / 3600000.0;
  }

  factory RecordingInfo.fromJson(Map<String, dynamic> json) {
    final sec = PlatformReader.asInt(json[PlatformField.durationSec]) ??
        ((PlatformReader.asInt(json[PlatformField.durationMs]) ?? 0) ~/ 1000);
    return RecordingInfo(
      id: PlatformReader.asIntOr(json[PlatformField.id], 0),
      sn: json[PlatformField.sn]?.toString() ?? '',
      fileName: json[PlatformField.fileName]?.toString() ?? '',
      sampleRate: PlatformReader.asIntOr(json[PlatformField.sampleRate], 0),
      createTime: PlatformReader.asIntOr(json[PlatformField.createTime], 0),
      uploadTime: PlatformReader.asIntOr(json[PlatformField.uploadTime], 0),
      durationSec: sec,
      startTime: PlatformReader.asIntOr(json[PlatformField.startTime], 0),
      endTime: PlatformReader.asIntOr(json[PlatformField.endTime], 0),
    );
  }
}

/// 多设备串行队列里，单台设备的一次执行结果。
class BatchItemResult {
  final String sn;
  final bool passed;

  /// 一行摘要（PASS/FAIL + 关键指标），进汇总表和 CSV。
  final String summary;

  /// 失败原因 / 关键细节（多行）。
  final String detail;

  /// 音频指标（没有音频环节时为 0）。
  final double audioMetric;
  final double peakFrequency;
  final DateTime finishedAt;

  /// 判定用的那段录音在本机的临时文件路径。
  ///
  /// 老化验收会下载整段录音裁 20 秒分析；**通过、失败都保留这一条**，
  /// 现场可以点「试听」直接听，判断是麦克风没声、还是音源没放/没对准。
  final String? audioPath;

  /// 这条音频的说明，例如 `录音 #57607 指标 0.812`，用于试听弹窗标题。
  final String? audioCaption;

  const BatchItemResult({
    required this.sn,
    required this.passed,
    required this.summary,
    this.detail = '',
    this.audioMetric = 0,
    this.peakFrequency = 0,
    required this.finishedAt,
    this.audioPath,
    this.audioCaption,
  });

  Map<String, dynamic> toJson() => {
        'sn': sn,
        'passed': passed,
        'summary': summary,
        'detail': detail,
        'audioMetric': audioMetric,
        'peakFrequency': peakFrequency,
        'finishedAt': finishedAt.toIso8601String(),
        'audioPath': audioPath,
        'audioCaption': audioCaption,
      };
}

class CommandAck {
  final int id;
  final String command;
  final int status;
  final String? failReason;
  final int createTime;

  const CommandAck({
    required this.id,
    required this.command,
    required this.status,
    required this.failReason,
    required this.createTime,
  });

  // 平台存在 status=3 但 failReason 是失败文案（如"15s 未收到 ACK"）的假成功记录，
  // 必须把这类排除掉，否则会把失败误判为通过。
  bool get _hasFailText {
    final r = failReason?.trim() ?? '';
    return r.isNotEmpty && !r.contains('成功');
  }

  bool get success => status == AckStatus.success && !_hasFailText;
  bool get failed =>
      (status == AckStatus.failed ||
          status == AckStatus.timeout ||
          _hasFailText) &&
      !success;
  bool get settled => success || failed;

  factory CommandAck.fromJson(Map<String, dynamic> json) => CommandAck(
        id: PlatformReader.asIntOr(json[PlatformField.id], 0),
        command: json[PlatformField.command]?.toString() ?? '',
        status: PlatformReader.asIntOr(json[PlatformField.status], 0),
        failReason: json[PlatformField.failReason]?.toString(),
        createTime: PlatformReader.asIntOr(json[PlatformField.createTime], 0),
      );
}

class TestRecord {
  final String sn;
  final String result;
  final String audioResult;
  final double audioMetric;
  final double peakFrequency;
  final DateTime createdAt;
  final Map<String, dynamic> heartbeat;

  const TestRecord({
    required this.sn,
    required this.result,
    required this.audioResult,
    required this.audioMetric,
    required this.peakFrequency,
    required this.createdAt,
    required this.heartbeat,
  });

  Map<String, dynamic> toJson() => {
        'sn': sn,
        'result': result,
        'audioResult': audioResult,
        'audioMetric': audioMetric,
        'peakFrequency': peakFrequency,
        'createdAt': createdAt.toIso8601String(),
        'heartbeat': heartbeat,
      };

  factory TestRecord.fromJson(Map<String, dynamic> json) => TestRecord(
        sn: json['sn']?.toString() ?? '',
        result: json['result']?.toString() ?? '',
        audioResult: json['audioResult']?.toString() ?? '',
        audioMetric: (json['audioMetric'] as num?)?.toDouble() ?? 0,
        peakFrequency: (json['peakFrequency'] as num?)?.toDouble() ?? 0,
        createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
            DateTime.now(),
        heartbeat: Map<String, dynamic>.from(json['heartbeat'] ?? {}),
      );
}

class CommandBatchRecord {
  final String id;
  final String command;
  final DateTime createdAt;
  final List<Map<String, dynamic>> rows;

  const CommandBatchRecord({
    required this.id,
    required this.command,
    required this.createdAt,
    required this.rows,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'command': command,
        'createdAt': createdAt.toIso8601String(),
        'rows': rows,
      };

  factory CommandBatchRecord.fromJson(Map<String, dynamic> json) =>
      CommandBatchRecord(
        id: json['id']?.toString() ?? '',
        command: json['command']?.toString() ?? '',
        createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
            DateTime.now(),
        rows: List<Map<String, dynamic>>.from(json['rows'] ?? const []),
      );
}

/// 一条完整心跳（dataType=002）里的 4G 信号记录。
///
/// 心跳日志 `/iot/heartbeat-log/page` 的关键字段：
/// - `timeMs`：服务端记录的 createTime（毫秒，字符串/数字兼容）
/// - `rssi`：rawPayload 里的 `4g_rssi`，0~31 档位，越大越好
class RssiPoint {
  const RssiPoint({
    required this.timeMs,
    required this.rssi,
    this.heartbeatId = 0,
  });

  final int timeMs;
  final int rssi;
  final int heartbeatId;
}

/// 单台设备「最近一天 4G 历史最高信号」检查结果。
///
/// 扫描近 24 小时 `dataType=002` 心跳，按时间从新到旧查；
/// 一旦遇到 `rssi > 阈值` 立即停止翻页并返回 [passed] = true。
class RssiDayPeakResult {
  const RssiDayPeakResult({
    required this.passed,
    required this.maxRssi,
    required this.hitRssi,
    required this.hitTimeMs,
    required this.validCount,
    required this.pages,
    required this.stoppedEarly,
  });

  /// 是否在最近一天内查到严格大于阈值的信号。
  final bool passed;

  /// 实际扫描到的有效 002 样本里的最高档位；无样本为 null。
  final int? maxRssi;

  /// 命中阈值的那条信号档位；未通过为 null。
  final int? hitRssi;

  /// 命中阈值的那条心跳时间（毫秒）；未通过为 0。
  final int hitTimeMs;

  /// 本次实际检查的有效 002 心跳条数。
  final int validCount;

  /// 翻了多少页心跳日志。
  final int pages;

  /// 是否因为查到大于阈值的信号而提前结束查询。
  final bool stoppedEarly;
}

/// 设备台账（`/iot/my-device/page`）里一台设备的批量操作状态。
///
/// 台账一行就是一台设备的最新快照，批量读（200 条/页）比逐台查心跳快两个量级。
/// - `lastHeartbeatTime`：最新心跳的服务器时间（`yyyy-MM-dd HH:mm:ss`）
/// - `lastStatusJson.recordStatus`：最新 002 心跳里的录音状态（1=录音中，0=未录音）
class LedgerDeviceStatus {
  const LedgerDeviceStatus({
    required this.sn,
    required this.deviceId,
    required this.tenantId,
    required this.deviceNo,
    required this.lastHeartbeatTime,
    required this.lastHeartbeatMs,
    required this.onlineStatus,
    required this.recordStatus,
    required this.recordMode,
    this.rssi,
  });

  final String sn;
  final int deviceId;
  final int tenantId;
  final String deviceNo;
  final String lastHeartbeatTime;

  /// `lastHeartbeatTime` 解析后的本机毫秒时间戳；0 表示缺失或解析失败。
  final int lastHeartbeatMs;
  final int onlineStatus;

  /// 1=录音中，0=未录音，-1=台账没有 status（未知）。
  final int recordStatus;
  final int recordMode;
  final int? rssi;
}

/// 设备台账的一页结果。
class LedgerDeviceStatusPage {
  const LedgerDeviceStatusPage({required this.rows, required this.total});

  final List<LedgerDeviceStatus> rows;
  final int total;
}

/// 一条 `dataType=002` 心跳里取出的 4G 信号样本（批量信号分析用）。
///
/// `4g_rssi` 是模组信号档位 0~31（越大越好）；部分模组在无信号/未入网时
/// 会上报 `99` 等哨兵值，所以这里只保留 0~31 的有效值。
class HeartbeatSignalSample {
  const HeartbeatSignalSample({
    required this.sn,
    required this.timeMs,
    required this.rssi,
  });

  final String sn;
  final int timeMs;
  final int rssi;
}

/// 心跳日志一页的批量读取结果。
class HeartbeatLogPage {
  const HeartbeatLogPage({required this.samples, required this.total});

  /// 本页里筛出来的有效 `dataType=002` 信号样本（已过滤非 002 / 无 rssi / 哨兵值）。
  final List<HeartbeatSignalSample> samples;

  /// 服务端按时间条件返回的总条数（含 001 / 无信号样本）。
  final int total;
}
