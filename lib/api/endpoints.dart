/// 【接口层 · 第 1 层】平台地址与协议常量。
///
/// 平台换域名、换路径前缀、换分页参数名、换 MQTT topic 模板时，
/// **只改这个文件**，其它任何地方都不用动。
///
/// 目录约定见 `lib/api/README.md`。
library;

/// 后端 HTTP 路径（相对 `baseUrl`，例如
/// `http://39.108.176.89/iot/admin-api`）。
///
/// yudao / ruoyi 系 IoT 模块的默认路径；换平台时优先核对这里。
class ApiPath {
  /// 登录，拿 accessToken。
  static const login = '/system/auth/login';

  /// 心跳日志分页（`dataType=001` 精简 / `002` 全量）。
  static const heartbeatPage = '/iot/heartbeat-log/page';

  /// 设备台账分页。注意**只支持 deviceNo 过滤，不支持 sn**。
  static const deviceLedgerPage = '/iot/my-device/page';

  /// 录音切片分页。
  static const recordingPage = '/iot/recording/slice-page';

  /// 下发标准指令（走平台指令白名单）。
  static const sendCommand = '/iot/my-device/send-command';

  /// 下发自定义 MQTT 报文（自定义 topic + payload）。
  static const sendCustomCommand = '/iot/my-device/send-custom-command';

  /// 指令回执分页。
  static const commandPage = '/iot/command/page';

  /// 录音文件下载（返回二进制流）。
  static const audioDownload = '/iot/audio/download';

  /// 租户简表（批量读设备台账时按租户分页）。
  static const tenantSimpleList = '/system/tenant/simple-list';
}

/// HTTP 头名。
///
/// 语义差异是**最容易踩坑**的地方，改平台时务必对着接口文档确认：
///  - [tenantId]       = 登录账号自己的租户（当前默认账号 lianghaikuan 属于 1）
///  - [visitTenantId]  = 要访问的数据所属租户（切数据域）
///
/// 音频下载等"借数据"接口两者必须分开填，填反了会被判越权。
class ApiHeaders {
  static const tenantId = 'tenant-id';
  static const visitTenantId = 'visit-tenant-id';
  static const authorization = 'Authorization';
  static const contentType = 'Content-Type';
}

/// 通用参数名 / 固定值。
class ApiParam {
  static const pageNo = 'pageNo';
  static const pageSize = 'pageSize';

  /// 心跳日志时间过滤（`yyyy-MM-dd HH:mm:ss`，服务端按时区解析）。
  static const beginTime = 'beginTime';
  static const endTime = 'endTime';

  /// 音频下载的资源类型（录音切片）。
  static const refType = 'refType';
  static const refTypeSlice = 'SLICE';

  static const jsonContentType = 'application/json';
  static const bearerPrefix = 'Bearer ';
}

/// MQTT 报文协议：topic 模板 + payload 结构。
///
/// 这是**跟设备固件约定**的东西，不是平台接口，但和平台接口一起放在
/// 接口层里，方便换固件协议时一次性改完。
class MqttProtocol {
  /// 新版自研 4G 协议（C3 量产批次在用）。
  static const self4g = 'self4g';

  /// 老协议（小刘 4G），仅保留兼容。
  static const legacy = 'xiaoliu';

  /// 自研 4G 协议的下发 topic。
  static String topicSelf4g(String deviceNoOrSn, String messageId) =>
      '\$sys/devices/10001/$deviceNoOrSn/commands/request_id=$messageId';

  /// 老协议的下发 topic。
  static String topicLegacy(String deviceNo) =>
      'devices/XiaoLiu/4g/$deviceNo/topic/cmd';
}
