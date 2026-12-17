/// 【接口层 · 第 2 层】平台 JSON 字段名与语义取值。
///
/// 平台改字段名（比如把 `4g_rssi` 改成 `rssi`、`deviceVer` 改成 `fwVer`）、
/// 改数值语义（比如 `recordStatus` 从 1=录音中 改成 true/false）时，
/// **只改这个文件**。
///
/// 全工程的业务代码只认这里的常量，不再出现裸字符串 `'4g_rssi'`。
/// 目录约定见 `lib/api/README.md`。
library;

/// 平台响应报文里的字段名。
///
/// 分三组：外层信封 / 业务行 / 报文内嵌字段。
class PlatformField {
  // ---- 外层信封（yudao 统一返回体）----
  static const code = 'code';
  static const msg = 'msg';
  static const data = 'data';
  static const list = 'list';
  static const total = 'total';

  // ---- 通用行字段 ----
  static const id = 'id';
  static const sn = 'sn';
  static const createTime = 'createTime';
  static const tenantId = 'tenantId';

  // ---- 设备 / 心跳行 ----
  static const deviceId = 'deviceId';
  static const deviceNo = 'deviceNo';
  static const rawPayload = 'rawPayload';
  static const onlineStatus = 'onlineStatus';
  static const lastHeartbeatTime = 'lastHeartbeatTime';
  static const lastStatusJson = 'lastStatusJson';
  static const firmwareVersion = 'firmwareVersion';
  static const batteryPercent = 'batteryPercent';
  static const chargeStatus = 'chargeStatus';

  // ---- 心跳 rawPayload / 台账 lastStatusJson 里的字段 ----
  /// 心跳类型：`001` 精简、`002` 全量（含 4G/固件/录音状态）。
  static const dataType = 'dataType';

  /// 4G 信号档位 0~31（越大越好，**不是 dBm，没有负号**）。
  static const rssi = '4g_rssi';
  static const imei = '4g_imei';
  static const iccid = '4g_iccid';
  static const modemVersion = '4g_version';

  /// 固件版本。
  static const firmware = 'deviceVer';
  static const remainPower = 'remainPower';

  /// 录音状态，语义见 [RecordStatus]。
  static const recordStatus = 'recordStatus';

  /// 录音模式：`0=REC_OFFLINE`（开机不录）、`1=REC_ONLINE`（开机自动录）。
  static const recordMode = 'recordMode';

  // ---- 录音行 ----
  static const fileName = 'fileName';
  static const sampleRate = 'sampleRate';
  static const durationSec = 'durationSec';
  static const durationMs = 'durationMs';

  /// 实际开始/结束录制的时间（毫秒）。判断"这两天录的"必须用 startTime，
  /// 不能用 [createTime]/[uploadTime]（存在几个月前录制、今天才补传的记录）。
  static const startTime = 'startTime';
  static const endTime = 'endTime';
  static const uploadTime = 'uploadTime';

  // ---- 指令回执行 ----
  static const command = 'command';
  static const status = 'status';
  static const failReason = 'failReason';

  // ---- 登录 ----
  static const accessToken = 'accessToken';
  static const expiresTime = 'expiresTime';
  static const username = 'username';
  static const password = 'password';

  // ---- 下发 ----
  static const deviceIds = 'deviceIds';
  static const params = 'params';
  static const success = 'success';
  static const failed = 'failed';
  static const topic = 'topic';
  static const payload = 'payload';
  static const paras = 'paras';
}

/// `onlineStatus` 的取值语义。
///
/// 注意它**不能**当实时在线判据：实测有 67 分钟前的心跳仍然是 [online]。
/// 真正的在线判定要用"心跳新鲜度"（见 `DeviceInfo.heartbeatAgeMinutes`）。
class OnlineStatus {
  static const offline = 0;
  static const online = 1;

  /// 从未上线（新机/未激活）。
  static const never = 2;
}

/// `recordStatus` 的取值语义。
class RecordStatus {
  static const stopped = 0;
  static const recording = 1;

  /// 报文里没有这个字段。
  static const unknown = -1;
}

/// 指令回执 `status` 的取值语义。
class AckStatus {
  /// 已下发，设备还没应答（中间态，不能当结论）。
  static const pending = 0;

  /// 已下发。
  static const sent = 1;

  /// 失败。
  static const failed = 2;

  /// 成功。
  static const success = 3;

  /// 超时/其它终结态。
  static const timeout = 4;
}

/// 心跳 `dataType` 取值。
class HeartbeatType {
  static const brief = '001';
  static const full = '002';
}

/// 平台返回值的容错读取：类型不对、字段缺失都返回兜底值，不抛异常。
///
/// 平台升级经常顺手改类型（`"1"` ↔ `1`、`null` ↔ 缺字段），
/// 业务代码不该为此到处写 `as num?`。
class PlatformReader {
  const PlatformReader._();

  static Map<String, dynamic> asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return const {};
  }

  static List<Map<String, dynamic>> asRows(Object? value) {
    if (value is! List) return const [];
    return value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static int? asInt(Object? value) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    if (value is bool) return value ? 1 : 0;
    return null;
  }

  static int asIntOr(Object? value, int fallback) => asInt(value) ?? fallback;

  static double? asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  static String asString(Object? value, [String fallback = '']) {
    if (value == null) return fallback;
    final text = value.toString();
    return text.isEmpty ? fallback : text;
  }
}
