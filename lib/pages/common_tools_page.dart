import 'package:flutter/material.dart';

import '../common/anomaly_stats/anomaly_stats_page.dart';
import '../common/cloud_txt/cloud_txt_page.dart';
import '../common/common_services.dart';
import '../common/config_sync/config_sync_page.dart';
import '../common/csv_upload/csv_upload_page.dart';
import '../common/debug/debug_page.dart';
import '../common/feedback/feedback_page.dart';
import '../common/quota/traffic_quota_page.dart';
import '../common/update/update_page.dart';

/// 通用基础模块二级页：三点菜单「通用基础模块」入口。
///
/// 列出 lib/common/ 的 9 个子库入口，与批量OTA分支的 common_more_menu 一致。
/// 异常统计表进入前需输入密码 `lxhl`（与 C3/批量OTA 工程一致）。
class CommonToolsPage extends StatelessWidget {
  const CommonToolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('通用基础模块'),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          _sectionTitle(context, '云盘 · 自己'),
          _tile(context, Icons.system_update_outlined, '软件更新',
              '检查坚果云端新版本并升级',
              () => UpdatePage(services: CommonServices.instance)),
          _tile(context, Icons.feedback_outlined, '问题反馈',
              '本 App 的问题反馈（坚果云 feedback.txt）',
              () => FeedbackPage(services: CommonServices.instance)),
          _tile(context, Icons.article_outlined, '云TXT文本',
              '所有 App 共用的一份纯文本',
              () => CloudTxtPage(services: CommonServices.instance)),
          _sectionTitle(context, '云盘 · 共享 / 数据'),
          _actionTile(
            context,
            Icons.assignment_late_outlined,
            '工厂异常统计表',
            '共享只读问卷表（进入需密码）',
            () => _openAnomalyStats(context),
          ),
          _tile(context, Icons.table_chart_outlined, 'CSV表格自动上传',
              '扫描登记目录，自动上传云端',
              () => CsvUploadPage(services: CommonServices.instance)),
          _tile(context, Icons.settings_backup_restore, '通用配置上传/下载',
              'config/default.json 原文传输',
              () => ConfigSyncPage(services: CommonServices.instance)),
          _tile(context, Icons.data_usage_outlined, '本机流量',
              '本机云盘流量统计与解锁',
              () => TrafficQuotaPage(services: CommonServices.instance)),
          _sectionTitle(context, '本机'),
          _tile(context, Icons.bug_report_outlined, '调试',
              '日志 / 自检 / 长按定位 / 更新记录', () => const DebugPage()),
        ],
      ),
    );
  }

  /// 带自定义 onTap 的条目（用于需要额外逻辑的入口，如异常统计表密码校验）。
  Widget _actionTile(BuildContext context, IconData icon, String title,
      String subtitle, VoidCallback onTap) {
    return ListTile(
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(title),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
      trailing: const Icon(Icons.chevron_right, size: 18, color: Colors.grey),
      onTap: onTap,
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Text(
        title,
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          fontSize: 13,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, IconData icon, String title, String subtitle,
      Widget Function() builder) {
    return ListTile(
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(title),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
      trailing: const Icon(Icons.chevron_right, size: 18, color: Colors.grey),
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => builder()),
        );
      },
    );
  }

  /// 工厂异常统计表：进入前必须输入密码 `lxhl`。
  Future<void> _openAnomalyStats(BuildContext context) async {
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
    if (input != 'lxhl') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('密码错误，无法进入工厂异常统计表')),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AnomalyStatsPage(services: CommonServices.instance),
      ),
    );
  }
}
