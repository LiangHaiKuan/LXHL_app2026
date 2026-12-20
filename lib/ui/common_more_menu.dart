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
import 'version_dialog.dart';

/// 右上角「更多」三个点菜单（一级系列选择页 / 二级烧录首页共用）。
///
/// - 一级页：通用基础模块（`lib/common/`）全部入口；
/// - 二级页：额外把原来的「使用说明」与「烧录记录 / 烧录日志」收入这里
///   （通过 [onShowHelp] / [onOpenBurnHistory] / [onOpenBurnLog] 传入）。
class CommonMoreMenuButton extends StatelessWidget {
  const CommonMoreMenuButton({
    super.key,
    this.onShowHelp,
    this.onOpenBurnHistory,
    this.onOpenBurnLog,
  });

  /// 非空时在菜单最上面加一项「使用说明」（二级页原问号按钮的功能）。
  final VoidCallback? onShowHelp;

  /// 非空时加入「烧录记录」（原二级页右上角历史记录按钮）。
  final VoidCallback? onOpenBurnHistory;

  /// 非空时加入「烧录日志」（原二级页右上角烧录日志按钮）。
  final VoidCallback? onOpenBurnLog;

  static const String _help = 'help';
  static const String _burnHistory = 'burn_history';
  static const String _burnLog = 'burn_log';

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert),
      tooltip: '更多',
      onSelected: (value) => _onSelected(context, value),
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        if (onShowHelp != null) ...[
          _item(_help, Icons.help_outline, '使用说明'),
          const PopupMenuDivider(),
        ],
        if (onOpenBurnHistory != null || onOpenBurnLog != null) ...[
          if (onOpenBurnHistory != null)
            _item(_burnHistory, Icons.history, '烧录记录'),
          if (onOpenBurnLog != null)
            _item(_burnLog, Icons.receipt_long_outlined, '烧录日志'),
          const PopupMenuDivider(),
        ],
        _item('update', Icons.system_update_outlined, '软件更新'),
        _item('feedback', Icons.feedback_outlined, '问题反馈'),
        _item('cloud_txt', Icons.article_outlined, '云TXT文本'),
        const PopupMenuDivider(),
        _item('anomaly_stats', Icons.assignment_late_outlined, '工厂异常统计表'),
        _item('csv_upload', Icons.table_chart_outlined, 'CSV表格自动上传'),
        _item('config_sync', Icons.settings_backup_restore, '通用配置上传/下载'),
        _item('traffic_quota', Icons.data_usage_outlined, '本机流量'),
        const PopupMenuDivider(),
        _item('debug', Icons.bug_report_outlined, '调试'),
        _item('version', Icons.info_outline, '版本'),
      ],
    );
  }

  PopupMenuItem<String> _item(String value, IconData icon, String label) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 12),
          Text(label),
        ],
      ),
    );
  }

  Future<void> _onSelected(BuildContext context, String value) async {
    switch (value) {
      case _help:
        onShowHelp?.call();
        return;
      case _burnHistory:
        onOpenBurnHistory?.call();
        return;
      case _burnLog:
        onOpenBurnLog?.call();
        return;
      case 'version':
        await showVersionDialog(context);
        return;
      case 'anomaly_stats':
        await _openAnomalyStats(context);
        return;
    }

    final services = CommonServices.instance;
    final Widget? page = switch (value) {
      'update' => UpdatePage(services: services),
      'feedback' => FeedbackPage(services: services),
      'cloud_txt' => CloudTxtPage(services: services),
      'csv_upload' => CsvUploadPage(services: services),
      'config_sync' => ConfigSyncPage(services: services),
      'traffic_quota' => TrafficQuotaPage(services: services),
      'debug' => const DebugPage(),
      _ => null,
    };
    if (page == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  /// 工厂异常统计表：进入前必须输入密码 `lxhl`（与其它工程一致）。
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
        builder: (_) => AnomalyStatsPage(services: CommonServices.instance),
      ),
    );
  }
}
