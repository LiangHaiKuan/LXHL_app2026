import 'package:flutter/material.dart';

import '../core/debug_gesture.dart';
import '../core/platform_config.dart';
import '../data/api_client.dart';
import '../debug/debug_base.dart';
import '../widgets/section_card.dart';
import '../widgets/version_dialog.dart';
import 'platform_page.dart';

class MorePage extends StatelessWidget {
  const MorePage({
    super.key,
    required this.api,
    required this.onPlatformsChanged,
  });

  final ApiClient api;

  /// 平台配置变更后回调（重建 ApiClient 并重新登录）。
  final Future<void> Function() onPlatformsChanged;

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
          title: '诊断',
          child: Column(
            children: [
              DebugZone(
                name: '调试日志入口',
                parent: '更多页面',
                child: ListTile(
                  leading: const Icon(Icons.bug_report_outlined),
                  title: const Text('调试日志'),
                  subtitle: const Text('分级日志 + 崩溃现场（右上角三个点也能进）'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const LogPage()),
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
