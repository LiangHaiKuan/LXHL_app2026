import 'package:flutter/material.dart';

import '../common/common_services.dart';
import '../common/debug/log_bus.dart';
import '../common/update/update_page.dart';
import 'version_dialog.dart';

/// 启动时每天最多自动检查 1 次更新（架构文档 §6.1）。
///
/// 有新版本 → 拉一次 `update/更新记录.txt` 整段原样展示在弹窗里；
/// 404/空/失败显示「暂无更新说明」，不阻断更新。
Future<void> autoCheckUpdateOnStart(BuildContext context) async {
  try {
    final result = await CommonServices.instance.update.autoCheckDaily();
    if (!context.mounted || result == null || !result.hasUpdate) return;
    final latest = result.latest;
    if (latest == null) return;

    // 有新版本：拉一次更新记录（404/空/失败显示「暂无更新说明」，不阻断更新）。
    String changelog;
    try {
      changelog = await CommonServices.instance.update.fetchChangelog();
    } catch (_) {
      changelog = '';
    }
    if (!context.mounted) return;
    final notes = changelog.trim().isEmpty ? '暂无更新说明' : changelog;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('发现新版本'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前 v${result.currentVersion}，云端最新 v${latest.version}。\n是否现在去更新？',
              ),
              const SizedBox(height: 10),
              const Text(
                '更新内容',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: SingleChildScrollView(
                  child: SelectableText(
                    notes,
                    style: const TextStyle(fontSize: 13, height: 1.5),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('去更新'),
          ),
        ],
      ),
    );
    if (!context.mounted || go != true) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UpdatePage(services: CommonServices.instance),
      ),
    );
  } catch (e) {
    L.w('UPDATE', '每日自动检查更新失败：$e');
  }
}
