/// 【接口层】唯一对外入口。
///
/// 业务代码（pages / services / main）**只 import 这一个文件**：
///
/// ```dart
/// import '../api/api.dart';
/// ```
///
/// 平台换接口时，不要来这里改逻辑，按下面这张表去改对应文件：
///
/// | 平台改了什么 | 改哪个文件 |
/// |---|---|
/// | 域名 / 路径 / 分页参数名 / MQTT topic | `endpoints.dart` |
/// | JSON 字段名 / 数值语义（0=离线 等） | `fields.dart` |
/// | 报文结构 / 嵌套层数 / rawPayload 形态 | `parsing.dart` |
/// | 登录方式 / token / 错误码约定 / 重试 | `transport.dart` |
/// | 新增或删除一个业务接口 | `gateway.dart` |
///
/// 详细步骤见 `lib/api/README.md`。
library;

export 'endpoints.dart';
export 'fields.dart';
export 'gateway.dart' show ApiClient, DispatchOutcome, CommandBatchOutcome;
export 'parsing.dart' show HeartbeatSnapshot;
export 'transport.dart' show ApiException;
