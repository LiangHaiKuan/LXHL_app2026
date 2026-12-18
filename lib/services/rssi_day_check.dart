import '../data/api_client.dart';
import '../data/models.dart';

/// 三个测试流程（PCB 测试 / 老化验收 / 发货）共用的「最近一天 4G 历史最高」检查结果。
class RssiDayCheckOutcome {
  const RssiDayCheckOutcome({
    required this.passed,
    required this.detail,
    required this.failReason,
  });

  final bool passed;
  final String detail;
  final String failReason;
}

/// 查询设备最近 [hours] 小时（默认 24 小时）历史 002 心跳的 4G 信号，
/// **只要出现过一次严格大于 [threshold] 的档位就通过**，并立刻停止继续查询。
Future<RssiDayCheckOutcome> checkRssiDayPeak({
  required ApiClient api,
  required String sn,
  required int threshold,
  int hours = 24,
}) async {
  final r = await api.queryRssiDayPeak(
    sn: sn,
    threshold: threshold,
    hours: hours,
  );
  if (r.passed) {
    final hit = r.hitRssi ?? r.maxRssi ?? 0;
    final when = r.hitTimeMs > 0 ? '，时间 ${_fmt(r.hitTimeMs)}' : '';
    return RssiDayCheckOutcome(
      passed: true,
      detail: '最近 ${hours}h 查到信号 $hit/31 > $threshold$when'
          '（第 ${r.pages} 页查到即停止，共查 ${r.validCount} 条 002 心跳）',
      failReason: '',
    );
  }
  if (r.validCount == 0) {
    return RssiDayCheckOutcome(
      passed: false,
      detail: '最近 ${hours}h 没有有效的 002 心跳信号记录',
      failReason: '最近一天无 4G 信号记录',
    );
  }
  return RssiDayCheckOutcome(
    passed: false,
    detail: '最近 ${hours}h 最高信号 ${r.maxRssi ?? '-'}/31 ≤ $threshold'
        '（翻 ${r.pages} 页，共查 ${r.validCount} 条 002 心跳）',
    failReason: '最近一天最高 4G 信号 ${r.maxRssi ?? '-'}/31 ≤ $threshold',
  );
}

String _fmt(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}
