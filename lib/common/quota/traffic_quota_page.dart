import 'package:flutter/material.dart';

import '../../widgets/section_card.dart';
import '../common_services.dart';
import 'local_traffic_quota.dart';

/// 「本机流量」页面（入口：更多 → 本机流量）。
///
/// 只统计**本机本 App** 通过坚果云 WebDAV 实际收发的字节（坚果云没有可用的
/// 真实剩余流量接口）：
/// - 每个 30 天周期：上传上限 100 MB、下载上限 300 MB，到期自动重置；
/// - 任一方向超限后，所有云盘请求被拦截，需在此输入密码解锁，
///   输入一次密码后放行 24 小时（24 小时内不再要求重复输入；到期仍超限则重新拦截）。
class TrafficQuotaPage extends StatefulWidget {
  const TrafficQuotaPage({super.key, required this.services});

  final CommonServices services;

  @override
  State<TrafficQuotaPage> createState() => _TrafficQuotaPageState();
}

class _TrafficQuotaPageState extends State<TrafficQuotaPage> {
  TrafficQuotaSnapshot? _snap;
  bool _loading = true;
  bool _unlocking = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final snap = await widget.services.trafficQuota.snapshot();
    if (!mounted) return;
    setState(() {
      _snap = snap;
      _loading = false;
    });
  }

  String _two(int v) => v.toString().padLeft(2, '0');
  String _fmtDate(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';
  String _fmtDateTime(DateTime d) =>
      '${_fmtDate(d)} ${_two(d.hour)}:${_two(d.minute)}';

  Future<void> _askUnlock() async {
    if (_unlocking) return;
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('解锁本机流量'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.visiblePassword,
          decoration: const InputDecoration(
            labelText: '请输入解锁密码',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onSubmitted: (_) => Navigator.of(ctx).pop(true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('解锁'),
          ),
        ],
      ),
    );
    final input = ctrl.text.trim();
    ctrl.dispose();
    if (!mounted || ok != true) return;
    setState(() => _unlocking = true);
    final success = await widget.services.trafficQuota.unlock(input);
    if (!mounted) return;
    setState(() => _unlocking = false);
    if (success) {
      await _load();
      if (!mounted) return;
      final span = widget.services.trafficQuota.unlockDuration;
      final spanText =
          span.inDays >= 1 ? '${span.inDays} 天' : '${span.inHours} 小时';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已解锁：$spanText 内可继续上传/下载（期间免输密码）')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('密码错误，未解锁')),
      );
    }
  }

  String _statusText(TrafficQuotaSnapshot snap) {
    if (!snap.isExceeded) return '正常（本周期用量未超上限）';
    if (snap.blocked) return '已超限，需输入密码解锁后才能继续使用';
    final until = snap.unlockUntil;
    if (until != null) {
      return '已超限 · 已解锁，放行至 ${_fmtDateTime(until)}';
    }
    return '已超限，需输入密码解锁后才能继续使用';
  }

  Color _statusColor(TrafficQuotaSnapshot snap) {
    if (!snap.isExceeded) return const Color(0xFF2E7D32);
    if (snap.blocked) return const Color(0xFFC62828);
    return const Color(0xFFEF6C00);
  }

  Widget _quotaBar({
    required String title,
    required int used,
    required int limit,
    required bool exceeded,
  }) {
    final ratio = limit <= 0 ? 0.0 : (used / limit).clamp(0.0, 1.0).toDouble();
    final remaining = used >= limit ? 0 : limit - used;
    return SectionCard(
      title: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '已用 ${formatTrafficBytes(used)} / ${formatTrafficBytes(limit)}',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                '剩余 ${formatTrafficBytes(remaining)}',
                style: TextStyle(
                  fontSize: 13,
                  color: exceeded
                      ? const Color(0xFFC62828)
                      : const Color(0xFF546E7A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 8,
              backgroundColor: const Color(0xFFE0E0E0),
              color: exceeded
                  ? const Color(0xFFC62828)
                  : const Color(0xFF1E88E5),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${(used / limit * 100).toStringAsFixed(1)}%',
            style: const TextStyle(fontSize: 12, color: Color(0xFF78909C)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snap;
    return Scaffold(
      appBar: AppBar(
        title: const Text('本机流量'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading || snap == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                SectionCard(
                  title: '本周期',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_fmtDate(snap.periodStart)} 起 ${snap.periodDays} 天'
                        '（至 ${_fmtDate(snap.periodEnd)} 自动重置）',
                        style: const TextStyle(fontSize: 13.5),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _statusText(snap),
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: _statusColor(snap),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _quotaBar(
                  title: '上传流量',
                  used: snap.uploadUsedBytes,
                  limit: snap.uploadLimitBytes,
                  exceeded: snap.uploadExceeded,
                ),
                const SizedBox(height: 12),
                _quotaBar(
                  title: '下载流量',
                  used: snap.downloadUsedBytes,
                  limit: snap.downloadLimitBytes,
                  exceeded: snap.downloadExceeded,
                ),
                const SizedBox(height: 12),
                SectionCard(
                  title: '解锁',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '超过上限后，本 App 的所有云端读写（检查更新、更新记录、云TXT、反馈、'
                        '配置同步、CSV 上传、更新包下载等）会被拦下；输入一次解锁密码后放行 '
                        '24 小时（24 小时内不用再输密码），到期仍超限需再次解锁；到下一个 30 天周期自动重置。',
                        style: TextStyle(fontSize: 13, height: 1.45),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _unlocking ? null : _askUnlock,
                          icon: const Icon(Icons.lock_open),
                          label: Text(
                            snap.blocked
                                ? '输入密码解锁（当前已拦截）'
                                : '输入密码解锁',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  '说明：坚果云没有可查询账号真实剩余流量的接口，这里只统计本机本 App '
                  '实际通过坚果云 WebDAV 收发的数据量（近似正文字节），用于防止反复下载/上传'
                  '把账号流量刷爆；每个 App 独立统计，每 30 天自动重置一次。',
                  style: TextStyle(fontSize: 12, color: Color(0xFF78909C), height: 1.45),
                ),
              ],
            ),
    );
  }
}
