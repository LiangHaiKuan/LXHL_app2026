import 'package:flutter/material.dart';

import '../common/anomaly_stats/anomaly_stats_page.dart';
import '../common/cloud_txt/cloud_txt_page.dart';
import '../common/common_services.dart';
import '../common/config_sync/config_sync_page.dart';
import '../common/csv_upload/csv_upload_page.dart';
import '../common/debug/debug_page.dart';
import '../common/feedback/feedback_page.dart';
import '../common/passcode_vault.dart';
import '../common/quota/local_traffic_quota.dart';
import '../common/quota/traffic_quota_page.dart';
import '../common/update/update_page.dart';
import '../core/debug_gesture.dart';
import '../core/platform_config.dart';
import '../data/api_client.dart';
import '../widgets/csv_debug_card.dart';
import '../widgets/section_card.dart';
import '../widgets/version_dialog.dart';
import 'batch_command_page.dart';
import 'batch_signal_page.dart';
import 'command_page.dart';
import 'platform_page.dart';
import 'rssi_page.dart';
import 'stop_recording_page.dart';

class MorePage extends StatelessWidget {
  const MorePage({
    super.key,
    required this.api,
    required this.onPlatformsChanged,
  });

  final ApiClient api;

  /// 平台配置变更后回调（重建 ApiClient 并重新登录）。
  final Future<void> Function() onPlatformsChanged;

