import '../data/api_client.dart';
import '../data/models.dart';
import '../core/logger.dart';

/// 一条标准指令的下发 + 回执结果（老化 / 发货两个流程共用）。
///
/// PCB 测试里有一份同样的私有实现，这里单独抽出来是为了**不动那段已经
/// 跑稳的代码**；新流程复用这一份即可。
class CmdResult {
  final DispatchOutcome outcome;
  final CommandAck? ack;
  final bool rejected;
  final String? error;

  const CmdResult({
    required this.outcome,
    this.ack,
    required this.rejected,
    this.error,
  });

  bool get success => ack?.success == true;
}

/// 下发一条标准指令并等它的终结回执。
///
/// 平台拒收时回执是【立即】写入的（实测 0 秒内），所以拒收分支只等 6 秒，
/// 能马上拿到平台原文原因（例如「设备协议暂不支持该指令」）；
/// 正常分支等 40 秒——设备 ACK 慢的时候实测要 20~25 秒才落库。
Future<CmdResult> sendAndAck({
  required ApiClient api,
  required DeviceInfo device,
  required String sn,
  required String command,
  String params = '',
}) async {
  final baselineId = await api.latestCommandId(sn: sn, visitTenantId: device.tenantId);
  final since = DateTime.now().millisecondsSinceEpoch;
  final outcome = await api.sendStandardCommand(
    deviceId: device.deviceId,
    command: command,
    params: params,
    visitTenantId: device.tenantId,
    sn: sn,
    baselineId: baselineId,
  );
  final rejected = outcome.rejected;
  final ack = await api.waitCommandAck(
    sn: sn,
    sinceMs: since,
    command: command,
    visitTenantId: device.tenantId,
    baselineId: baselineId,
    timeout: rejected ? const Duration(seconds: 6) : const Duration(seconds: 40),
  );
  if (ack?.success == true) {
    return CmdResult(outcome: outcome, ack: ack, rejected: rejected);
  }
  final error = ack?.failReason ??
      outcome.rejectReason ??
      (rejected
          ? '所有平台都拒收了「$command」，指令没能送到设备。\n'
              '设备可能离线，或连的是另一个平台的 MQTT。'
          : '指令已送达平台，但 40 秒内没收到设备回执「$command」。\n'
              '设备最后一次心跳是 ${device.heartbeatAgeMinutes} 分钟前，'
              '多半是掉电/离线或 MQTT 正在重连。');
  AppLogger.instance.error('指令失败：$command | deviceId=${device.deviceId} | $error');
  return CmdResult(outcome: outcome, ack: ack, rejected: rejected, error: error);
}