  /// 工厂异常统计表：首次进入需输入密码 `lxhl`；密码通过后 30 天内免输。
  Future<void> _openAnomalyStats(BuildContext context) async {
    const scope = 'anomaly_stats';
    const expected = 'lxhl';
    final remembered = await PasscodeVault.recall(scope, expected: expected);
    if (remembered == null) {
      if (!context.mounted) return;
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('工厂异常统计表'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.visiblePassword,
            decoration: const InputDecoration(
              labelText: '请输入进入密码',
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
              child: const Text('进入'),
            ),
          ],
        ),
      );
      final input = ctrl.text.trim();
      ctrl.dispose();
      if (!context.mounted || ok != true) return;
      if (input != expected) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('密码错误，无法进入工厂异常统计表')),
        );
        return;
      }
      // 密码正确：记住 30 天，期间再次进入不再弹密码框。
      await PasscodeVault.remember(scope, input);
    }
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AnomalyStatsPage(services: CommonServices.instance),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final platforms = PlatformStore.instance.platforms;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SectionCard(
          title: '平台',
          child: Column(
            children: [
              DebugZone(
                name: '平台管理入口',
                parent: '更多页面',
                child: ListTile(
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('平台管理'),
                  subtitle: Text(
                    platforms.isEmpty
                        ? '尚未配置平台'
                        : '${platforms.length} 个平台：'
                            '${platforms.map((p) => p.displayName).join(' / ')}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PlatformPage(
                        api: api,
                        onChanged: onPlatformsChanged,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '查询',
          child: Column(
            children: [
              DebugZone(
                name: '4G信号查询入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.signal_cellular_alt),
                  title: const Text('4G信号查询'),
                  subtitle: const Text('近 2 小时 4G 信号变化：折线图 + 15 分钟数据表'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => RssiQueryPage(api: api),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              DebugZone(
                name: '整批次信号查询入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.query_stats),
                  title: const Text('整批次信号查询'),
                  subtitle: const Text('导入批次 SM 码：平均信号趋势 / 落后设备 / 剧烈波动 / 基站压力预警'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => BatchSignalPage(api: api),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '指令下发',
          child: Column(
            children: [
              DebugZone(
                name: '一台设备指令下发入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.send),
                  title: const Text('一台设备指令下发'),
                  subtitle: const Text('输入/扫码 SM 码逐台下发并等待设备应答，支持主动心跳与自定义指令'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CommandPage(api: api),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              DebugZone(
                name: '整批设备指令下发入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.dynamic_feed),
                  title: const Text('整批设备指令下发'),
                  subtitle: const Text('导入 Excel/CSV 批量 SM 码：下发录音/结束录音/录音模式/关机/重启，1 万台约 1 分钟'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => BatchCommandPage(api: api),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '批量操作',
          child: Column(
            children: [
              DebugZone(
                name: '所有设备停止录音入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.stop_circle_outlined),
                  title: const Text('所有设备停止录音'),
                  subtitle: const Text('导入 Excel/CSV 批量 SM 码：在线且录音中的设备统一下发「结束录音」'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => StopRecordingPage(api: api),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '通用基础模块',
          child: Column(
            children: [
              DebugZone(
                name: '软件更新入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.system_update_outlined),
                  title: const Text('软件更新'),
                  subtitle: const Text('检查本 App 更新；内测版本输入密码可发现并下载其他系列 App'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => UpdatePage(
                        services: CommonServices.instance,
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              DebugZone(
                name: '问题反馈入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.feedback_outlined),
                  title: const Text('问题反馈'),
                  subtitle: const Text('工厂问题反馈：云端 feedback.txt 拉取 / 编辑 / 推送'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => FeedbackPage(
                        services: CommonServices.instance,
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              DebugZone(
                name: '云TXT文本入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.article_outlined),
                  title: const Text('云TXT文本'),
                  subtitle: const Text('多 App 共用：云端 云TXT文本.TXT 拉取 / 编辑 / 推送'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CloudTxtPage(
                        services: CommonServices.instance,
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              DebugZone(
                name: '工厂异常统计表入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.assignment_late_outlined),
                  title: const Text('工厂异常统计表'),
                  subtitle: const Text('工厂异常统计：共享问卷配置（进入需输入密码）'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openAnomalyStats(context),
                ),
              ),
              const Divider(height: 1),
              DebugZone(
                name: 'CSV表格自动上传入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.table_chart_outlined),
                  title: const Text('CSV表格自动上传'),
                  subtitle: const Text(
                    'CSV 自动上传：云端导出写完立即上传，登记目录 / 上传记录表 / 不重复不遗漏（默认开启）',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CsvUploadPage(
                        services: CommonServices.instance,
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              DebugZone(
                name: '通用配置上传下载入口',
                parent: '更多页面',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.settings_backup_restore),
                  title: const Text('通用配置上传/下载'),
                  subtitle: const Text(
                    '下载云端 config/default.json / 输入密码上传本地配置',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ConfigSyncPage(
                        services: CommonServices.instance,
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              DebugZone(
                name: '本机流量入口',
                parent: '更多页面',
                child: _TrafficQuotaTile(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const CsvDebugExportCard(),
        const SizedBox(height: 12),
        SectionCard(
          title: '诊断',
          child: Column(
            children: [
              DebugZone(
                name: '调试日志入口',
                parent: '更多页面',
                child: ListTile(
                  leading: const Icon(Icons.bug_report_outlined),
                  title: const Text('调试'),
                  subtitle: const Text('日志通道 / 自检 / 崩溃现场（右上角三个点也能进）'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DebugPage()),
                  ),
                ),
              ),
              const Divider(height: 1),
              DebugZone(
                name: '版本入口',
                parent: '更多页面',
                child: ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('版本'),
                  subtitle: const Text('版本号 / 分支 / 构建号 / 日志通道地址'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showVersionDialog(context),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 更多页里的「本机流量」入口：显示当前周期已用上传/下载，点击进详情页
/// （查看周期、进度条、输入密码解锁）。
class _TrafficQuotaTile extends StatefulWidget {
  @override
  State<_TrafficQuotaTile> createState() => _TrafficQuotaTileState();
}

class _TrafficQuotaTileState extends State<_TrafficQuotaTile> {
  TrafficQuotaSnapshot? _snap;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final snap = await CommonServices.instance.trafficQuota.snapshot();
    if (!mounted) return;
    setState(() => _snap = snap);
  }

  String _two(int v) => v.toString().padLeft(2, '0');

  String _subtitle() {
    final snap = _snap;
    if (snap == null) return '本机统计：每 30 天上传 100MB / 下载 300MB，超限需密码解锁';
    final usage = '上传 ${formatTrafficBytes(snap.uploadUsedBytes)}/'
        '${formatTrafficBytes(snap.uploadLimitBytes)} · '
        '下载 ${formatTrafficBytes(snap.downloadUsedBytes)}/'
        '${formatTrafficBytes(snap.downloadLimitBytes)}';
    if (!snap.isExceeded) return '$usage（正常）';
    if (snap.blocked) return '$usage（已超限，需密码解锁）';
    final until = snap.unlockUntil;
    if (until == null) return '$usage（已超限）';
    return '$usage（已解锁至 ${_two(until.month)}-${_two(until.day)} '
        '${_two(until.hour)}:${_two(until.minute)}）';
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snap;
    final blocked = snap?.blocked ?? false;
    final exceeded = snap?.isExceeded ?? false;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        Icons.data_usage_outlined,
        color: blocked
            ? const Color(0xFFC62828)
            : exceeded
                ? const Color(0xFFEF6C00)
                : null,
      ),
      title: const Text('本机流量'),
      subtitle: Text(
        _subtitle(),
        style: TextStyle(
          color: blocked
              ? const Color(0xFFC62828)
              : exceeded
                  ? const Color(0xFFEF6C00)
                  : null,
        ),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TrafficQuotaPage(services: CommonServices.instance),
          ),
        );
        _load();
      },
    );
  }
}
